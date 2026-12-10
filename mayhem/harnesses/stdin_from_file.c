// Input delivery for the vtm-dtvt target (environment shim, no upstream code touched).
// vtm in DirectVT mode reads its whole input (marker + XML config + dtvt frames) from stdin.
// Mayhem hands a target its input as a file path (@@), so this ELF constructor, linked into the
// vtm binary, reopens the LAST command-line argument as fd 0 before main() runs.
// The path stays in argv: `vtm -r test <path>` passes it to the `test` app as an ignored argument.
//
// Precondition (vtm's own contract, src/netxs/desktopio/system.hpp os::dtvt::initialize and
// directvt.hpp binary::marker::get): stdin is a DirectVT stream only if it starts with the 14-byte
// marker 0xFF | le32 cfgsize | le32 winx | le32 winy | 0xFE and, when 0 < cfgsize < 100'000'000, the
// next cfgsize bytes of config are all readable. Otherwise vtm does not parse stdin at all: it
// switches to log-monitor mode (vtm.cpp, whoami = type::logmon), which connects to a desktop server
// that does not exist in the sandbox and waits for it forever. Such inputs are rejected here
// (exit 0 before main) because they exercise no parsing and would only show up as timeouts.
#include <fcntl.h>
#include <stdint.h>
#include <sys/stat.h>
#include <unistd.h>

__attribute__((constructor)) static void mayhem_stdin_from_file(int argc, char** argv, char** envp)
{
    (void)envp;
    if (argc < 2 || !argv || !argv[argc - 1]) return;
    int fd = open(argv[argc - 1], O_RDONLY);
    if (fd < 0) return;
    unsigned char m[14];
    struct stat st;
    if (pread(fd, m, sizeof(m), 0) != (ssize_t)sizeof(m) || fstat(fd, &st) != 0
     || m[0] != 0xFF || m[13] != 0xFE)
        _exit(0);
    uint32_t cfgsize = (uint32_t)m[1] | (uint32_t)m[2] << 8 | (uint32_t)m[3] << 16 | (uint32_t)m[4] << 24;
    if ((int32_t)cfgsize > 0 && cfgsize < 100u * 1000000u && (uint64_t)st.st_size < 14u + (uint64_t)cfgsize)
        _exit(0);
    if (fd != 0)
    {
        dup2(fd, 0);
        close(fd);
    }
}
