#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's fuzz harness(es). EDIT per repo.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/savantenvs/base) already exports the build contract — use these, don't redefine:
#   CC, CXX             stock clang / clang++
#   LIB_FUZZING_ENGINE  -fsanitize=fuzzer   (link into each harness that has a LLVMFuzzer entry)
#   SANITIZER_FLAGS     -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
#                       (ASan + UBSan, both set to HALT — so Mayhem catches memory AND UB defects)
#   DEBUG_FLAGS         -g -gdwarf-3   (DWARF debug info — always on for fuzz/standalone builds,
#                       independent of the sanitizer off-switch; DWARF version must be < 4)
#   RUST_DEBUG_FLAGS    -C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3
#                       (thread through RUSTFLAGS on every cargo-fuzz build)
#   GO_DEBUG_FLAGS      -gcflags=all=-N -l
#                       (thread through go build / go-fuzz-build so the linked ELF keeps symbols)
#   SRC                 /mayhem (the repo source)
#
# Contract: build EVERYTHING here — one runnable binary per fuzz harness, AND the project's test
# suite (so mayhem/test.sh only has to RUN it, never compile). Keep it ADDITIVE (build upstream as
# upstream documents; don't edit upstream files). IMPORTANT: build the PROJECT ITSELF with
# $SANITIZER_FLAGS and $DEBUG_FLAGS (not just the harness) so the fuzzed code is instrumented
# AND carries DWARF < 4 symbols — otherwise ASan/UBSan only see the harness, not the library
# you're trying to find bugs in, and backtraces won't resolve project source lines. Build the TEST
# suite with the project's NORMAL flags (a clean, independent build) so test.sh stays an honest
# functional oracle and won't false-fail on benign UB. Leave the test binary/runner where test.sh
# expects it.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build knobs come from the ENVIRONMENT (overridable), with sane defaults — no if-statements,
# just parameter-expansion fallbacks. Default sanitizers are the base's ASan+UBSan (halting); override
# per build via the Dockerfile's `--build-arg SANITIZER_FLAGS="..."`.
# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — `=` only fills when the var is UNSET, so an
# explicit EMPTY value (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers
# (useful when you want the program's natural crash / full backtrace, not an ASan report). The other
# knobs use `:=` (default on empty too). MAYHEM_JOBS sets build parallelism (falls back to nproc).
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
# DEBUG_FLAGS carries DWARF debug info INDEPENDENTLY of the sanitizer off-switch (so an empty
# SANITIZER_FLAGS still yields DWARF symbols). DWARF MUST be < 4 (Mayhem triage can't read >=4); clang-19's
# plain `-g` emits DWARF-5, so `-gdwarf-3` is explicit. Apply $DEBUG_FLAGS to the fuzz/harness/standalone
# builds (NOT the test/oracle build). Rust/Go carry the same intent via their language flags below.
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3}"
: "${GO_DEBUG_FLAGS:=-gcflags=all=-N -l}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# vtm is header-only C++20: one TU (src/vtm.cpp) includes src/netxs/**/*.hpp. Upstream's CMake only
# knows the `vtm` executable and FetchContent-downloads its deps, so the TUs are compiled directly
# here against the in-image deps (Debian -dev packages + lunasvg under /opt/toolchains/deps).
LUNA=/opt/toolchains/deps/lunasvg-3.5.0
OUT="$SRC/build/mayhem"            # /build is gitignored upstream
mkdir -p "$OUT"
CXXSTD="-std=c++20 -fconstexpr-steps=100000000 -fexperimental-library -Wno-deprecated-declarations -w -pthread"
INC="-I$SRC/src -I/usr/include/lua5.4 -I/usr/include/freetype2 -I/usr/include/harfbuzz -I/usr/include/stb -I$LUNA/include -I$LUNA/include/lunasvg -I$LUNA/include/plutovg"
LIBS="$LUNA/lib/liblunasvg.a $LUNA/lib/libplutovg.a -llua5.4 -lharfbuzz -lfreetype -ldl -lm -pthread"
NODEPS="-DVTM_NO_DEPENDENCIES"     # richtext.hpp/utf.hpp need none of the font/image/Lua deps
# Three UBSan checks are relaxed (only these): with them on, vtm aborts on EVERY input before any
# parsing, on patterns that are benign on x86-64:
#   vptr      - events.hpp:166 static_casts fxwrapper<T const> to fxwrapper<T> at startup;
#   function  - std::function<void(bool const&)> handlers invoked as void(bool&) (ui::gate ctor);
#   alignment - directvt.hpp:113 reads le_t<u32> fields in place from the unaligned dtvt byte stream.
# ASan and the rest of UBSan stay on and halting.
FUZZ_CFLAGS="$SANITIZER_FLAGS -fno-sanitize=vptr,function,alignment $DEBUG_FLAGS -O1"

