// Document policy, recovery envelopes and bounded Freeplane subset import.
#include "../../native/versioned_files.h"
#include "storage.h"
#include <libxml/xmlreader.h>
#include <array>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <string_view>
#include <vector>

namespace {
namespace files = moxi::files;
using files::FileData;
using files::readBounded;
using files::revision;
using files::sha;
constexpr size_t MaxBytes = 8388608, MaxTopics = 10000, MaxDepth = 256, MaxText = 65536;
constexpr size_t MaxReportCategories = 128, MaxReportedName = 64, MaxRichSubtreeCategories = 8;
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
    auto prefix = envelope(digest);
    // A removed base may leave a stale snapshot with a longer SHA-256
    // revision than "absent". Inspect either header before charging the payload.
    static const size_t maxHeader = envelope(std::string(64, '0')).size();
    auto snapshot = readBounded(path + ".recovery", error, true, MaxBytes + maxHeader);
    if (!snapshot.present || !startsWith(snapshot.bytes, prefix)) return false;
    if (snapshot.bytes.size() - prefix.size() > MaxBytes) {
        error = "File type/byte limit rejected";
        return false;
    }
    if (snapshot.bytes.compare(prefix.size(), std::string::npos, base.bytes) == 0)
        return false;
    return !owned || !*owned || sha(snapshot.bytes) != owned;
}
struct Topic { size_t id; int parent, side; bool folded; std::string text, note, link, icons; };
struct Arrow { size_t source; std::string target, label; };
using Attributes = std::map<std::string, std::string>;
std::string reportedName(const std::string &name) {
    return name.size() <= MaxReportedName ? name : "(long name)";
}
// libxml2 normalizes both source indentation and &#10; to LF. Track just
// the origin of text LFs in the original UTF-8, DTD-free input. The cursor
// advances once, including through skipped content. It never supplies text,
// changes parser input, decides validity or interprets element names.
struct TextBreaks {
    std::string_view rest;
    bool inDocument = false;

