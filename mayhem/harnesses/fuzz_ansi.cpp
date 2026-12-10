// libFuzzer harness: vtm's VT/ANSI parser (ansi::parse) feeding the rich-text page model
// (ui::page in richtext.hpp, with grapheme clustering from utf.hpp and cell storage from
// canvas.hpp). This is the path program output takes into vtm's text layer.
#include "netxs/desktopio/richtext.hpp"
#include <cstdint>

using namespace netxs;

extern "C" int LLVMFuzzerTestOneInput(uint8_t const* data, size_t size)
{
    auto utf8 = view{ (char const*)data, size };
    auto page = ui::page{ utf8 };
    page += utf8;   // Append to a non-empty page as well.
    auto plain = utf::debase(utf8);
    (void)plain;
    return 0;
}