# Re-runs only recompile what changed: an output is rebuilt unless it is newer than every file under
# src/ and mayhem/ (after `git clean -ffdX` nothing exists, so everything is rebuilt).
fresh() { [ -e "$1" ] && [ -z "$(find src mayhem -newer "$1" -print -quit)" ]; }

pids=()
run() { "$@" & pids+=($!); }
waitall() { local rc=0; for p in "${pids[@]}"; do wait "$p" || rc=1; done; pids=(); return $rc; }

$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$OUT/lsan_off.o"
$CC  $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"

# 1) vtm-dtvt: the real vtm binary with SanCov + ASan/UBSan, run as a file-input target.
#    Input = the DirectVT stdin stream, put on fd 0 by mayhem/harnesses/stdin_from_file.c.
$CC $FUZZ_CFLAGS -c mayhem/harnesses/stdin_from_file.c -o "$OUT/stdin_from_file.o"
fresh "$OUT/vtm-dtvt" || run $CXX $CXXSTD $FUZZ_CFLAGS -fsanitize=fuzzer-no-link $INC src/vtm.cpp \
    "$OUT/stdin_from_file.o" "$OUT/lsan_off.o" $LIBS -o "$OUT/vtm-dtvt"

# 2) libFuzzer harnesses (+ a run-once -standalone reproducer each).
build_fuzzer() {   # name src extra-flags extra-libs
    local name=$1 src=$2 flags=$3 libs=$4
    fresh "$OUT/$name-standalone" && return 0
    $CXX $CXXSTD $FUZZ_CFLAGS -fsanitize=fuzzer-no-link $flags $INC -c "$src" -o "$OUT/$name.o"
    $CXX $CXXSTD $FUZZ_CFLAGS $LIB_FUZZING_ENGINE "$OUT/$name.o" "$OUT/lsan_off.o" $libs -o "$OUT/$name"
    $CXX $CXXSTD $FUZZ_CFLAGS "$OUT/$name.o" "$OUT/standalone_main.o" "$OUT/lsan_off.o" $libs -o "$OUT/$name-standalone"
}
run build_fuzzer fuzz_xml  mayhem/harnesses/fuzz_xml.cpp  ""        "$LIBS"
run build_fuzzer fuzz_ansi mayhem/harnesses/fuzz_ansi.cpp "$NODEPS" "-pthread"
run build_fuzzer fuzz_utf  mayhem/harnesses/fuzz_utf.cpp  "$NODEPS" "-pthread"
run build_fuzzer fuzz_s11n mayhem/harnesses/fuzz_s11n.cpp "$NODEPS" "-pthread"

# 3) Known-answer probe for test.sh, project's normal flags (no sanitizers, no fuzz instrumentation).
fresh "$OUT/vtm-kat" || run $CXX $CXXSTD -O1 $COVERAGE_FLAGS $INC mayhem/harnesses/kat.cpp $LIBS -o "$OUT/vtm-kat"

waitall
ls -l "$OUT"
