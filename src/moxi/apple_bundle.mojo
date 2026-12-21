"""Read-only paths inside the Apple application bundle."""

from std.collections import List
from std.ffi import external_call


def ios_bundle_resource_path(stem: String) raises -> String:
    """Return an absolute UTF-8 path for a bundled resource stem, or empty."""
    var filename = stem
    if not stem.endswith(".ttf") and not stem.endswith(".otf"):
        filename = String(stem, ".ttf")
    var buffer = List[UInt8]()
    buffer.resize(1024, fill=0)
    var c_name = filename.as_c_string_span()
    var ok = external_call["moxi_ios_bundle_resource_path", Int32](
        c_name.ptr(),
        buffer.unsafe_ptr(),
        Int32(len(buffer)),
    )
    if ok == 0:
        return String("")
    var length = 0
    while length < len(buffer) and buffer[length] != 0:
        length += 1
    buffer.resize(length, fill=0)
    return String(from_utf8=buffer)