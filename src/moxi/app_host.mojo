"""Scalar immediate commands shared by portable apps and native presenters.

The matching C contract is native/hosts/moxi_app.h. No toolkit types cross it.
"""
from std.ffi import external_call
from std.memory import Pointer, stack_allocation

from .compositing import BlendMode
from .host_documents import DocumentTransfer, IMPORT_REJECT, PreparedImage
from .accessibility import ACTION_PRESS, AccessibilitySnapshot

comptime STATE_BYTES = 16384
comptime STATE_ALIGNMENT = 16
comptime ACTION = 20
comptime SEMANTIC_ACTION = 22
comptime SHORTCUT = 23
comptime MEMORY_PRESSURE = 24
comptime SHORTCUT_SHIFT = 1
comptime SHORTCUT_PRIMARY = 2
comptime SHORTCUT_TAB = 9
comptime SHORTCUT_ESCAPE = 27
comptime SHORTCUT_DELETE = 127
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
comptime ALIGN_RIGHT = 2
comptime CONTROL_BUTTON = 1
comptime CONTROL_SLIDER = 2
comptime CONTROL_SWITCH = 3
comptime STYLE_PRIMARY = 1
comptime STYLE_SECONDARY = 2
comptime STYLE_SWATCH = 3
comptime STYLE_TOOL = 4
comptime STYLE_COLOR_WELL = 5


# Mirrors native/hosts/moxi_ink_input.h. No borrowed native pointers survive delivery.
comptime INK_BEGIN = 1
comptime INK_UPDATE = 2
comptime INK_END = 3
comptime INK_CANCEL = 4
comptime INK_PREDICTIONS_CLEAR = 5
comptime INK_ESTIMATE_UPDATE = 6
comptime INK_PRESSURE = 2
comptime INK_PREDICTED = 8
comptime INK_INVERTED = 32


@fieldwise_init
struct InkInput(ImplicitlyCopyable):
    var sample_id: UInt64
    var timestamp: Float64
    var pointer_id: UInt32
    var phase: UInt32
    var x: Float32
    var y: Float32
    var pressure: Float32
    var altitude: Float32
    var azimuth: Float32
    var flags: UInt32


def is_button_press(kind: Int32, value: Float32) -> Bool:
    """Direct controls deliver ACTION. A semantic event carries an action code in x."""
    return kind == ACTION or (kind == SEMANTIC_ACTION and value == ACTION_PRESS)


def enable_ink(enabled: Bool, high_frame_rate: Bool = True):
    external_call["moxi_host_enable_ink", NoneType](Int32(enabled))
    external_call["moxi_host_set_ink_high_frame_rate", NoneType](
        Int32(enabled and high_frame_rate)
    )


def needs_shortcuts() -> Bool:
    """Declare a static table once per window, then update only its mask."""
    return external_call["moxi_host_needs_shortcuts", Int32]() != 0


def shortcut(id: Int, key: Int, modifiers: Int, title: String):
    """Declare slots 1..32 in order. Primary maps to the host's command modifier."""
    var source = title
    var label = source.as_c_string_span()
    external_call["moxi_host_shortcut", NoneType](Int32(id), Int32(key), Int32(modifiers), label.ptr())


def enable_shortcuts(mask: Int):
    external_call["moxi_host_enable_shortcuts", NoneType](UInt32(mask))


def begin_ink_layer(epoch: UInt64, count: Int) -> Int:
    return Int(external_call["moxi_host_begin_ink_layer", Int64](epoch, UInt64(count)))


def begin_split_ink_layer(epoch: UInt64, count: Int) -> Int:
    return Int(external_call["moxi_host_begin_split_ink_layer", Int64](epoch, UInt64(count)))


def end_split_ink_layer(completed: Int) -> Bool:
    return external_call["moxi_host_end_split_ink_layer", Int32](UInt64(completed)) != 0