    bool nextIsReference() {
        while (!rest.empty()) {
            if (rest.front() == '<') {
                // Ignore comments, CDATA (already literal), PIs and tags,
                // including quoted attributes containing '>' or references.
                std::string_view terminator;
                if (rest.substr(0, 4) == "<!--") terminator = "-->";
                else if (rest.substr(0, 9) == "<![CDATA[") terminator = "]]>";
                else if (rest.substr(0, 2) == "<?") terminator = "?>";
                if (!terminator.empty()) {
                    auto end = rest.find(terminator);
                    rest.remove_prefix(end == rest.npos ? rest.size() : end + terminator.size());
                } else {
                    inDocument = true;
                    char quote = 0;
                    while (!rest.empty()) {
                        char c = rest.front();
                        rest.remove_prefix(1);
                        if (quote) { if (c == quote) quote = 0; }
                        else if (c == '"' || c == '\'') quote = c;
                        else if (c == '>') break;
                    }
                }
                continue;
            }
            char c = rest.front();
            rest.remove_prefix(1);
            if (!inDocument) continue;
            if (c == '\r' || c == '\n') {
                if (c == '\r' && !rest.empty() && rest.front() == '\n') rest.remove_prefix(1);
                return false;
            }
            if (c != '&' || rest.empty() || rest.front() != '#') continue;
            rest.remove_prefix(1);
            bool hex = !rest.empty() && rest.front() == 'x';
            if (hex) rest.remove_prefix(1);
            while (!rest.empty() && rest.front() == '0') rest.remove_prefix(1);
            if (hex ? rest.substr(0, 2) == "a;" || rest.substr(0, 2) == "A;"
                    : rest.substr(0, 3) == "10;") return true;
        }
        return false;
    }
};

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
    struct Occurrences {
        size_t count = 0, first = 0;
        void add(size_t topic) {
            if (!count) first = topic;
            ++count;
        }
        std::string describe(const std::string &message) const {
            auto where = first ? "topic " + std::to_string(first) : "map";
            return "Count " + std::to_string(count) + ", first at " + where + ": " + message;
        }
    };
    std::map<std::string, Occurrences> omissions, richWarnings;
    Occurrences richTotal;
    // Every discarded field consumed more than MaxText bytes of the bounded
    // input. Retain its topic even when the ordinary warning list fills.
    struct FieldDrops {
        Occurrences events;
        std::string topics;
        void add(size_t topic) {
            if (events.count) topics += ", ";
            topics += std::to_string(topic);
            events.add(topic);
        }
    };
    std::map<std::string, FieldDrops> drops;
    size_t richSubtreeCategories = 0;
    void recordRich(const std::string &message) {
        richWarnings[message].add(stack.back());
        richTotal.add(stack.back());
    }
    void omitRichSubtree(const std::string &name) {
        // Only subtree names are input-dependent. Keep counting known names
        // after the detail budget fills, including across different topics.
        const std::string prefix = rich == Rich::Label ? "Rich label" : "Rich note";
        auto message = prefix + " omitted unsupported subtree: " + reportedName(name);
        if (!richWarnings.count(message)) {
            if (richSubtreeCategories < MaxRichSubtreeCategories) ++richSubtreeCategories;
            else message = "Additional unsupported rich subtrees omitted";
        }
        recordRich(message);
    }

    // While collecting one field no descendant can enter the topic parser.
    enum class Rich { None, Label, Note };
    Rich rich = Rich::None;
    size_t richDepth = 0, paragraphs = 0;
    bool paragraphEnded = false, hasContent = false;
    std::string pendingSpace;
    std::string &field() {
        auto &topic = topics[stack.back() - 1];
        return rich == Rich::Label ? topic.text : topic.note;
    }
    void appendRich(std::string_view text) {
        auto &out = field();
        // A standalone break contributes one newline. It does not start
        // another paragraph or force a separator at the edge of a field.
        bool onlyBreaks = text.find_first_not_of("\r\n") == text.npos;
        bool separator = paragraphEnded && !onlyBreaks;
        if (out.size() + separator + pendingSpace.size() + text.size() > MaxText) {
            // Discard this field only. The reader still validates every element.
            out.clear();
            pendingSpace.clear();
            drops[rich == Rich::Label ? "Rich label omitted: byte limit" : "Rich note omitted: byte limit"].add(stack.back());
            skippedDepth = richDepth;
            rich = Rich::None;
            return;
        }
        if (separator) out += '\n';
        if (!onlyBreaks) {
            paragraphEnded = false;
            hasContent = true;
        }
        out += pendingSpace;
        pendingSpace.clear();
        out += text;
    }
    static bool isWrapper(const std::string &name) {
        return name == "html" || name == "richcontent" || name == "body";
    }
    void characters(std::string_view text, bool literal) {
        if (rich == Rich::None || skippedDepth || text.empty()) return;
        // Inline markup can split a run at any byte boundary between
        // characters. Delay the entire trailing whitespace run outside
        // paragraphs, including the suffix of a mixed text event.
        if (literal || paragraphs) {
            appendRich(text);
            return;
        }
        auto end = text.find_last_not_of(" \t\n");
        if (end != text.npos) {
            appendRich(text.substr(0, end + 1));
            if (rich == Rich::None) return;
            text.remove_prefix(end + 1);
        }
        // One byte past the cap is enough to detect overflow on flush.
        pendingSpace += text.substr(0, MaxText + 1 - pendingSpace.size());
    }
    void startRichElement(const std::string &name, size_t depth, bool supportedNamespace) {
        static const std::set<std::string> inlineTags{
            "span", "b", "strong", "i", "em", "u", "s", "strike", "sub", "sup", "font", "code", "a"};
        if (!supportedNamespace ||
            (name != "html" && name != "body" && name != "p" && name != "br" && !inlineTags.count(name))) {
            skippedDepth = depth;
            omitRichSubtree(name);
        } else if (name == "p") {
            ++paragraphs;
            pendingSpace.clear();
            // Emit the separator here even if the next paragraph is empty.
            if (paragraphEnded || hasContent) {
                paragraphEnded = false;
                appendRich("\n");
            }
        } else if (name == "br") {
            appendRich("\n");
        } else if (name == "html" || name == "body") {
            pendingSpace.clear();
        }
    }
    void start(const std::string &name, const Attributes &a, bool supportedNamespace) {
        std::string parent = elements.empty() ? "" : elements.back();
        elements.push_back(name);
        size_t depth = elements.size();
        if (depth > MaxDepth * 2 || a.size() > 100 || topics.size() > MaxTopics) { error = "Import resource limit"; return; }
        for (const auto &attribute : a) if (attribute.second.size() > MaxText) { error = "Attribute text limit"; return; }
        if (skippedDepth) return;
        auto value = [&](const std::string &key) { auto found = a.find(key); return found == a.end() ? std::string() : found->second; };
        if (rich != Rich::None) {
            startRichElement(name, depth, supportedNamespace);
        } else if (!supportedNamespace && name != "richcontent") {
            skippedDepth = depth;
            omissions["Namespaced element omitted: " + reportedName(name)].add(stack.empty() ? 0 : stack.back());
        } else if (name == "map") {
            if (sawMap || depth != 1) { error = "One map document required"; return; }
            sawMap = true;
            auto version = value("version");
            if (version != "freeplane 1.13.3" && version != "freeplane 1.12.15" &&
                version != "1.0.1" && version != "freeplane 1.9.8")
                losses.insert("Unrecognized map version: imported bounded structural subset only");
            for (const auto &attribute : a) if (attribute.first != "version") losses.insert("Map attribute omitted: " + reportedName(attribute.first));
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
            topics.push_back({id, stack.empty() ? -1 : static_cast<int>(stack.back()), value("POSITION") == "left" ? -1 : 1, value("FOLDED") == "true", value("TEXT"), {}, link, {}});
            stack.push_back(id);
            const std::set<std::string> supported{"ID", "TEXT", "POSITION", "FOLDED", "LINK"};
            for (const auto &attribute : a) if (!supported.count(attribute.first)) losses.insert("Node attribute omitted: " + reportedName(attribute.first));
        } else if (name == "richcontent" && parent == "node") {
            if (!supportedNamespace) {
                skippedDepth = depth;
                recordRich("Namespaced richcontent wrapper omitted");
                return;
            }
            const auto type = value("TYPE");
            if (type == "NODE") rich = Rich::Label;
            else if (type == "NOTE") rich = Rich::Note;
            if (rich == Rich::None) {
                skippedDepth = depth;
                // Never echo arbitrary attribute values into the line-based report.
                recordRich(type == "DETAILS" ? "Unsupported richcontent TYPE=DETAILS omitted"
                                             : "Unknown or missing richcontent TYPE omitted");
            } else if (!field().empty()) {
                skippedDepth = depth;
                rich = Rich::None;
                recordRich("Kept existing text, skipped additional richcontent TYPE=" + type);
            } else {
                richDepth = depth;
                paragraphs = 0;
                paragraphEnded = hasContent = false;
                recordRich("richcontent TYPE=" + type + " lost formatting and attributes");
            }
        } else if (name == "arrowlink" && parent == "node") {
            if (arrows.size() >= MaxTopics * 2) { error = "Crosslink limit"; return; }
            arrows.push_back({stack.back(), value("DESTINATION"), value("MIDDLE_LABEL")});
            for (const auto &attribute : a) if (attribute.first != "DESTINATION" && attribute.first != "MIDDLE_LABEL") losses.insert("Connector attribute omitted: " + reportedName(attribute.first));
        } else if (name == "icon" && parent == "node") {
            auto &icons = topics[stack.back() - 1].icons;
            if (!icons.empty()) icons += ',';
            icons += value("BUILTIN");
            std::u16string units; decodeUTF8(icons, &units);
            if (units.size() > MaxText) { error = "Icon limit"; return; }
            losses.insert("Icons retained as inert names; original artwork not imported");
            for (const auto &attribute : a) if (attribute.first != "BUILTIN") losses.insert("Icon attribute omitted: " + reportedName(attribute.first));
        } else {
            skippedDepth = depth;
            omissions["Element omitted, never executed: " + reportedName(name)].add(stack.empty() ? 0 : stack.back());
        }
        if (losses.size() + omissions.size() > MaxReportCategories) error = "Unsupported feature report limit";
    }
    void end() {
        const auto &name = elements.back();
        // Preserve trailing whitespace after inline text. A flush can itself
        // overflow the field, so check skippedDepth after it, even at wrapper end.
        bool wrapper = isWrapper(name);
        if (!skippedDepth && rich != Rich::None && wrapper && !pendingSpace.empty() &&
            !paragraphEnded && !field().empty()) appendRich("");
        if (skippedDepth == elements.size()) skippedDepth = 0;
        else if (!skippedDepth && rich != Rich::None) {
            // Defer the break so the last paragraph adds no trailing newline.
            if (name == "p") { --paragraphs; paragraphEnded = true; }
            if (wrapper) pendingSpace.clear();
            if (elements.size() == richDepth) rich = Rich::None;
        } else if (!skippedDepth && name == "node" && !stack.empty()) stack.pop_back();
        elements.pop_back();
    }
};
} // namespace

