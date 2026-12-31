// Test-only syscall boundaries around the real storage implementation.
// Include its dependencies before macro substitution; production source is unchanged.
#include "../../src/moxi_mindmap/storage.h"
#include <libxml/xmlreader.h>
#include <array>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fcntl.h>
#include <map>
#include <memory>
#include <random>
#include <set>
#include <string>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>
#include <csignal>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>

namespace {
enum class CrashStage { Disabled, TemporaryWrite, FileSync, Rename, DirectorySync };
CrashStage requested = CrashStage::Disabled;
int notification = -1;
CrashStage stage(const std::string &name) {
    if (name == "temporary-write") return CrashStage::TemporaryWrite;
    if (name == "file-sync") return CrashStage::FileSync;
    if (name == "rename") return CrashStage::Rename;
    if (name == "directory-sync") return CrashStage::DirectorySync;
    return CrashStage::Disabled;
}
void boundary(CrashStage reached) {
    if (requested != reached) return;
    const char marker = 'X';
    if (::write(notification, &marker, 1) != 1) std::_Exit(90);
    // Only this disposable child stops. Its owning Python fixture sends SIGKILL.
    std::raise(SIGSTOP);
    std::_Exit(91);
}
int trial_fsync(int fd) {
    struct stat st{};
    if (::fstat(fd, &st)) return -1;
    const bool directory = S_ISDIR(st.st_mode);
    if (!directory) boundary(CrashStage::TemporaryWrite); // all writes completed
    const int code = ::fsync(fd);
    if (!code) boundary(directory ? CrashStage::DirectorySync : CrashStage::FileSync);
    return code;
}
int trial_rename(const char *from, const char *to) {
    const int code = ::rename(from, to);
    if (!code) boundary(CrashStage::Rename);
    return code;
}
}
#define fsync trial_fsync
#define rename trial_rename
#include "../../native/posix_versioned_files.cpp"
#undef rename
#undef fsync
#include "../../src/moxi_mindmap/storage.cpp"

static void emit(uint64_t value) {
    std::cout << moxi_mm_result_ok(value) << '\n';
    for (int field = 0; field < 4; ++field) {
        for (int i = 0; i < moxi_mm_result_length(value, field); ++i) {
            uint32_t cp = static_cast<uint32_t>(moxi_mm_result_codepoint(value, field, i));
            if (cp > 0xffff) ++i;
            std::cout << cp << ' ';
        }
        std::cout << '\n';
    }
    moxi_mm_result_free(value);
}
int main(int argc, char **argv) {
    if (const char *name = std::getenv("MOXI_CRASH_STAGE")) requested = stage(name);
    if (const char *fd = std::getenv("MOXI_CRASH_FD")) notification = std::atoi(fd);
    if (argc < 3) return 2;
    const std::string command = argv[1];
    if (command == "read") emit(moxi_mm_read(argv[2]));
    else if (command == "recover") emit(moxi_mm_recover(argv[2]));
    else if (command == "write" && argc >= 6) {
        std::ifstream input(argv[3], std::ios::binary);
        if (!input) return 3;
        const std::string text((std::istreambuf_iterator<char>(input)), std::istreambuf_iterator<char>());
        emit(moxi_mm_write_checked(argv[2], text.c_str(), argv[4], std::atoi(argv[5]), argc > 6 ? argv[6] : nullptr));
    } else return 2;
}
