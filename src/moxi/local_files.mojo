"""Checked local host file operations."""

from std.ffi import external_call
from std.os import getenv


def temporary_path(name: String) -> String:
    """Resolve a simple filename in the host temp directory without creating it.

    Honor TMPDIR, TEMP, then TMP. Fall back to /tmp on existing Unix hosts.
    Names are stable across exports. The caller owns overwrite and error policy.
    """
    var directory = getenv("TMPDIR", "")
    if not directory:
        directory = getenv("TEMP", "")
    if not directory:
        directory = getenv("TMP", "")
    if not directory:
        directory = "/tmp"
    if directory.endswith("/") or directory.endswith("\\"):
        return String(directory, name)
    return String(directory, "/", name)


def write_text_checked(path: String, contents: String) raises:
    """Write all UTF-8 bytes, checking writes and the final close."""
    var destination = open(path, "w")
    var bytes = contents.as_bytes()
    var offset = 0
    while offset < len(bytes):
        var written = external_call["write", Int](
            destination.handle,
            bytes.unsafe_ptr().unsafe_offset(offset),
            len(bytes) - offset,
        )
        if written <= 0:
            raise Error("Could not write the complete export")
        offset += written

    # FileHandle owns cleanup on write errors. On success, disarm its
    # destructor before close, since even a failed close may release the fd.
    var descriptor = Int32(destination.handle)
    destination.handle = -1
    if external_call["close", Int32](descriptor) != 0:
        raise Error("Could not close the export file")



def enter_directory(var path: String) raises:
    if external_call["chdir", Int32](path.as_c_string_span().ptr()) != 0:
        raise Error(String("Could not enter directory: ", path))


def write_atomic(var path: String, var content: String) -> Int32:
    return external_call["moxi_file_write_utf8_atomic", Int32](path.as_c_string_span().ptr(), content.as_c_string_span().ptr())
