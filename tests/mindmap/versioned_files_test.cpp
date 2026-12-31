// Exercise the shared transaction independently of XML and the document ABI.
#include "../../native/versioned_files.h"
#include <cassert>
#include <iostream>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
    using namespace moxi::files;
    assert(argc == 2);
    const std::string base = std::string(argv[1]) + "/record";
    const std::string related = base + ".related";
    int prepared = 0;
    auto prepare = [&](const FileData &, std::string &) -> Replacement {
        ++prepared;
        return {base, "old", 3};
    };
    auto first = replaceChecked(base, 3, Absent, prepare);
    assert(first.status == WriteStatus::Saved && first.digest == sha("old"));
    assert(replaceChecked(base, 3, Absent, prepare).status == WriteStatus::Conflict);
    auto second = replaceChecked(base, 3, first.digest,
        [&](const FileData &current, std::string &) -> Replacement {
            assert(current.present && current.bytes == "old");
            auto competing = replaceChecked(base, 3, first.digest, prepare);
            assert(competing.status == WriteStatus::Failed);
            return {related, "data", 4};
        });
    assert(second.status == WriteStatus::Saved && second.digest == sha("data"));
    assert(prepared == 1);
    // A child may retain the file description after a veto. Wait for EOF
    // so it stays alive until the next transaction has tried the same lock.
    int barrier[2];
    assert(pipe(barrier) == 0);
    pid_t child = -1;
    auto veto = replaceChecked(base, 3, first.digest,
        [&](const FileData &, std::string &error) -> Replacement {
            child = fork();
            assert(child >= 0);
            if (!child) {
                close(barrier[1]);
                char unused;
                _exit(read(barrier[0], &unused, 1) == 0 ? 0 : 1);
            }
            error = "veto";
            return {related, "new", 3};
        });
    assert(veto.status == WriteStatus::Failed && veto.message == "veto");
    close(barrier[0]);
    auto retry = replaceChecked(base, 3, first.digest, prepare);
    close(barrier[1]);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && !WEXITSTATUS(status));
    assert(retry.status == WriteStatus::Saved);
    std::string error;
    assert(readBounded(related, error, false, 4).bytes == "data");
    assert(readBounded(base, error, false, 3).bytes == "old" && error.empty());
    std::cout << "PASS versioned file lock scope, conflict, related write and veto\n";
}
