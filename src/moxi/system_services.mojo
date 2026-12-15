"""Optional system settings and user-data locations through a scalar host ABI."""
from std.collections import List
from std.ffi import external_call


def application_support_directory() raises -> String:
    var buffer = List[UInt8]()
    buffer.resize(4096, fill=0)
    var length = external_call["moxi_system_application_support_directory", Int64](buffer.unsafe_ptr(), Int64(len(buffer)))
    if length < 0:
        raise Error("Application support directory is unavailable or too long")
    buffer.resize(Int(length), fill=0)
    return String(from_utf8=buffer)


def reduced_motion() -> Bool:
    return external_call["moxi_system_reduced_motion", Int32]() != 0
