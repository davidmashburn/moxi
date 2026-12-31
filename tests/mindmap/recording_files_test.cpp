// Link the document policy to a recording backend, without filesystem access.
#include "../../native/versioned_files.h"
#include "../../src/moxi_mindmap/storage.h"
#include <cassert>
#include <iostream>

namespace moxi::files {
static const std::string Base = "record.moxi";
static FileData snapshot;
static bool preparing;
static unsigned publications;

std::string sha(const std::string &bytes) {
    // Distinct, fixed-width tokens for the two payloads in this test.
    return std::string(64, bytes == "saved" ? 'a' : 'b');
}
std::string revision(const FileData &data) { return data.present ? sha(data.bytes) : Absent; }
std::string suggestPath(const std::string &, const std::string &) { return {}; }
FileData readBounded(const std::string &path, std::string &, bool absentOK, size_t limit) {
    assert(preparing && path == Base + ".recovery" && absentOK);
    assert(limit >= snapshot.bytes.size());
    return snapshot;
}
WriteResult replaceChecked(const std::string &base, size_t limit,
                           const std::string &expected, const Prepare &prepare) {
    assert(base == Base && limit == 8 * 1024 * 1024 && !preparing);
    const FileData prior{true, "saved"};
    if (expected != revision(prior)) return {WriteStatus::Conflict, {}, {}};
    std::string error;
    preparing = true;
    auto next = prepare(prior, error);
    preparing = false;
    if (!error.empty()) return {WriteStatus::Failed, error, {}};
    assert(next.bytes.size() <= next.byteLimit);
    if (!publications) {
        const auto header = "MOXI-RECOVERY\t1\t" + expected + "\n";
        assert(next.path == Base + ".recovery" && next.bytes == header + "draft");
        assert(next.byteLimit == limit + header.size());
        snapshot = {true, next.bytes};
    } else {
        assert(next.path == Base && next.bytes == "draft" && next.byteLimit == limit);
    }
    ++publications;
    return {WriteStatus::Saved, {}, sha(next.bytes)};
}
} // namespace moxi::files

int main() {
    using namespace moxi::files;
    const auto digest = sha("saved");
    auto write = [&](bool recovery, const char *owner, bool success) {
        auto result = moxi_mm_write_checked(Base.c_str(), "draft", digest.c_str(), recovery, owner);
        assert(moxi_mm_result_ok(result) == success);
        moxi_mm_result_free(result);
    };
    write(true, nullptr, true);
    write(false, nullptr, false);
    write(true, "other owner", false);
    assert(publications == 1);
    write(false, sha(snapshot.bytes).c_str(), true);
    assert(publications == 2);
    std::cout << "PASS recording backend recovery ownership and destination policy\n";
}
