// libFuzzer harness: vtm's text helpers in utf.hpp that decode untrusted strings arriving via
// the clipboard (base64 in OSC 52), config values and log output: UTF-8 <-> UTF-16 conversion,
// base64 decode/encode, escaping of control characters and integer parsing.
#include "netxs/desktopio/richtext.hpp"
#include <cstdint>

using namespace netxs;

extern "C" int LLVMFuzzerTestOneInput(uint8_t const* data, size_t size)
{
    auto utf8 = view{ (char const*)data, size };
    auto wide = utf::to_utf(utf8);
    auto again = utf::to_utf(wide);
    auto raw = utf::unbase64(utf8);
    auto b64 = utf::base64(raw);
    auto esc = utf::debase(utf8);
    auto e437 = text{};
    utf::debase437(utf8, e437);
    auto n = utf::to_int(utf8);
    (void)again; (void)b64; (void)esc; (void)n;
    return 0;
}
