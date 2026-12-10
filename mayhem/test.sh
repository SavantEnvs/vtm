#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# vtm ships no test suite upstream, so the oracle is a set of known-answer checks run through
# build/mayhem/vtm-kat (built by build.sh with normal flags from vtm's own headers): each feeds a fixed
# input to one of vtm's parsers/encoders and compares the exact output.
KAT="$SRC/build/mayhem/vtm-kat"
passed=0 failed=0
check() {   # name expected mode [arg] <<< input (stdin)
  local name=$1 expected=$2; shift 2
  local got
  if [ ! -x "$KAT" ]; then echo "FAIL $name: $KAT missing (build.sh bug)"; failed=$((failed+1)); return; fi
  got=$("$KAT" "$@" 2>/dev/null; echo x); got=${got%x}
  if [ "$got" == "$expected" ]; then echo "PASS $name"; passed=$((passed+1))
  else printf 'FAIL %s: expected %q got %q\n' "$name" "$expected" "$got"; failed=$((failed+1)); fi
}
check xml_roundtrip '<config><a x="1">hello</a><b/></config>' xml < <(printf '<config><a x="1">hello</a><b/></config>')
check xml_merge_defaults $'<size>4242</size>\n' merge /config/term/scrollback/size \
      < <(printf '<config><term><scrollback><size>4242</size></scrollback></term></config>')
check xml_defaults_kept $'<fps=60/>  <!-- Frame rate limit (FPS). Maximum frequency for UI rendering updates. -->\n' \
      merge /config/timings/fps < <(printf '<config/>')
check xml_override_attr $'<fps=25/>  <!-- Frame rate limit (FPS). Maximum frequency for UI rendering updates. -->\n' merge /config/timings/fps < <(printf '<config><timings fps=25/></config>')
check base64_encode 'aGVsbG8=' b64enc < <(printf 'hello')
check base64_decode 'hello vtm' b64dec < <(printf 'aGVsbG8gdnRt')
check debase_controls $'a\n\\e[31mb\\u{0007}' debase < <(printf 'a\033[31mb\007')
check utf8_to_wide $'3\n' wide < <(printf 'h\xc3\xa9\xf0\x9f\x98\x80')
check ansi_paragraphs $'4\n' page < <(printf 'line1\nline2\n\033[1mbold\n')

emit_ctrf "vtm-kat" "$passed" "$failed" 0
