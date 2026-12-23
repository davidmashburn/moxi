"""Bounded local file operations for the standalone workbench."""

from std.ffi import external_call

from .workbench_data import WORKBENCH_MAX_CSV_BYTES


def read_workbench_csv(path: String) raises -> String:
    """Read at most the import limit plus one byte, rejecting oversized input."""
    with open(path, "r") as source:
        var contents = source.read(WORKBENCH_MAX_CSV_BYTES + 1)
        if contents.byte_length() > WORKBENCH_MAX_CSV_BYTES:
            raise Error("CSV exceeds the 32 MiB file limit")
        return contents


def write_workbench_export(path: String, contents: String) raises:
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
