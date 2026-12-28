"""Atomic desktop SVG output and optional PDF/PNG conversion."""

from std.ffi import external_call

comptime EXPORT_OK = 0
comptime EXPORT_IO = 1
comptime EXPORT_DEPENDENCY = 2
comptime EXPORT_TIMEOUT = 4

def write_svg(var svg: String, var path: String, var format: String) raises:
    var c_svg = svg.as_c_string_span()
    var c_path = path.as_c_string_span()
    var c_format = format.as_c_string_span()
    var result = external_call["moxi_write_svg_export", Int32](c_svg.ptr(), c_path.ptr(), c_format.ptr())
    if result == EXPORT_DEPENDENCY:
        raise Error("PNG/PDF export requires rsvg-convert on PATH or MOXI_FDG_RSVG pointing to it; SVG remains available")
    if result == EXPORT_TIMEOUT:
        raise Error("rsvg-convert timed out; existing destination preserved; increase MOXI_FDG_EXPORT_TIMEOUT_MS for a longer conversion")
    if result == EXPORT_IO:
        raise Error("Cannot write export path; existing destination preserved")
    if result != EXPORT_OK:
        raise Error("rsvg-convert failed; existing destination preserved")