extern "C" uint64_t moxi_mm_read(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto data = readBounded(path, error, false, MaxBytes);
    if (error.empty() && !decodeUTF8(data.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    auto digest = revision(data);
    bool pending = pendingRecovery(path, data, digest, nullptr, error);
    return result(true, data.bytes, pending ? Pending : error.empty() ? "Loaded local file" : "Cannot inspect recovery file", digest);
}
extern "C" uint64_t moxi_mm_destination(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    if (reservedDestination(path)) return fail(Reserved);
    std::string error; auto data = readBounded(path, error, true, MaxBytes);
    return error.empty() ? result(true, {}, {}, revision(data)) : fail(error);
}
extern "C" uint64_t moxi_mm_write(const char *path, const char *text, const char *expected, int recovery) {
    return moxi_mm_write_checked(path, text, expected, recovery, nullptr);
}
extern "C" uint64_t moxi_mm_write_checked(const char *path, const char *text, const char *expected,
                                           int recovery, const char *snapshot) {
    if (!validPath(path) || !text || !expected || !decodeUTF8(text)) return fail("UTF-8 required; NUL rejected");
    if (reservedDestination(path)) return fail(Reserved);
    const std::string file(path), digest(expected);
    auto write = files::replaceChecked(file, MaxBytes, digest,
        [&](const FileData &prior, std::string &error) -> files::Replacement {
            // Both destinations share a lock. A base save would invalidate
            // the pending snapshot just as surely as overwriting it would.
            if (pendingRecovery(file, prior, digest, snapshot, error)) error = Pending;
            if (!error.empty()) return {};
            auto prefix = recovery ? envelope(digest) : std::string();
            return {recovery ? file + ".recovery" : file, prefix + text, MaxBytes + prefix.size()};
        });
    if (write.status == files::WriteStatus::Conflict)
        return fail("External file change: reopen or save to another path");
    if (write.status == files::WriteStatus::Failed) return fail(write.message);
    if (write.message.empty())
        write.message = recovery ? "Recovery snapshot written; saved file unchanged" : "Atomically saved";
    return result(true, {}, write.message, recovery ? digest : write.digest, recovery ? write.digest : "");
}
extern "C" uint64_t moxi_mm_recover(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto base = readBounded(path, error, true, MaxBytes);
    if (!error.empty()) return fail(error);
    auto prefix = envelope(revision(base));
    auto recovery = readBounded(std::string(path) + ".recovery", error, false, MaxBytes + prefix.size());
    if (error.empty() && !decodeUTF8(recovery.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    if (!startsWith(recovery.bytes, prefix)) return fail("Recovery is interrupted, malformed or belongs to a different saved revision");
    return result(true, recovery.bytes.substr(prefix.size()), "Recovered in memory; saved file remains unchanged", revision(base), sha(recovery.bytes));
}
extern "C" uint64_t moxi_mm_import(const char *path) {
    if (!validPath(path)) return fail("Cannot read regular local file");
    std::string error; auto data = readBounded(path, error, false, MaxBytes);
    if (error.empty() && !decodeUTF8(data.bytes)) error = "UTF-8 required; NUL rejected";
    if (!error.empty()) return fail(error);
    std::string upper = data.bytes;
    for (char &c : upper) if (c >= 'a' && c <= 'z') c -= 'a' - 'A';
    if (upper.find("<!DOCTYPE") != std::string::npos || upper.find("<!ENTITY") != std::string::npos) return fail("DTD/entity declarations forbidden");
    // HUGE lifts libxml's smaller generic nesting cap; the app imposes its own
    // byte, depth, attribute, topic and crosslink limits during every element.
    bool xmlError = false;
    std::unique_ptr<_xmlTextReader, decltype(&xmlFreeTextReader)> reader(xmlReaderForMemory(data.bytes.data(), static_cast<int>(data.bytes.size()), nullptr, "UTF-8", XML_PARSE_NONET | XML_PARSE_HUGE), xmlFreeTextReader);
    if (!reader) return fail("Malformed XML or missing root");
    // Namespace errors can leave xmlTextReaderRead returning success,
    // including inside a subtree whose contents we ignore.
    xmlTextReaderSetErrorHandler(reader.get(), [](void *flag, const char *, xmlParserSeverities severity,
                                                xmlTextReaderLocatorPtr) {
        if (severity == XML_PARSER_SEVERITY_ERROR || severity == XML_PARSER_SEVERITY_VALIDITY_ERROR)
            *static_cast<bool *>(flag) = true;
    }, &xmlError);
    xmlTextReaderSetParserProp(reader.get(), XML_PARSER_LOADDTD, 0);
    xmlTextReaderSetParserProp(reader.get(), XML_PARSER_SUBST_ENTITIES, 0);
    Importer importer;
    TextBreaks breaks{data.bytes};
    int status;
    while ((status = xmlTextReaderRead(reader.get())) == 1 && !xmlError && importer.error.empty()) {
        int type = xmlTextReaderNodeType(reader.get());
        if (type == XML_READER_TYPE_ELEMENT) {
            // XHTML is a content vocabulary, never a Freeplane wrapper.
            bool inRich = importer.rich != Importer::Rich::None;
            auto local = xmlTextReaderConstLocalName(reader.get());
            auto rawName = inRich || xmlStrEqual(local, BAD_CAST "richcontent")
                ? local : xmlTextReaderConstName(reader.get());
            std::string name = rawName ? reinterpret_cast<const char *>(rawName) : "";
            auto uri = xmlTextReaderConstNamespaceUri(reader.get());
            bool supportedNamespace = !uri || !*uri ||
                (inRich && xmlStrEqual(uri, BAD_CAST "http://www.w3.org/1999/xhtml"));
            bool empty = xmlTextReaderIsEmptyElement(reader.get()) == 1;
            Attributes attributes;
            if (xmlTextReaderMoveToFirstAttribute(reader.get()) == 1) {
                do {
                    auto key = xmlTextReaderConstName(reader.get()), value = xmlTextReaderConstValue(reader.get());
                    attributes[reinterpret_cast<const char *>(key)] = value ? reinterpret_cast<const char *>(value) : "";
                } while (xmlTextReaderMoveToNextAttribute(reader.get()) == 1);
                xmlTextReaderMoveToElement(reader.get());
            }
            importer.start(name, attributes, supportedNamespace);
            if (empty) importer.end();
        } else if (type == XML_READER_TYPE_END_ELEMENT) importer.end();
        else if (type == XML_READER_TYPE_TEXT || type == XML_READER_TYPE_CDATA ||
                 type == XML_READER_TYPE_WHITESPACE || type == XML_READER_TYPE_SIGNIFICANT_WHITESPACE) {
            auto value = xmlTextReaderConstValue(reader.get());
            if (!value) continue;
            std::string_view text(reinterpret_cast<const char *>(value));
            // libxml2 can coalesce adjacent CDATA. Split literal breaks
            // consistently without advancing the normal text's LF cursor.
            const bool literal = type == XML_READER_TYPE_CDATA;
            size_t start = 0;
            // Outside CDATA, XML normalizes raw CR and CRLF to LF.
            // A remaining CR is a reference and consumes no source LF.
            for (auto i = text.find_first_of("\r\n"); i != text.npos; i = text.find_first_of("\r\n", i + 1)) {
                if (!literal && text[i] == '\n' && !breaks.nextIsReference()) continue;
                importer.characters(text.substr(start, i - start), literal);
                importer.characters(text.substr(i, 1), true);
                start = i + 1;
            }
            importer.characters(text.substr(start), literal);
        }
    }
    if (status < 0 || xmlError || !importer.error.empty() || importer.roots != 1) return fail(importer.error.empty() ? "Malformed XML or missing root" : importer.error);
    std::string output = "MOXI-MINDMAP\t1\t1\t" + std::to_string(importer.topics.size() + 1) + "\t0\n";
    for (const auto &n : importer.topics) output += "T\t" + std::to_string(n.id) + "\t" + std::to_string(n.parent) + "\t" + std::to_string(n.side) + "\t0\t0\t" + (n.folded ? "1" : "0") + "\t" + escape(n.text) + "\t" + escape(n.note) + "\t" + escape(n.link) + "\t\t" + escape(n.icons) + "\n";
    size_t edges = 0;
    bool dangling = false;
    for (const auto &arrow : importer.arrows) {
        auto found = importer.ids.find(arrow.target);
        if (found == importer.ids.end() || found->second == arrow.source) { dangling = true; continue; }
        output += "L\t" + std::to_string(++edges) + "\t" + std::to_string(arrow.source) + "\t" + std::to_string(found->second) + "\t" + escape(arrow.label) + "\n";
    }
    if (output.size() > MaxBytes) return fail("Imported document byte limit");
    // Ordinary categories take priority regardless of parse order. The base
    // resolves connectors after its category check. Keep that late warning
    // even at capacity, without growing the list beyond 128 entries.
    std::string report = "Imported " + std::to_string(importer.topics.size()) + " topics, " + std::to_string(edges) + " connectors. Source unchanged.";
    for (const auto &[message, entry] : importer.omissions) importer.losses.insert(entry.describe(message));
    auto addSummary = [&](const std::string &message) {
        if (importer.losses.size() < MaxReportCategories) importer.losses.insert(message);
        else report += " " + message + ".";
    };
    if (dangling) addSummary("Dangling/self connector omitted");
    for (const auto &[message, drop] : importer.drops) {
        auto detail = drop.events.describe(message);
        if (drop.events.count > 1) detail += " (topics: " + drop.topics + ")";
        addSummary(detail);
    }
    if (importer.losses.size() + importer.richWarnings.size() > MaxReportCategories) {
        addSummary(importer.richTotal.describe("Rich content warnings (formatting, conflicts or omissions)"));
    } else {
        for (const auto &[message, entry] : importer.richWarnings) importer.losses.insert(entry.describe(message));
    }
    report += '\n';
    if (importer.losses.empty()) report += "No unsupported features encountered in the supported subset.";
    else for (auto it = importer.losses.begin(); it != importer.losses.end(); ++it) { if (it != importer.losses.begin()) report += '\n'; report += *it; }
    return result(true, output, report, sha(data.bytes));
}
extern "C" uint64_t moxi_mm_draft_path(const char *directory) {
    if (!validPath(directory)) return fail("Cannot create private draft recovery directory");
    auto path = files::suggestPath(directory, ".moxi");
    if (path.empty()) return fail("Cannot create private draft recovery directory");
    return result(true, path, {}, files::Absent);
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
