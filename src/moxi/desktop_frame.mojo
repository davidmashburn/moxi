"""Immediate drawing and controls for a desktop host with a current window.

Positions are logical points, colors use unit RGBA and slots retain native
control identity across frames. Text is borrowed for the duration of one call.
"""

from std.ffi import external_call
from .geometry import Rect
from .palette import Color


def begin_frame():
    external_call["moxi_window_begin_frame", NoneType]()


def end_frame():
    external_call["moxi_window_end_frame", NoneType]()


def begin_accessibility():
    external_call["moxi_window_begin_accessibility", NoneType]()


def end_accessibility():
    external_call["moxi_window_end_accessibility", NoneType]()


def begin_custom_paint():
    external_call["moxi_window_begin_custom_paint", NoneType]()


def focus_canvas():
    external_call["moxi_window_focus_canvas", NoneType]()


def width() -> Float32:
    return external_call["moxi_window_width", Float32]()


def height() -> Float32:
    return external_call["moxi_window_height", Float32]()


def scale_factor() -> Float32:
    return external_call["moxi_window_scale_factor", Float32]()


def label(
        slot: Int32, var text: String, bounds: Rect, ink: Color,
        size: Float32, wrap: Int32,
    ):
    external_call["moxi_window_set_label_at", NoneType](
        slot, text.as_c_string_span().ptr(), bounds.x, bounds.y,
        bounds.width, bounds.height, ink.red, ink.green,
        ink.blue, ink.alpha, size, wrap,
    )


def button(
        slot: Int32, var text: String, bounds: Rect, fill: Color,
        ink: Color, radius: Float32, size: Float32, wrap: Int32,
        focused: Int32, hovered: Int32, pressed: Int32, enabled: Int32,
    ):
    external_call["moxi_window_set_button_at", NoneType](
        slot, text.as_c_string_span().ptr(), bounds.x, bounds.y,
        bounds.width, bounds.height, fill.red, fill.green,
        fill.blue, fill.alpha, ink.red, ink.green,
        ink.blue, ink.alpha, radius, size,
        wrap, focused, hovered, pressed,
        enabled,
    )


def field(
        slot: Int32, var text: String, bounds: Rect, fill: Color,
        ink: Color, radius: Float32, size: Float32, wrap: Int32,
        focused: Int32, cursor: Int32, start: Int32, end: Int32,
        var composition: String, composition_start: Int32, composition_end: Int32,
    ):
    external_call["moxi_window_set_text_input_at", NoneType](
        slot, text.as_c_string_span().ptr(), bounds.x, bounds.y,
        bounds.width, bounds.height, fill.red, fill.green,
        fill.blue, fill.alpha, ink.red, ink.green,
        ink.blue, ink.alpha, radius, size,
        wrap, focused, cursor, start,
        end, composition.as_c_string_span().ptr(), composition_start, composition_end,
    )


def surface(fill: Color):
    external_call["moxi_window_set_surface", NoneType](fill.red, fill.green, fill.blue, fill.alpha)


def clip(enabled: Int32, bounds: Rect):
    external_call["moxi_window_set_clip", NoneType](enabled, bounds.x, bounds.y, bounds.width, bounds.height)


def line(
        x1: Float32, y1: Float32, x2: Float32, y2: Float32,
        ink: Color, width: Float32,
    ):
    external_call["moxi_window_add_custom_line", NoneType](x1, y1, x2, y2, ink.red, ink.green, ink.blue, ink.alpha, width)


def rounded_rect(
        bounds: Rect, fill: Color, stroke: Color, width: Float32,
        radius: Float32,
    ):
    external_call["moxi_window_add_custom_rounded_rect", NoneType](
        bounds.x, bounds.y, bounds.width, bounds.height,
        fill.red, fill.green, fill.blue, fill.alpha,
        stroke.red, stroke.green, stroke.blue, stroke.alpha,
        width, radius,
    )


def bind_key(key: Int32, modifiers: Int32):
    external_call["moxi_window_bind_key", NoneType](key, modifiers)


def bind_unmarked_key(key: Int32, modifiers: Int32):
    """Bind an exact shortcut on the current window for its lifetime.

    Consume the shortcut without dispatch while a multiline editor has
    marked text. Otherwise deliver a key-down event to the document.
    """
    external_call["moxi_window_bind_unmarked_key", NoneType](key, modifiers)


def text_width(var text: String, size: Float32) -> Float32:
    return external_call["moxi_window_text_width", Float32](text.as_c_string_span().ptr(), size)


def wrapped_text_height(var text: String, size: Float32, width: Float32) -> Float32:
    return external_call["moxi_window_wrapped_text_height", Float32](text.as_c_string_span().ptr(), size, width)


def scroll_editor(enabled: Int32):
    external_call["moxi_window_set_editor_scrollable", NoneType](enabled)
