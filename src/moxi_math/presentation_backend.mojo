"""Host transport for math scenes, text input and clipboard transfers.

Calls borrow UTF-8 for the duration of the call. Read results are copied
before the host advances its input or clipboard queue.
"""
from std.ffi import external_call
from moxi.geometry import Rect
from moxi.event import Event, NONE_KIND


def begin_keymap():
    external_call["moxi_math_keymap_begin", NoneType]()


def bind_key(key: Int, modifiers: Int):
    external_call["moxi_math_keymap_add", NoneType](Int32(key), Int32(modifiers))


def source_click(x: Float32, y: Float32):
    external_call["moxi_math_source_click", NoneType](x, y)


def source_selection(var source: String) -> Tuple[Int, Int]:
    var text = source.as_c_string_span()
    return (
        Int(external_call["moxi_math_source_endpoint", Int32](text.ptr(), Int32(0))),
        Int(external_call["moxi_math_source_endpoint", Int32](text.ptr(), Int32(1))),
    )


def discard_addressed_input():
    external_call["moxi_math_discard_addressed_input", NoneType]()


def publish_input(var text: String, start: Int, end: Int, focused: Bool, caret: Rect):
    external_call["moxi_math_input_state", NoneType](
        text.as_c_string_span().ptr(), Int32(start), Int32(end), Int32(focused),
        caret.x, caret.y, caret.width, caret.height,
    )


def copy_fragment(var text: String, var format: String, var fragment: String):
    external_call["moxi_math_clipboard", NoneType](
        text.as_c_string_span().ptr(), format.as_c_string_span().ptr(), fragment.as_c_string_span().ptr(),
    )


def read_clipboard(var format: String, var prefix: String, limit: Int) -> Optional[String]:
    """An over-limit payload is distinct from an empty clipboard."""
    var count = Int(external_call["moxi_math_paste_begin", Int32](
        format.as_c_string_span().ptr(), prefix.as_c_string_span().ptr(), Int32(limit),
    ))
    if count < 0:
        return None
    var text = String("")
    for i in range(count):
        text += chr(Int(external_call["moxi_math_paste_codepoint", Int32](Int32(i))))
    return text^


def begin_scene(viewport: Rect, ox: Float32, oy: Float32, zoom: Float32):
    external_call["moxi_math_scene_begin", NoneType](
        viewport.x, viewport.y, viewport.width, viewport.height, ox, oy, zoom,
    )


def add_region(viewport: Rect, ox: Float32, oy: Float32, zoom: Float32, opaque: Bool):
    external_call["moxi_math_scene_region", NoneType](
        viewport.x, viewport.y, viewport.width, viewport.height, ox, oy, zoom, Int32(opaque),
    )


def scene_item(kind: Int, glyph: Int, x: Float32, y: Float32, width: Float32, height: Float32, tone: Int = 0):
    external_call["moxi_math_scene_item", NoneType](Int32(kind), Int32(glyph), x, y, width, height, Int32(tone))


def semantic(var label: String, var value: String, bounds: Rect):
    external_call["moxi_math_semantic", NoneType](
        label.as_c_string_span().ptr(), value.as_c_string_span().ptr(),
        bounds.x, bounds.y, bounds.width, bounds.height,
    )


def composition(var text: String, x: Float32, y: Float32):
    external_call["moxi_math_composition", NoneType](text.as_c_string_span().ptr(), x, y)


def end_scene(track_source_selection: Bool):
    external_call["moxi_math_scene_end", NoneType]()
    external_call["moxi_math_track_source_selection", NoneType](Int32(track_source_selection))


def poll_input() -> Event:
    var event = Event()
    event.kind = Int(external_call["moxi_math_input_poll", Int32]())
    if event.kind == NONE_KIND:
        return event
    event.key = Int(external_call["moxi_math_input_field", Int32](Int32(0)))
    event.modifiers = Int(external_call["moxi_math_input_field", Int32](Int32(1)))
    event.key_repeat = external_call["moxi_math_input_field", Int32](Int32(4)) != 0
    event.replacement_start = Int(external_call["moxi_math_input_field", Int32](Int32(2)))
    event.replacement_end = Int(external_call["moxi_math_input_field", Int32](Int32(3)))
    var length = Int(external_call["moxi_math_input_length", Int32]())
    for i in range(length):
        event.text += chr(Int(external_call["moxi_math_input_codepoint", Int32](Int32(i))))
    return event