def begin_upper_ink_layer(epoch: UInt64, count: Int) -> Int:
    return Int(external_call["moxi_host_begin_upper_ink_layer", Int64](epoch, UInt64(count)))


def end_upper_ink_layer(completed: Int) -> Bool:
    return external_call["moxi_host_end_upper_ink_layer", Int32](UInt64(completed)) != 0


def relabel_ink_layer(image: Int, epoch: UInt64, expected: Int, logical: Int) -> Bool:
    return external_call["moxi_host_relabel_ink_layer", Int32](
        Int32(image), epoch, UInt64(expected), UInt64(logical)
    ) != 0


def begin_active_ink_layer(epoch: UInt64, count: Int) -> Int:
    return Int(external_call["moxi_host_begin_active_ink_layer", Int64](epoch, UInt64(count)))


def end_active_ink_layer(completed: Int) -> Bool:
    return external_call["moxi_host_end_active_ink_layer", Int32](UInt64(completed)) != 0


def begin_ink_group(percent: Int, mode: BlendMode):
    external_call["moxi_host_begin_ink_group", NoneType](Int32(percent), Int32(mode.value))


def begin_ink_opacity(percent: Int):
    external_call["moxi_host_begin_ink_opacity", NoneType](Int32(percent))


def end_ink_opacity():
    external_call["moxi_host_end_ink_opacity", NoneType]()


def end_ink_layer(completed: Int) -> Bool:
    return external_call["moxi_host_end_ink_layer", Int32](UInt64(completed)) != 0


trait HostedApp:
    """Per-window value state. The host owns storage and drives these methods."""

    def __init__(out self) raises:
        ...

    def frame(mut self, width: Float32, height: Float32, top_inset: Float32,
              bottom_inset: Float32, dt: Float32) -> Bool:
        ...

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        ...

    @staticmethod
    def import_kind(prefix: Span[UInt8, _], size: Int) -> Int:
        """Classify a bounded prefix without consuming the document stream."""
        return IMPORT_REJECT

    @staticmethod
    def import_drawing(context: DocumentTransfer) -> Int32:
        """Optional background read, with no access to window or presenter state."""
        return 0

    @staticmethod
    def import_image(context: DocumentTransfer) -> Int32:
        """Read an image into a staged drawing without touching live state."""
        return 0

    def image_budget(self) -> Int:
        """Remaining decoded bytes for image placement, zero if unavailable."""
        return 0

    @staticmethod
    def prepare_image(context: DocumentTransfer, budget: Int) raises -> PreparedImage:
        """Decode on a worker without touching window state."""
        raise Error("Image placement unavailable")

    def place_image(mut self, var image: PreparedImage) -> Int32:
        """Finish a pending image placement on the originating UI thread."""
        return 0

    @staticmethod
    def import_paths(context: DocumentTransfer) -> Int32:
        """Optional ordinary SVG import on the library worker."""
        return 0

    def drawing_copy(mut self, context: DocumentTransfer, first: Bool) -> Int32:
        """Emit one history-free record on the window thread, returning failure, more or done."""
        return 0

    def ink_input(mut self, sample: InkInput):
        """Opt-in stylus events delivered in viewport coordinates."""
        pass

    def text_input(mut self, id: Int32, value: String):
        """Receive a native editor's complete UTF-8 value for a stable field ID."""
        pass


def clamp(value: Float32, low: Float32, high: Float32) -> Float32:
    return max(low, min(high, value))


def begin(color: UInt32):
    external_call["moxi_host_begin", NoneType](color)


def end():
    external_call["moxi_host_end", NoneType]()


def set_content_extent(width: Float32, height: Float32):
    external_call["moxi_host_set_content_extent", NoneType](width, height)


def set_canvas_captures_pan(enabled: Bool):
    external_call["moxi_host_set_canvas_captures_pan", NoneType](1 if enabled else 0)


