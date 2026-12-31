#include "versioned_files.h"
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fcntl.h>
#include <random>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

namespace moxi::files {
// FIPS 180-4 SHA-256, used only as a saved-revision identifier.
static uint32_t rotate(uint32_t x, unsigned n) { return (x >> n) | (x << (32 - n)); }
std::string sha(const std::string &input) {
    constexpr uint32_t k[64] = {
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
        0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
        0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
        0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
        0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
        0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
        0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
    uint32_t h[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    std::string bytes = input; bytes.push_back(static_cast<char>(0x80));
    while (bytes.size() % 64 != 56) bytes.push_back(0);
    uint64_t bits = static_cast<uint64_t>(input.size()) * 8;
    for (int i = 7; i >= 0; --i) bytes.push_back(static_cast<char>(bits >> (i * 8)));
    for (size_t offset = 0; offset < bytes.size(); offset += 64) {
        uint32_t w[64];
        for (unsigned i = 0; i < 16; ++i) {
            w[i] = 0;
            for (unsigned j = 0; j < 4; ++j) w[i] = (w[i] << 8) | static_cast<unsigned char>(bytes[offset + i * 4 + j]);
        }
        for (unsigned i = 16; i < 64; ++i) {
            uint32_t a = w[i-15], b = w[i-2];
            w[i] = w[i-16] + (rotate(a,7)^rotate(a,18)^(a>>3)) + w[i-7] + (rotate(b,17)^rotate(b,19)^(b>>10));
        }
        uint32_t a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],j=h[7];
        for (unsigned i = 0; i < 64; ++i) {
            uint32_t t1=j+(rotate(e,6)^rotate(e,11)^rotate(e,25))+((e&f)^(~e&g))+k[i]+w[i];
            uint32_t t2=(rotate(a,2)^rotate(a,13)^rotate(a,22))+((a&b)^(a&c)^(b&c));
            j=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
        }
        h[0]+=a;h[1]+=b;h[2]+=c;h[3]+=d;h[4]+=e;h[5]+=f;h[6]+=g;h[7]+=j;
    }
    constexpr char hex[] = "0123456789abcdef";
    std::string digest;
    for (uint32_t word : h) for (int shift = 28; shift >= 0; shift -= 4) digest.push_back(hex[(word >> shift) & 15]);
    return digest;
}
FileData readBounded(const std::string &path, std::string &error, bool absentOK, size_t byteLimit) {
    int fd = open(path.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) { if (!(absentOK && errno == ENOENT)) error = "Cannot read regular local file"; return {}; }
    struct stat st{};
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 0 || st.st_size > static_cast<off_t>(byteLimit)) {
        close(fd); error = "File type/byte limit rejected"; return {};
    }
    FileData data{true, std::string(static_cast<size_t>(st.st_size), '\0')};
    size_t offset = 0;
    while (offset < data.bytes.size()) {
        ssize_t n = read(fd, data.bytes.data() + offset, data.bytes.size() - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { close(fd); error = "File changed or read failed"; return {}; }
        offset += static_cast<size_t>(n);
    }
    char extra; ssize_t tail;
    do { tail = read(fd, &extra, 1); } while (tail < 0 && errno == EINTR);
    close(fd);
    if (tail != 0) { error = "File grew while reading"; return {}; }
    return data;
}
std::string revision(const FileData &data) { return data.present ? sha(data.bytes) : Absent; }
static bool atomicWrite(const std::string &path, const std::string &bytes, std::string &error, size_t byteLimit) {
    if (bytes.size() > byteLimit) { error = "Output byte limit"; return false; }
    std::string sibling = path + ".tmp.XXXXXX";
    int fd = mkstemp(sibling.data());
    if (fd < 0) { error = "Cannot create temporary sibling"; return false; }
    bool ok = fchmod(fd, 0600) == 0;
    size_t offset = 0;
    while (ok && offset < bytes.size()) {
        ssize_t n = write(fd, bytes.data() + offset, bytes.size() - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) ok = false; else offset += static_cast<size_t>(n);
    }
    if (ok && fsync(fd)) ok = false;
    if (close(fd)) ok = false;
    if (ok && rename(sibling.c_str(), path.c_str())) ok = false;
    if (!ok) { unlink(sibling.c_str()); error = "Atomic save failed; previous file retained"; }
    if (ok) {
        auto parent = std::filesystem::path(path).parent_path();
        int directory = open(parent.empty() ? "." : parent.c_str(), O_RDONLY);
        if (directory < 0) error = "Saved, directory durability could not be confirmed";
        else { if (fsync(directory)) error = "Saved, directory durability could not be confirmed"; close(directory); }
    }
    return ok;
}

namespace {
struct Lock {
    int fd;
    bool acquired;
    explicit Lock(const std::string &base)
        : fd(open((base + ".lock").c_str(), O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0600)),
          acquired(fd >= 0 && !flock(fd, LOCK_EX | LOCK_NB)) {}
    Lock(const Lock &) = delete;
    Lock &operator=(const Lock &) = delete;
    ~Lock() {
        // A forked child may still own a copy of this file description.
        if (acquired) flock(fd, LOCK_UN);
        if (fd >= 0) close(fd);
    }
};
}

WriteResult replaceChecked(const std::string &base, size_t baseLimit,
                           const std::string &expected, const Prepare &prepare) {
    std::string error;
    Replacement next;
    {
        Lock lock(base);
        if (!lock.acquired)
            return {WriteStatus::Failed, "File is busy or lock unavailable", {}};
        auto prior = readBounded(base, error, true, baseLimit);
        if (!error.empty()) return {WriteStatus::Failed, error, {}};
        if (revision(prior) != expected) return {WriteStatus::Conflict, {}, {}};
        next = prepare(prior, error);
        if (!error.empty() || !atomicWrite(next.path, next.bytes, error, next.byteLimit))
            return {WriteStatus::Failed, error, {}};
    }
    return {WriteStatus::Saved, error, sha(next.bytes)};
}

std::string suggestPath(const std::string &directory, const std::string &suffix) {
    std::error_code error;
    bool created = std::filesystem::create_directories(directory, error);
    if (error || (created && chmod(directory.c_str(), 0700))) return {};
    constexpr char hex[] = "0123456789abcdef";
    std::random_device random;
    std::string name;
    for (unsigned i = 0; i < 16; ++i) { auto byte = random() & 255; name += hex[byte >> 4]; name += hex[byte & 15]; }
    return (std::filesystem::path(directory) / (name + suffix)).string();
}
} // namespace moxi::files
