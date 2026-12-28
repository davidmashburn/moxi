"""Event injection and observations for hosts built with replay support.

Coordinates are logical points. Capture returns only after the host finishes
writing the image. The application keeps ownership of the path.
"""

from std.ffi import external_call
from .geometry import Rect


def capture(var path: String) -> Bool:
    return external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()) != 0


def pointer(kind: Int32, x: Float32, y: Float32, modifiers: Int32, count: Int32):
    external_call["moxi_replay_pointer", NoneType](kind, x, y, modifiers, count)


def inject(kind: Int32, x: Float32, y: Float32, key: Int32, modifiers: Int32):
    external_call["moxi_replay_inject", NoneType](kind, x, y, key, modifiers)


def key(code: Int32, modifiers: Int32):
    external_call["moxi_replay_key", NoneType](code, modifiers)


def resize(width: Float32, height: Float32):
    external_call["moxi_replay_resize", NoneType](width, height)


def thread_cpu_ns() -> UInt64:
    return external_call["moxi_replay_thread_cpu_ns", UInt64]()


def numeric_input(var text: String):
    external_call["moxi_replay_numeric_input", NoneType](text.as_c_string_span().ptr())


def dispatch_key(key: Int32, modifiers: Int32):
    external_call["moxi_replay_dispatch_key", NoneType](key, modifiers)


def replace_field_text(var text: String):
    external_call["moxi_replay_replace_field_text", NoneType](text.as_c_string_span().ptr())


def edit_last_character(var text: String):
    external_call["moxi_replay_edit_last_character", NoneType](text.as_c_string_span().ptr())


def label_fits(var text: String) -> Int32:
    return external_call["moxi_replay_label_fits", Int32](text.as_c_string_span().ptr())


def insert_text(var text: String):
    external_call["moxi_replay_insert_text", NoneType](text.as_c_string_span().ptr())


def input_ink(var text: String) -> Int32:
    return external_call["moxi_replay_input_ink", Int32](text.as_c_string_span().ptr())


def raster_builds() -> UInt64:
    return external_call["moxi_replay_raster_builds", UInt64]()


def select_all():
    external_call["moxi_replay_select_all", NoneType]()


def assert_host():
    external_call["moxi_replay_assert_host", NoneType]()


def press(item: Int32):
    external_call["moxi_replay_press", NoneType](item)


def choose_command(item: Int32):
    external_call["moxi_replay_choose_command", NoneType](item)


def command_enabled(item: Int32) -> Int32:
    return external_call["moxi_replay_command_enabled", Int32](item)


def post_pointer(kind: Int32, x: Float32, y: Float32):
    external_call["moxi_replay_post_pointer", NoneType](kind, x, y)


def tracking(entering: Int32, x: Float32, y: Float32):
    external_call["moxi_replay_tracking", NoneType](entering, x, y)


def editor_clear_events():
    external_call["moxi_text_replay_clear_events", NoneType]()


def editor_check_field_protocol():
    external_call["moxi_text_replay_check_field_protocol", NoneType]()


def editor_has_accessibility() -> Int32:
    return external_call["moxi_text_replay_has_accessibility", Int32]()


def editor_visible_control_roles() -> Int32:
    return external_call["moxi_text_replay_visible_control_roles", Int32]()


def editor_marked_text():
    external_call["moxi_text_replay_marked_text", NoneType]()


def editor_insert_text(var text: String):
    external_call["moxi_text_replay_insert_text", NoneType](text.as_c_string_span().ptr())


def editor_identity() -> UInt64:
    return external_call["moxi_text_replay_editor_identity", UInt64]()


def editor_caret_position(axis: Int32) -> Float64:
    return external_call["moxi_text_replay_caret_position", Float64](axis)


def editor_capture_text_range(var path: String, start: Int32, length: Int32):
    external_call["moxi_text_replay_capture_text_range", NoneType](path.as_c_string_span().ptr(), start, length)


def editor_check_projected_range(view: UInt64, source: UInt64, visible: Int32):
    external_call["moxi_text_replay_check_projected_range", NoneType](view, source, visible)


def canvas_capture(var path: String) -> Int32:
    return external_call["moxi_canvas_capture", Int32](path.as_c_string_span().ptr())


def canvas_editor_identity() -> UInt64:
    return external_call["moxi_canvas_editor_identity", UInt64]()


def canvas_editor_geometry(bounds: Rect, clip: Rect, font: Float32) -> Int32:
    return external_call["moxi_canvas_editor_geometry", Int32](
        bounds.x, bounds.y, bounds.width, bounds.height,
        clip.x, clip.y, clip.width, clip.height,
        font,
    )


def control_press(item: Int32):
    external_call["moxi_lifecycle_press", NoneType](item)


def control_snapshot(var name: String, flags: Int32):
    external_call["moxi_lifecycle_snapshot", NoneType](name.as_c_string_span().ptr(), flags)


def control_set_value(item: Int32, var text: String):
    external_call["moxi_lifecycle_set_value", NoneType](item, text.as_c_string_span().ptr())
