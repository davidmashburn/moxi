#pragma once
#include <cstddef>
#include <functional>
#include <string>

namespace moxi::files {
inline constexpr const char *Absent = "absent";
struct FileData { bool present = false; std::string bytes; };
std::string sha(const std::string &bytes);
std::string revision(const FileData &data);
// Reads own their bytes. Pass an empty error string. An allowed missing file
// returns !present without error. All other read failures populate error.
FileData readBounded(const std::string &path, std::string &error, bool absentOK, size_t byteLimit);

struct Replacement { std::string path, bytes; size_t byteLimit; };
enum class WriteStatus { Failed, Conflict, Saved };
struct WriteResult { WriteStatus status; std::string message, digest; };
// Prepare runs synchronously after checking expected, under the base lock.
// It may inspect related files and select one replacement in the same lock
// domain. Set error to veto. Saved with a message means publication succeeded
// but directory durability is uncertain. Only cooperating writers serialize.
using Prepare = std::function<Replacement(const FileData &base, std::string &error)>;
WriteResult replaceChecked(const std::string &base, size_t baseLimit,
                           const std::string &expected, const Prepare &prepare);
// Creates missing directories and suggests a random unused-looking path.
// Does not reserve the name. Use Absent for the first checked write.
std::string suggestPath(const std::string &directory, const std::string &suffix);
} // namespace moxi::files
