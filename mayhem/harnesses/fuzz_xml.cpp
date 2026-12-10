// libFuzzer harness: vtm's XML settings parser (xml::document), its re-serialisation, and the
// overlay of one settings document onto another (document::combine_item), as done by
// app::shared::load::settings() when -c files, $VTM_CONFIG and the DirectVT config packet are
// layered over each other. The input is split at the first NUL byte: the part before it is the base
// document, the part after it the overlay (no NUL: the input is overlaid onto itself).
#include "netxs/desktopio/baseui.hpp"
#include <cstdint>
#include <cstring>

using namespace netxs;

extern "C" int LLVMFuzzerTestOneInput(uint8_t const* data, size_t size)
{
    auto all = view{ (char const*)data, size };
    auto cut = all.find('\0');
    auto base_utf8 = cut == view::npos ? all : all.substr(0, cut);
    auto over_utf8 = cut == view::npos ? all : all.substr(cut + 1);
    auto base = xml::document{ base_utf8, "base.xml" };
    auto over = xml::document{ over_utf8, "overlay.xml" };
    auto shown = over.page.show();
    base.combine_item(over);
    auto merged = base.page.utf8();
    (void)shown; (void)merged;
    return 0;
}