def bitmap_bytes(
    pixels: List[UInt8], pixel_width: Int, pixel_height: Int,
    x: Float32, y: Float32, width: Float32, height: Float32, opacity: Float32 = 1,
):
    """Submit a borrowed, tightly packed, straight RGBA8 bitmap."""
    if (pixel_width <= 0 or pixel_height <= 0 or len(pixels) > 64*1024*1024
            or pixel_width > len(pixels)//4//pixel_height
            or len(pixels) != pixel_width*pixel_height*4):
        return
    external_call["moxi_host_bitmap", NoneType](
        pixels.unsafe_ptr(), Int32(len(pixels)), Int32(pixel_width), Int32(pixel_height),
        x, y, width, height, opacity,
    )


def bitmap(
    pixels: Pointer[UInt8, MutUntrackedOrigin],
    byte_count: Int32,
    pixel_width: Int32,
    pixel_height: Int32,
    x: Float32,
    y: Float32,
    width: Float32,
    height: Float32,
    opacity: Float32,
):
    external_call["moxi_host_bitmap", NoneType](
        pixels, byte_count, pixel_width, pixel_height, x, y, width, height, opacity,
    )


def clip(x: Float32, y: Float32, width: Float32, height: Float32, radius: Float32):
    external_call["moxi_host_clip", NoneType](x, y, width, height, radius)


def push_transform(a: Float32, b: Float32, c: Float32, d: Float32, tx: Float32, ty: Float32):
    """Save state and map (x,y) to (a*x+c*y+tx, b*x+d*y+ty)."""
    external_call["moxi_host_push_transform", NoneType](a,b,c,d,tx,ty)


def pop_transform():
    """Clips and transforms share one graphics state stack."""
    external_call["moxi_host_pop_clip", NoneType]()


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


def stroke_rounded_rect(
    x: Float32,
    y: Float32,
    width: Float32,
    height: Float32,
    radius: Float32,
    stroke_width: Float32,
    color: UInt32,
):
    external_call["moxi_host_stroke_rounded_rect", NoneType](
        x, y, width, height, radius, stroke_width, color,
    )


def linear_gradient(
    bounds_x: Float32,
    bounds_y: Float32,
    bounds_width: Float32,
    bounds_height: Float32,
    start_x: Float32,
    start_y: Float32,
    end_x: Float32,
    end_y: Float32,
    start_color: UInt32,
    end_color: UInt32,
    opacity: Float32,
):
    external_call["moxi_host_linear_gradient", NoneType](
        bounds_x,
        bounds_y,
        bounds_width,
        bounds_height,
        start_x,
        start_y,
        end_x,
        end_y,
        start_color,
        end_color,
        opacity,
    )


def path_begin(even_odd: Bool = False):
    external_call["moxi_host_path_begin", NoneType]()
    if even_odd:
        external_call["moxi_host_path_even_odd", NoneType]()


def path_clip():
    """Intersect with the current path until the matching pop_clip."""
    external_call["moxi_host_path_clip", NoneType]()


def path_move(x: Float32, y: Float32):
    external_call["moxi_host_path_move", NoneType](x, y)


def path_line(x: Float32, y: Float32):
    external_call["moxi_host_path_line", NoneType](x, y)


def path_quad(cx: Float32, cy: Float32, x: Float32, y: Float32):
    external_call["moxi_host_path_quad", NoneType](cx, cy, x, y)


def path_cubic(
    c1x: Float32,
    c1y: Float32,
    c2x: Float32,
    c2y: Float32,
    x: Float32,
    y: Float32,
):
    external_call["moxi_host_path_cubic", NoneType](c1x, c1y, c2x, c2y, x, y)


def path_close():
    external_call["moxi_host_path_close", NoneType]()


