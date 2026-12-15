"""Portable scalar API for optional native window services."""
from std.ffi import external_call
from std.collections import List

@fieldwise_init
struct FileDialogMode(Equatable, ImplicitlyCopyable):
    var value: Int32
    comptime OPEN = Self(0)
    comptime SAVE = Self(1)


def choose_path(mode: FileDialogMode, title: String, default_name: String = "", extensions: String = "", initial_directory: String = "") raises -> String:
    """Present a caller-configured file dialog; empty means cancellation."""
    var native_title = title
    var native_name = default_name
    var native_extensions = extensions
    var native_directory = initial_directory
    var buffer = List[UInt8]()
    buffer.resize(4096, fill=0)
    var length = external_call["moxi_window_choose_path", Int64](
        mode.value, native_title.as_c_string_span().ptr(),
        native_name.as_c_string_span().ptr(), native_extensions.as_c_string_span().ptr(),
        native_directory.as_c_string_span().ptr(), buffer.unsafe_ptr(), Int64(len(buffer)))
    if length < 0:
        raise Error("Selected file path is too long or invalid")
    buffer.resize(Int(length), fill=0)
    return String(from_utf8=buffer)


def choose_save_path(title: String, default_name: String, extensions: String) raises -> String:
    """Present the caller's save policy; an empty path means cancellation."""
    var native_title = title
    var native_name = default_name
    var native_extensions = extensions
    var c_title = native_title.as_c_string_span()
    var c_name = native_name.as_c_string_span()
    var c_extensions = native_extensions.as_c_string_span()
    var buffer = List[UInt8]()
    buffer.resize(4096, fill=0)
    var length = external_call["moxi_window_choose_save_path", Int64](
        c_title.ptr(), c_name.ptr(), c_extensions.ptr(),
        buffer.unsafe_ptr(), Int64(len(buffer)))
    if length < 0:
        raise Error("Selected save path is too long or invalid")
    buffer.resize(Int(length), fill=0)
    return String(from_utf8=buffer)


def present_frame():
    external_call["moxi_window_present_frame", NoneType]()


def capture_frame(path: String) raises:
    """Capture offscreen native content, excluding desktop/window chrome."""
    var source = path
    var native = source.as_c_string_span()
    if external_call["moxi_window_capture_frame", Int32](native.ptr()) != 0:
        raise Error("Native content capture failed")
