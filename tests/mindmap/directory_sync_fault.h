// Preincluded only in the session test's storage object. Let file contents
// reach disk and fail the directory sync that follows the rename.
#pragma once
#include <cerrno>
#include <cstdlib>
#include <sys/stat.h>
#include <unistd.h>

static int session_test_fsync(int fd) {
    struct stat info{};
    if (std::getenv("MOXI_TEST_DIRECTORY_SYNC_FAILURE") &&
        fstat(fd, &info) == 0 && S_ISDIR(info.st_mode)) {
        errno = EIO;
        return -1;
    }
    return fsync(fd);
}

#define fsync session_test_fsync
