// Portable document I/O, recovery envelopes and bounded Freeplane subset import.
// POSIX files and libxml2 are available without any Apple UI frameworks.
#include "storage.h"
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

namespace {
constexpr size_t MaxBytes = 8388608, MaxTopics = 10000, MaxDepth = 256, MaxText = 65536;
constexpr const char *Absent = "absent";
struct Result { bool ok; std::array<std::u16string, 4> fields; };

bool decodeUTF8(const std::string &text, std::u16string *out = nullptr) {
    for (size_t i = 0; i < text.size();) {
        uint32_t c = static_cast<unsigned char>(text[i++]);
        unsigned remaining = 0;
        uint32_t minimum = 0;
        if (c >= 0xf0 && c <= 0xf4) { c &= 7; remaining = 3; minimum = 0x10000; }
        else if (c >= 0xe0 && c <= 0xef) { c &= 15; remaining = 2; minimum = 0x800; }
        else if (c >= 0xc2 && c <= 0xdf) { c &= 31; remaining = 1; minimum = 0x80; }
        else if (c >= 0x80 || !c) return false;
        if (remaining > text.size() - i) return false;
        while (remaining--) {
            auto next = static_cast<unsigned char>(text[i++]);
            if ((next & 0xc0) != 0x80) return false;
            c = (c << 6) | (next & 63);
        }
        if (c < minimum || c > 0x10ffff || (c >= 0xd800 && c <= 0xdfff)) return false;
        if (out) {
            if (c <= 0xffff) out->push_back(static_cast<char16_t>(c));
            else { c -= 0x10000; out->push_back(static_cast<char16_t>(0xd800 + (c >> 10))); out->push_back(static_cast<char16_t>(0xdc00 + (c & 1023))); }
        }
    }
    return true;
}
uint64_t result(bool ok, const std::string &payload = {}, const std::string &report = {}, const std::string &digest = {},
                const std::string &snapshot = {}) {
    auto value = std::make_unique<Result>(); value->ok = ok;
    decodeUTF8(payload, &value->fields[0]); decodeUTF8(report, &value->fields[1]); decodeUTF8(digest, &value->fields[2]);
    decodeUTF8(snapshot, &value->fields[3]);
    return reinterpret_cast<uint64_t>(value.release());
}
uint64_t fail(const std::string &message) { return result(false, {}, message); }
bool validPath(const char *path) { return path && *path && decodeUTF8(path); }

// FIPS 180-4 SHA-256, used only as a saved-revision identifier.
uint32_t rotate(uint32_t x, unsigned n) { return (x >> n) | (x << (32 - n)); }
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
struct FileData { bool present = false; std::string bytes; };
FileData readBounded(const std::string &path, std::string &error, bool absentOK) {
    int fd = open(path.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) { if (!(absentOK && errno == ENOENT)) error = "Cannot read regular local file"; return {}; }
    struct stat st{};
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 0 || st.st_size > static_cast<off_t>(MaxBytes)) {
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
bool atomicWrite(const std::string &path, const std::string &bytes, std::string &error) {
    if (bytes.size() > MaxBytes) { error = "Output byte limit"; return false; }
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
std::string escape(const std::string &text) {
    std::string out;
    for (char c : text) {
        switch (c) { case '\\': out += "\\\\"; break; case '\t': out += "\\t"; break; case '\n': out += "\\n"; break; case '\r': out += "\\r"; break; default: out += c; }
    }
    return out;
}
bool startsWith(const std::string &text, const std::string &prefix) { return text.compare(0, prefix.size(), prefix) == 0; }
bool reservedDestination(const std::string &path) {
    auto dot = path.rfind('.');
    if (dot == std::string::npos) return false;
    auto suffix = path.substr(dot);
    for (char &c : suffix) if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    return suffix == ".mm" || suffix == ".recovery";
}
constexpr const char *Reserved = "Choose a native document path; .mm and .recovery are reserved";
constexpr const char *Pending = "Unsaved recovery available. Use Recover or Save As to another path";
std::string envelope(const std::string &digest) { return "MOXI-RECOVERY\t1\t" + digest + "\n"; }

// Snapshots identical to the base contain no additional work. Stale revisions
// cannot be recovered against this base. Only protect a distinct current one.
bool pendingRecovery(const std::string &path, const FileData &base, const std::string &digest,
                     const char *owned, std::string &error) {
    auto snapshot = readBounded(path + ".recovery", error, true);
    if (!snapshot.present) return false;
    auto prefix = envelope(digest);
    if (!startsWith(snapshot.bytes, prefix) || snapshot.bytes.compare(prefix.size(), std::string::npos, base.bytes) == 0)
        return false;
    return !owned || !*owned || sha(snapshot.bytes) != owned;
}
struct Topic { size_t id; int parent, side; bool folded; std::string text, link, icons; };
struct Arrow { size_t source; std::string target, label; };
using Attributes = std::map<std::string, std::string>;
struct Importer {
    std::vector<Topic> topics;
    std::vector<size_t> stack;
    std::vector<std::string> elements;
    std::vector<Arrow> arrows;
    std::map<std::string, size_t> ids;
    std::set<std::string> losses;
    std::string error;
    size_t skippedDepth = 0, roots = 0;
    bool sawMap = false;
    void start(const std::string &name, const Attributes &a) {
        std::string parent = elements.empty() ? "" : elements.back();
        elements.push_back(name);
        size_t depth = elements.size();
        if (depth > MaxDepth * 2 || a.size() > 100 || topics.size() > MaxTopics) { error = "Import resource limit"; return; }
        for (const auto &attribute : a) if (attribute.second.size() > MaxText) { error = "Attribute text limit"; return; }
        if (skippedDepth) return;
        auto value = [&](const std::string &key) { auto found = a.find(key); return found == a.end() ? std::string() : found->second; };
        if (name == "map") {
            if (sawMap || depth != 1) { error = "One map document required"; return; }
            sawMap = true;
            auto version = value("version");
            if (version != "freeplane 1.13.3" && version != "1.0.1" && version != "freeplane 1.9.8") losses.insert("Unrecognized map version: imported bounded structural subset only");
            for (const auto &attribute : a) if (attribute.first != "version") losses.insert("Map attribute omitted: " + attribute.first);
        } else if (name == "node") {
            if (parent != "node" && parent != "map") { error = "Topic must be a direct map or topic child"; return; }
            if (!sawMap || stack.size() > MaxDepth || topics.size() >= MaxTopics) { error = "Topic/depth limit"; return; }
            if (stack.empty() && ++roots != 1) { error = "Multiple roots"; return; }
            if (a.count("ID") && ids.count(value("ID"))) { error = "Duplicate source ID"; return; }
            size_t id = topics.size() + 1;
            if (a.count("ID")) ids[value("ID")] = id;
            if (a.count("POSITION") && value("POSITION") != "left" && value("POSITION") != "right") losses.insert("Unsupported POSITION normalized to right");
            if (a.count("FOLDED") && value("FOLDED") != "true" && value("FOLDED") != "false") losses.insert("Unsupported FOLDED value normalized to expanded");
            auto link = value("LINK");
            if (!link.empty() && !startsWith(link, "https://") && !startsWith(link, "http://") && !startsWith(link, "mailto:") && !startsWith(link, "#")) {
                link.clear(); losses.insert("Unsafe/local/executable hyperlink omitted (links are never launched)");
            }
            topics.push_back({id, stack.empty() ? -1 : static_cast<int>(stack.back()), value("POSITION") == "left" ? -1 : 1, value("FOLDED") == "true", value("TEXT"), link, {}});
            stack.push_back(id);
            const std::set<std::string> supported{"ID", "TEXT", "POSITION", "FOLDED", "LINK"};
            for (const auto &attribute : a) if (!supported.count(attribute.first)) losses.insert("Node attribute omitted: " + attribute.first);
        } else if (name == "richcontent" && parent == "node") {
            skippedDepth = depth;
            const auto type = value("TYPE");
            if (type == "NODE")
                losses.insert("Rich labels omitted: convert rich labels to plain text in Freeplane before importing again (richcontent TYPE=NODE)");
            else if (type == "NOTE")
                losses.insert("Rich notes omitted: copy their text from Freeplane into Moxi notes after import (richcontent TYPE=NOTE)");
            else
                losses.insert("Element omitted, never executed: richcontent");
        } else if (name == "arrowlink" && parent == "node") {
            if (arrows.size() >= MaxTopics * 2) { error = "Crosslink limit"; return; }
            arrows.push_back({stack.back(), value("DESTINATION"), value("MIDDLE_LABEL")});
            for (const auto &attribute : a) if (attribute.first != "DESTINATION" && attribute.first != "MIDDLE_LABEL") losses.insert("Connector attribute omitted: " + attribute.first);
        } else if (name == "icon" && parent == "node") {
            auto &icons = topics[stack.back() - 1].icons;
            if (!icons.empty()) icons += ',';
            icons += value("BUILTIN");
            std::u16string units; decodeUTF8(icons, &units);
            if (units.size() > MaxText) { error = "Icon limit"; return; }
            losses.insert("Icons retained as inert names; original artwork not imported");
            for (const auto &attribute : a) if (attribute.first != "BUILTIN") losses.insert("Icon attribute omitted: " + attribute.first);
        } else {
            skippedDepth = depth;
            losses.insert("Element omitted, never executed: " + name);
        }
        if (losses.size() > 128) error = "Unsupported feature report limit";
    }
    void end(const std::string &name) {
        if (skippedDepth == elements.size()) skippedDepth = 0;
        else if (!skippedDepth && name == "node" && !stack.empty()) stack.pop_back();
        if (!elements.empty()) elements.pop_back();
    }
};
} // namespace

extern "C" uint64_t moxi_mm_read(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto data = readBounded(path, error, false);
    if (error.empty() && !decodeUTF8(data.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    auto digest = revision(data);
    bool pending = pendingRecovery(path, data, digest, nullptr, error);
    return result(true, data.bytes, pending ? Pending : error.empty() ? "Loaded local file" : "Cannot inspect recovery file", digest);
}
extern "C" uint64_t moxi_mm_destination(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    if (reservedDestination(path)) return fail(Reserved);
    std::string error; auto data = readBounded(path, error, true);
    return error.empty() ? result(true, {}, {}, revision(data)) : fail(error);
}
extern "C" uint64_t moxi_mm_write(const char *path, const char *text, const char *expected, int recovery) {
    return moxi_mm_write_checked(path, text, expected, recovery, nullptr);
}
extern "C" uint64_t moxi_mm_write_checked(const char *path, const char *text, const char *expected,
                                           int recovery, const char *snapshot) {
    if (!validPath(path) || !text || !expected || !decodeUTF8(text)) return fail("UTF-8 required; NUL rejected");
    if (reservedDestination(path)) return fail(Reserved);
    std::string file(path), error;
    int lock = open((file + ".lock").c_str(), O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB)) { if (lock >= 0) close(lock); return fail("File is busy or lock unavailable"); }
    auto prior = readBounded(file, error, true);
    auto digest = revision(prior);
    if (error.empty() && digest != expected) error = "External file change: reopen or save to another path";
    // Serialize the sidecar check with both kinds of write. A competing
    // explicit save would invalidate the pending snapshot's base digest.
    if (error.empty() && pendingRecovery(file, prior, digest, snapshot, error)) error = Pending;
    std::string bytes = recovery ? envelope(digest) + text : std::string(text);
    bool ok = error.empty() && atomicWrite(recovery ? file + ".recovery" : file, bytes, error);
    flock(lock, LOCK_UN); close(lock); // Keep the lock inode stable for cooperating writers.
    if (!ok) return fail(error);
    if (error.empty()) error = recovery ? "Recovery snapshot written; saved file unchanged" : "Atomically saved";
    auto written = sha(bytes);
    return result(true, {}, error, recovery ? digest : written, recovery ? written : "");
}
extern "C" uint64_t moxi_mm_recover(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto base = readBounded(path, error, true);
    if (!error.empty()) return fail(error);
    auto recovery = readBounded(std::string(path) + ".recovery", error, false);
    if (error.empty() && !decodeUTF8(recovery.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    auto prefix = envelope(revision(base));
    if (!startsWith(recovery.bytes, prefix)) return fail("Recovery is interrupted, malformed or belongs to a different saved revision");
    return result(true, recovery.bytes.substr(prefix.size()), "Recovered in memory; saved file remains unchanged", revision(base), sha(recovery.bytes));
}
extern "C" uint64_t moxi_mm_import(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto data = readBounded(path, error, false);
    if (error.empty() && !decodeUTF8(data.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    std::string upper = data.bytes;
    for (char &c : upper) if (c >= 'a' && c <= 'z') c -= 'a' - 'A';
    if (upper.find("<!DOCTYPE") != std::string::npos || upper.find("<!ENTITY") != std::string::npos) return fail("DTD/entity declarations forbidden");
    // HUGE lifts libxml's smaller generic nesting cap; the app imposes its own
    // byte, depth, attribute, topic and crosslink limits during every element.
    std::unique_ptr<_xmlTextReader, decltype(&xmlFreeTextReader)> reader(xmlReaderForMemory(data.bytes.data(), static_cast<int>(data.bytes.size()), nullptr, "UTF-8", XML_PARSE_NONET | XML_PARSE_HUGE | XML_PARSE_NOERROR | XML_PARSE_NOWARNING), xmlFreeTextReader);
    if (!reader) return fail("Malformed XML or missing root");
    xmlTextReaderSetParserProp(reader.get(), XML_PARSER_LOADDTD, 0);
    xmlTextReaderSetParserProp(reader.get(), XML_PARSER_SUBST_ENTITIES, 0);
    Importer importer;
    int status;
    while ((status = xmlTextReaderRead(reader.get())) == 1 && importer.error.empty()) {
        int type = xmlTextReaderNodeType(reader.get());
        auto rawName = xmlTextReaderConstName(reader.get());
        std::string name = rawName ? reinterpret_cast<const char *>(rawName) : "";
        if (type == XML_READER_TYPE_ELEMENT) {
            bool empty = xmlTextReaderIsEmptyElement(reader.get()) == 1;
            Attributes attributes;
            if (xmlTextReaderMoveToFirstAttribute(reader.get()) == 1) {
                do {
                    auto key = xmlTextReaderConstName(reader.get()), value = xmlTextReaderConstValue(reader.get());
                    attributes[reinterpret_cast<const char *>(key)] = value ? reinterpret_cast<const char *>(value) : "";
                } while (xmlTextReaderMoveToNextAttribute(reader.get()) == 1);
                xmlTextReaderMoveToElement(reader.get());
            }
            importer.start(name, attributes);
            if (empty) importer.end(name);
        } else if (type == XML_READER_TYPE_END_ELEMENT) importer.end(name);
    }
    if (status < 0 || !importer.error.empty() || importer.roots != 1) return fail(importer.error.empty() ? "Malformed XML or missing root" : importer.error);
    std::string output = "MOXI-MINDMAP\t1\t1\t" + std::to_string(importer.topics.size() + 1) + "\t0\n";
    for (const auto &n : importer.topics) output += "T\t" + std::to_string(n.id) + "\t" + std::to_string(n.parent) + "\t" + std::to_string(n.side) + "\t0\t0\t" + (n.folded ? "1" : "0") + "\t" + escape(n.text) + "\t\t" + escape(n.link) + "\t\t" + escape(n.icons) + "\n";
    size_t edges = 0;
    for (const auto &arrow : importer.arrows) {
        auto found = importer.ids.find(arrow.target);
        if (found == importer.ids.end() || found->second == arrow.source) { importer.losses.insert("Dangling/self connector omitted"); continue; }
        output += "L\t" + std::to_string(++edges) + "\t" + std::to_string(arrow.source) + "\t" + std::to_string(found->second) + "\t" + escape(arrow.label) + "\n";
    }
    std::string report = "Imported " + std::to_string(importer.topics.size()) + " topics, " + std::to_string(edges) + " connectors. Source unchanged.\n";
    if (importer.losses.empty()) report += "No unsupported features encountered in the supported subset.";
    else for (auto it = importer.losses.begin(); it != importer.losses.end(); ++it) { if (it != importer.losses.begin()) report += '\n'; report += *it; }
    return result(true, output, report, sha(data.bytes));
}
extern "C" uint64_t moxi_mm_draft_path(const char *directory) {
    if (!validPath(directory)) return fail("Cannot create private draft recovery directory");
    std::error_code error;
    bool created = std::filesystem::create_directories(directory, error);
    if (error || (created && chmod(directory, 0700))) return fail("Cannot create private draft recovery directory");
    constexpr char hex[] = "0123456789abcdef";
    std::random_device random;
    std::string name;
    for (unsigned i = 0; i < 16; ++i) { auto byte = random() & 255; name += hex[byte >> 4]; name += hex[byte & 15]; }
    return result(true, (std::filesystem::path(directory) / (name + ".moxi")).string(), {}, Absent);
}
extern "C" int moxi_mm_result_ok(uint64_t handle) { return handle && reinterpret_cast<Result *>(handle)->ok; }
extern "C" int moxi_mm_result_length(uint64_t handle, int field) {
    return handle && field >= 0 && field < 4 ? static_cast<int>(reinterpret_cast<Result *>(handle)->fields[field].size()) : -1;
}
extern "C" int moxi_mm_result_codepoint(uint64_t handle, int field, int offset) {
    if (!handle || field < 0 || field >= 4 || offset < 0) return -1;
    auto &text = reinterpret_cast<Result *>(handle)->fields[field];
    if (static_cast<size_t>(offset) >= text.size()) return -1;
    uint32_t high = text[offset];
    if (high >= 0xd800 && high <= 0xdbff && static_cast<size_t>(offset + 1) < text.size()) return static_cast<int>(0x10000 + ((high - 0xd800) << 10) + text[offset + 1] - 0xdc00);
    return static_cast<int>(high);
}
extern "C" void moxi_mm_result_free(uint64_t handle) { delete reinterpret_cast<Result *>(handle); }
