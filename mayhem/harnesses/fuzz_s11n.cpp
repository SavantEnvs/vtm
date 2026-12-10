// libFuzzer harness: vtm's DirectVT binary deserializer, in process.
// directvt::binary::s11n::sync() is what every dtvt peer (the desktop server, a dtvt app hosted on
// stdin, a connected client) runs on the bytes it receives: it splits the stream into frames and
// deserializes each into its object (bitmaps with cell/jumbo-cluster/image data, keyboard/mouse/
// focus/winsize events, clipboard data, jgc/image lists, logs, commands...).
// Constructing s11n with a boss that has no handlers registers the default handler for every object
// in object_list, which is plain deserialization (`_object.sync(data)`), so no frame type is skipped.
// A fresh s11n (with its own image index map) is built for each input.
#include "netxs/desktopio/directvt.hpp"
#include <cstdint>
#include <memory>

using namespace netxs;
using namespace netxs::directvt::binary;

namespace
{
    struct sink : s11n
    {
        sink() : s11n{ *this } { }
    };
}

extern "C" int LLVMFuzzerTestOneInput(uint8_t const* data, size_t size)
{
    auto s = std::make_unique<sink>();
    auto v = view{ (char const*)data, size };
    s->sync(v);
    return 0;
}