def path_disc(x: Float32, y: Float32, radius: Float32, reverse: Bool = False):
    """Append a circular subpath with four cubic arcs, clockwise in page space."""
    var r = radius
    var v = -r if reverse else r
    var k = Float32(0.5522847498307936)
    path_move(x+r,y)
    path_cubic(x+r,y+k*v,x+k*r,y+v,x,y+v)
    path_cubic(x-k*r,y+v,x-r,y+k*v,x-r,y)
    path_cubic(x-r,y-k*v,x-k*r,y-v,x,y-v)
    path_cubic(x+k*r,y-v,x+r,y-k*v,x+r,y)
    path_close()


def path_paint(
    fill: UInt32,
    fill_opacity: Float32,
    stroke: UInt32,
    stroke_width: Float32,
    stroke_opacity: Float32,
):
    external_call["moxi_host_path_paint", NoneType](
        fill, fill_opacity, stroke, stroke_width, stroke_opacity,
    )


def path_gradient_stop(offset: Float32, color: UInt32):
    """Add up to four increasing interior colors after path_begin and before filling."""
    external_call["moxi_host_path_gradient_stop", NoneType](offset,color)


def path_gradient(x1: Float32, y1: Float32, x2: Float32, y2: Float32,
                  start: UInt32, end: UInt32):
    """Fill and retain the current path. Finish with path_paint or path_paint_rgba."""
    external_call["moxi_host_path_gradient", NoneType](x1,y1,x2,y2,start,end)


def path_radial(x: Float32, y: Float32, ux: Float32, uy: Float32, vx: Float32, vy: Float32,
                start: UInt32, end: UInt32):
    """Fill the current path with a disk mapped by two vectors. Retain the path for its border."""
    external_call["moxi_host_path_radial", NoneType](x,y,ux,uy,vx,vy,start,end)


def path_paint_rgba(fill: UInt32, stroke: UInt32 = 0, width: Float32 = 0):
    """Apply packed alpha exactly once, even on hosts with a separate opacity."""
    path_paint(fill | 255,Float32(fill & 255)/255,
               stroke | 255,width,Float32(stroke & 255)/255)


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
               radius: Float32 = 8, multiline: Bool = False):
    """Declare a retained native editor; edits call HostedApp.text_input."""
    var source = value
    var native = source.as_c_string_span()
    var placeholder_source = placeholder
    var native_placeholder = placeholder_source.as_c_string_span()
    var label_source = label
    var native_label = label_source.as_c_string_span()
    external_call["moxi_host_text_field", NoneType](
        id, x, y, width, height, native.ptr(), native_placeholder.ptr(),
        native_label.ptr(), size, fill, foreground, border, radius,
        Int32(multiline))


def publish_accessibility(snapshot: AccessibilitySnapshot) raises:
    """Publish a backend-neutral semantic tree to the portable host bridge."""
    external_call["moxi_host_begin_accessibility", NoneType]()
    for index in range(snapshot.count()):
        var node = snapshot.node(index)
        var label = node.label
        var value = node.value
        var hint = node.hint
        var c_label = label.as_c_string_span()
        var c_value = value.as_c_string_span()
        var c_hint = hint.as_c_string_span()
        var enabled = Int32(node.enabled)
        var focused = Int32(node.focused)
        var selected = Int32(node.selected)
        var checked = Int32(node.checked)
        var expanded = Int32(node.expanded)
        var has_value_range = Int32(node.has_value_range)
        external_call["moxi_host_set_accessibility_node", NoneType](
            Int32(index),
            Int32(node.id),
            Int32(node.parent_id),
            Int32(node.role),
            c_label.ptr(),
            c_value.ptr(),
            c_hint.ptr(),
            node.bounds.x,
            node.bounds.y,
            node.bounds.width,
            node.bounds.height,
            enabled,
            focused,
            selected,
            checked,
            expanded,
            has_value_range,
            node.value_min,
            node.value_max,
            node.value_now,
            Int32(node.actions),
        )
    external_call["moxi_host_end_accessibility", NoneType]()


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
