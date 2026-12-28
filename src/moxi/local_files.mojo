"""Checked local host file operations."""

from std.ffi import external_call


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
