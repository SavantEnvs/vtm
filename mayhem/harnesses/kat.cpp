// Known-answer probe for mayhem/test.sh, built with normal flags (no sanitizers).
// Each mode reads stdin and prints what vtm's own code computes from it:
//   xml     -> xml::document{stdin}.page.utf8()   (vtm's normalised re-serialisation)
//   merge   -> stdin overlaid onto the built-in vtm.xml defaults, then the element(s) at argv[2]
//   b64enc / b64dec -> utf::base64 / utf::unbase64
//   debase  -> utf::debase (control characters made visible)
//   wide    -> number of UTF-16 code units utf::to_utf produces
//   page    -> ui::page{stdin} : number of paragraphs after the ANSI parser
#include "netxs/desktopio/baseui.hpp"
#include <iostream>
#include <iterator>

using namespace netxs;

int main(int argc, char* argv[])
{
    if (argc < 2) return 2;
    auto in = text{ std::istreambuf_iterator<char>(std::cin), std::istreambuf_iterator<char>() };
    auto mode = view{ argv[1] };
    if (mode == "xml")
    {
        auto doc = xml::document{ in };
        std::cout << doc.page.utf8();
    }
    else if (mode == "merge" && argc > 2)
    {
        auto def = xml::document{ utf::replace_all(
            #include "vtm.xml"
            , "\n\n", "\n") };
        auto usr = xml::document{ in };
        def.combine_item(usr);
        auto list = def.take_ptr_list(argv[2]);
        for (auto& item : list) std::cout << item->snapshot() << "\n";
    }
    else if (mode == "b64enc") std::cout << utf::base64(in);
    else if (mode == "b64dec") std::cout << utf::unbase64(in);
    else if (mode == "debase") std::cout << utf::debase(in);
    else if (mode == "wide")   std::cout << utf::to_utf(in).size() << "\n";
    else if (mode == "page")
    {
        auto page = ui::page{ in };
        std::cout << page.batch.size() << "\n";
    }
    else return 2;
    return 0;
}
