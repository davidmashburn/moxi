"""Scalar immediate commands shared by portable apps and native presenters.

The matching C contract is native/hosts/moxi_app.h. No toolkit types cross it.
"""
from std.ffi import external_call
from std.memory import stack_allocation

comptime STATE_BYTES = 2048
comptime STATE_ALIGNMENT = 16
comptime ACTION = 20
comptime POINTER_DOWN = 1
comptime POINTER_UP = 5
comptime POINTER_MOVE = 6
comptime TOUCH_BEGIN = 16
comptime TOUCH_UPDATE = 17
comptime TOUCH_END = 18
comptime POINTER_CANCEL = 19
comptime FONT_SYSTEM = 0
comptime FONT_SERIF = 1
comptime WEIGHT_REGULAR = 0
comptime WEIGHT_BOLD = 1
comptime ALIGN_LEFT = 0
comptime ALIGN_CENTER = 1
comptime CONTROL_BUTTON = 1
comptime CONTROL_SLIDER = 2
comptime CONTROL_SWITCH = 3
comptime STYLE_PRIMARY = 1
comptime STYLE_SECONDARY = 2


trait HostedApp:
    """Per-window value state. The host owns storage and drives these methods."""

    def __init__(out self):
        ...

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        ...

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        ...

    def text_input(mut self, id: Int32, value: String):
        """Receive a native editor's complete UTF-8 value for a stable field ID."""
        pass


def clamp(value: Float32, low: Float32, high: Float32) -> Float32:
    return max(low, min(high, value))


def begin(color: UInt32):
    external_call["moxi_host_begin", NoneType](color)


def end():
    external_call["moxi_host_end", NoneType]()


def clip(x: Float32, y: Float32, width: Float32, height: Float32, radius: Float32):
    external_call["moxi_host_clip", NoneType](x, y, width, height, radius)


def pop_clip():
    external_call["moxi_host_pop_clip", NoneType]()


def rect(x: Float32, y: Float32, width: Float32, height: Float32,
         radius: Float32, color: UInt32):
    external_call["moxi_host_rect", NoneType](x, y, width, height, radius, color)


def vertical_gradient(x: Float32, y: Float32, width: Float32, height: Float32,
                      top: UInt32, bottom: UInt32):
    external_call["moxi_host_vertical_gradient", NoneType](x, y, width, height, top, bottom)


def ellipse(x: Float32, y: Float32, width: Float32, height: Float32,
            color: UInt32):
    external_call["moxi_host_ellipse", NoneType](x, y, width, height, color)


def stroke_ellipse(x: Float32, y: Float32, width: Float32, height: Float32,
                   stroke_width: Float32, color: UInt32):
    external_call["moxi_host_stroke_ellipse", NoneType](x, y, width, height, stroke_width, color)


def line(x1: Float32, y1: Float32, x2: Float32, y2: Float32,
         width: Float32, color: UInt32):
    external_call["moxi_host_line", NoneType](x1, y1, x2, y2, width, color)


def text(id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
         value: String, size: Float32, face: Int32 = FONT_SYSTEM,
         weight: Int32 = WEIGHT_REGULAR, align: Int32 = ALIGN_LEFT,
         color: UInt32 = 0x000000FF):
    var source = value
    var native = source.as_c_string_span()
    external_call["moxi_host_text", NoneType](
        id, x, y, width, height, native.ptr(), size, face, weight, align, color)


def text_field(id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
               value: String, placeholder: String, label: String,
               size: Float32 = 16, fill: UInt32 = 0xFFFFFFFF,
               foreground: UInt32 = 0x000000FF, border: UInt32 = 0x808080FF,
               radius: Float32 = 8):
    """Declare a retained native single-line editor; edits call HostedApp.text_input."""
    var source = value
    var native = source.as_c_string_span()
    var placeholder_source = placeholder
    var native_placeholder = placeholder_source.as_c_string_span()
    var label_source = label
    var native_label = label_source.as_c_string_span()
    external_call["moxi_host_text_field", NoneType](
        id, x, y, width, height, native.ptr(), native_placeholder.ptr(),
        native_label.ptr(), size, fill, foreground, border, radius)


def integer_text[prefix: StringLiteral](
    id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
    value: Int64, size: Float32, face: Int32 = FONT_SYSTEM,
    align: Int32 = ALIGN_LEFT, color: UInt32 = 0x000000FF,
):
    """Draw a prefixed integer without allocating a formatted string."""
    comptime prefix_size = StringSlice(prefix).byte_length()
    # At most 20 characters for a signed 64-bit integer, plus a NUL.
    var buffer = stack_allocation[prefix_size + 21, UInt8]()
    var bytes = StringSlice(prefix).as_bytes()
    for i in range(prefix_size):
        buffer[unsafe_offset=i] = bytes[i]
    var start = prefix_size
    var magnitude = UInt64(value)
    if value < 0:
        buffer[unsafe_offset=start] = 45  # '-'
        start += 1
        magnitude = UInt64(0) - magnitude
    var last = start
    var digits = magnitude
    while digits >= 10:
        digits //= 10
        last += 1
    buffer[unsafe_offset=last + 1] = 0
    for pos in range(last, start - 1, -1):
        buffer[unsafe_offset=pos] = 48 + UInt8(magnitude % 10)
        magnitude //= 10
    external_call["moxi_host_text", NoneType](
        id, x, y, width, height, buffer, size, face,
        Int32(WEIGHT_REGULAR), align, color)


def button(id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
           label: String, glyph: String, style: Int32,
           fill: UInt32, foreground: UInt32, radius: Float32):
    var source = label
    var native = source.as_c_string_span()
    var glyph_source = glyph
    var native_glyph = glyph_source.as_c_string_span()
    external_call["moxi_host_control", NoneType](
        Int32(CONTROL_BUTTON), id, x, y, width, height, native.ptr(),
        native_glyph.ptr(), radius,
        Float32(0), Float32(0), Float32(1), style, fill, foreground)


def switch_control(id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
                   label: String, checked: Bool, foreground: UInt32, tint: UInt32):
    var source = label
    var native = source.as_c_string_span()
    var glyph = String("")
    var native_glyph = glyph.as_c_string_span()
    external_call["moxi_host_control", NoneType](
        Int32(CONTROL_SWITCH), id, x, y, width, height, native.ptr(), native_glyph.ptr(),
        Float32(0), Float32(Int(checked)), Float32(0), Float32(1),
        Int32(STYLE_PRIMARY), tint, foreground)


def control_state(id: Int32, enabled: Bool, selected: Bool):
    """Apply semantic state to a control declared in this frame."""
    external_call["moxi_host_control_state", NoneType](id, Int32(enabled), Int32(selected))


def slider(id: Int32, x: Float32, y: Float32, width: Float32, height: Float32,
           label: String, value: Float32, minimum_track: UInt32, maximum_track: UInt32):
    var source = label
    var native = source.as_c_string_span()
    var glyph = String("")
    var native_glyph = glyph.as_c_string_span()
    external_call["moxi_host_control", NoneType](
        Int32(CONTROL_SLIDER), id, x, y, width, height, native.ptr(),
        native_glyph.ptr(), Float32(0),
        value, Float32(0), Float32(1), Int32(STYLE_PRIMARY),
        minimum_track, maximum_track)
