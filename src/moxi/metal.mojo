"""Metal scene renderer for the macOS GPU slice.

The native bridge owns reusable per-frame buffers and ordered render
submissions. Dense line batches use a compact endpoint upload and GPU-side
quad expansion; visible CAMetalLayer frames use a three-slot asynchronous
ring. The Mojo side owns scene-state interpretation (transforms, layers,
opacity, and fallback accounting), so the same command stream can still be
checked against the software renderer.
"""

from std.collections import List
from std.memory import Pointer
from std.ffi import external_call

from .backend import BACKEND_GPU, BackendCapabilities, backend_capabilities
from .segment_canvas import CanvasLineSegment, SegmentCanvasPainter
from .label_font import LABEL_FONT, label_glyphs
from .raster import RasterImage
from .scene import (
    SCENE_BITMAP,
    SCENE_CLIP,
    SCENE_IMAGE,
    SCENE_LINEAR_GRADIENT,
    SCENE_LINE,
    SCENE_PATH,
    SCENE_POP_CLIP,
    SCENE_POP_LAYER,
    SCENE_PUSH_LAYER,
    SCENE_RECT,
    SCENE_ROUNDED_RECT,
    SCENE_RESET_TRANSFORM,
    SCENE_TEXT,
    SCENE_TRANSFORM,
    Scene,
    SceneCommand,
    SceneRenderer,
)
from .event import Event
from .geometry import Point, Rect, Size, Transform
from .plot_render import (
    PLOT_RENDER_INSTANCES,
    PLOT_RENDER_LINES,
    PlotRenderPacket,
)
from .resources import ImageResource
from .style import Color
from .window import WindowBackend, WindowConfig


def _compose(outer: Transform, inner: Transform) -> Transform:
    """Compose two affine transforms in scene order."""
    return Transform(
        outer.m11 * inner.m11 + outer.m21 * inner.m12,
        outer.m12 * inner.m11 + outer.m22 * inner.m12,
        outer.m11 * inner.m21 + outer.m21 * inner.m22,
        outer.m12 * inner.m21 + outer.m22 * inner.m22,
        outer.m11 * inner.tx + outer.m21 * inner.ty + outer.tx,
        outer.m12 * inner.tx + outer.m22 * inner.ty + outer.ty,
    )


def _transformed_bounds(transform: Transform, bounds: Rect) -> Rect:
    """Return the axis-aligned bounds used by both portable renderers."""
    var top_left = transform.apply(Point(bounds.x, bounds.y))
    var top_right = transform.apply(Point(bounds.x + bounds.width, bounds.y))
    var bottom_left = transform.apply(Point(bounds.x, bounds.y + bounds.height))
    var bottom_right = transform.apply(
        Point(bounds.x + bounds.width, bounds.y + bounds.height)
    )
    var left = top_left.x
    var right = top_left.x
    var top = top_left.y
    var bottom = top_left.y
    if top_right.x < left:
        left = top_right.x
    if top_right.x > right:
        right = top_right.x
    if top_right.y < top:
        top = top_right.y
    if top_right.y > bottom:
        bottom = top_right.y
    if bottom_left.x < left:
        left = bottom_left.x
    if bottom_left.x > right:
        right = bottom_left.x
    if bottom_left.y < top:
        top = bottom_left.y
    if bottom_left.y > bottom:
        bottom = bottom_left.y
    if bottom_right.x < left:
        left = bottom_right.x
    if bottom_right.x > right:
        right = bottom_right.x
    if bottom_right.y < top:
        top = bottom_right.y
    if bottom_right.y > bottom:
        bottom = bottom_right.y
    return Rect(left, top, right - left, bottom - top)


def _with_opacity(color: Color, opacity: Float32) -> Color:
    var value = opacity
    if value < 0.0:
        value = 0.0
    if value > 1.0:
        value = 1.0
    return Color(color.red, color.green, color.blue, color.alpha * value)


struct MacOSMetalRenderer(SceneRenderer):
    """Batch scene geometry through an offscreen or CAMetalLayer target.

    Rectangles, rounded rectangles, lines, gradients, clipping, transforms,
    layer opacity, fast-path ASCII geometry, CoreText-rasterized Unicode text,
    registered image textures, curve/arc-flattened paths, and concave polygon
    tessellation are submitted to Metal. Unsupported image resources and
    ambiguous path commands remain explicit fallback commands and are never
    misreported as GPU-rendered pixels.
    """

    var width: Int
    var height: Int
    var initialized: Bool
    var opacity: Float32
    var transform: Transform
    var layer_stack: List[Float32]
    var frame_rect_count: Int
    var frame_line_count: Int
    var frame_plot_line_count: Int
    var frame_plot_instance_count: Int
    var frame_plot_submission_count: Int
    var frame_fallback_count: Int
    var frame_clip_count: Int
    var frame_text_count: Int
    var frame_text_glyph_count: Int
    var frame_text_texture_count: Int
    var frame_text_texture_cache_hit_count: Int
    var frame_text_texture_raster_count: Int
    var frame_image_count: Int
    var frame_path_count: Int
    var frame_gpu_time_ms: Float32
    var frame_cpu_encode_time_ms: Float32
    var frame_cpu_wait_time_ms: Float32
    var last_frame_time_ms: Float32
    var frame_gpu_timing_available: Bool

    def __init__(out self, width: Int = 640, height: Int = 480):
        self.width = width if width > 0 else 1
        self.height = height if height > 0 else 1
        self.initialized = external_call["moxi_metal_init", Int32](
            Int32(self.width), Int32(self.height)
        ) != 0
        self.opacity = 1.0
        self.transform = Transform()
        self.layer_stack = List[Float32]()
        self.frame_rect_count = 0
        self.frame_line_count = 0
        self.frame_plot_line_count = 0
        self.frame_plot_instance_count = 0
        self.frame_plot_submission_count = 0
        self.frame_fallback_count = 0
        self.frame_clip_count = 0
        self.frame_text_count = 0
        self.frame_text_glyph_count = 0
        self.frame_text_texture_count = 0
        self.frame_text_texture_cache_hit_count = 0
        self.frame_text_texture_raster_count = 0
        self.frame_image_count = 0
        self.frame_path_count = 0
        self.frame_gpu_time_ms = 0.0
        self.frame_cpu_encode_time_ms = 0.0
        self.frame_cpu_wait_time_ms = 0.0
        self.last_frame_time_ms = 0.0
        self.frame_gpu_timing_available = False

    def backend_capabilities(self) -> BackendCapabilities:
        var result = backend_capabilities(BACKEND_GPU)
        result.name = "macOS Metal"
        result.available = self.initialized
        result.gpu_acceleration = self.initialized
        result.incremental = False
        result.clipping = self.initialized
        result.note = "Batched Metal geometry with ASCII fast-path text, CoreText Unicode text textures, registered images, curve/arc paths, concave fills, clips, transforms, and explicit unsupported-resource fallback."
        return result

    def is_ready(self) -> Bool:
        return self.initialized

    def begin_scene(mut self) raises:
        if self.initialized:
            self.opacity = 1.0
            self.transform = Transform()
            self.layer_stack = List[Float32]()
            self.frame_rect_count = 0
            self.frame_line_count = 0
            self.frame_plot_line_count = 0
            self.frame_plot_instance_count = 0
            self.frame_plot_submission_count = 0
            self.frame_fallback_count = 0
            self.frame_clip_count = 0
            self.frame_text_count = 0
            self.frame_text_glyph_count = 0
            self.frame_text_texture_count = 0
            self.frame_text_texture_cache_hit_count = 0
            self.frame_text_texture_raster_count = 0
            self.frame_image_count = 0
            self.frame_path_count = 0
            self.frame_gpu_time_ms = 0.0
            self.frame_cpu_encode_time_ms = 0.0
            self.frame_cpu_wait_time_ms = 0.0
            self.last_frame_time_ms = 0.0
            self.frame_gpu_timing_available = False
            external_call["moxi_metal_begin", NoneType](
                Float32(0.05),
                Float32(0.07),
                Float32(0.12),
                Float32(1.0),
            )

    def draw_scene_command(mut self, command: SceneCommand) raises:
        if not self.initialized:
            return
        elif command.kind == SCENE_PUSH_LAYER:
            self.layer_stack.append(self.opacity)
            self.opacity *= command.opacity
        elif command.kind == SCENE_POP_LAYER:
            if len(self.layer_stack) > 0:
                self.opacity = self.layer_stack[len(self.layer_stack) - 1]
                var restored = List[Float32]()
                for index in range(len(self.layer_stack) - 1):
                    restored.append(self.layer_stack[index])
                self.layer_stack = restored^
        elif command.kind == SCENE_TRANSFORM:
            self.transform = _compose(self.transform, command.transform)
        elif command.kind == SCENE_RESET_TRANSFORM:
            self.transform = Transform()
        elif command.kind == SCENE_RECT:
            var bounds = _transformed_bounds(self.transform, command.bounds)
            var color = _with_opacity(command.fill, self.opacity * command.opacity)
            external_call["moxi_metal_draw_rect", NoneType](
                bounds.x, bounds.y, bounds.width, bounds.height,
                color.red, color.green, color.blue, color.alpha,
            )
            self.frame_rect_count += 1
        elif command.kind == SCENE_ROUNDED_RECT:
            var bounds = _transformed_bounds(self.transform, command.bounds)
            var color = _with_opacity(command.fill, self.opacity * command.opacity)
            external_call["moxi_metal_draw_rounded_rect", NoneType](
                bounds.x, bounds.y, bounds.width, bounds.height,
                command.corner_radius,
                color.red, color.green, color.blue, color.alpha,
            )
            self.frame_rect_count += 1
        elif command.kind == SCENE_LINE:
            var start = self.transform.apply(command.point_start)
            var end = self.transform.apply(command.point_end)
            var color = _with_opacity(command.stroke, self.opacity * command.opacity)
            external_call["moxi_metal_draw_line", NoneType](
                start.x, start.y, end.x, end.y,
                command.stroke_width,
                color.red, color.green, color.blue, color.alpha,
            )
            self.frame_line_count += 1
        elif command.kind == SCENE_CLIP:
            var bounds = _transformed_bounds(self.transform, command.bounds)
            external_call["moxi_metal_push_clip", NoneType](
                bounds.x, bounds.y, bounds.width, bounds.height,
            )
            self.frame_clip_count += 1
        elif command.kind == SCENE_POP_CLIP:
            external_call["moxi_metal_pop_clip", NoneType]()
        elif command.kind == SCENE_LINEAR_GRADIENT:
            var bounds = _transformed_bounds(self.transform, command.bounds)
            var start = self.transform.apply(command.gradient_start)
            var end = self.transform.apply(command.gradient_end)
            var start_color = _with_opacity(
                command.gradient_start_color, self.opacity * command.opacity
            )
            var end_color = _with_opacity(
                command.gradient_end_color, self.opacity * command.opacity
            )
            external_call["moxi_metal_draw_gradient", NoneType](
                bounds.x, bounds.y, bounds.width, bounds.height,
                start.x, start.y, end.x, end.y,
                start_color.red, start_color.green, start_color.blue, start_color.alpha,
                end_color.red, end_color.green, end_color.blue, end_color.alpha,
            )
            self.frame_rect_count += 1
        elif command.kind == SCENE_PATH:
            var color = _with_opacity(command.fill, self.opacity * command.opacity)
            var stroke = _with_opacity(command.stroke, self.opacity * command.opacity)
            var path = command.path_data
            if command.has_typed_path:
                path = command.typed_path.svg_data()
            var result = external_call["moxi_metal_draw_path", Int32](
                path.as_c_string_span().ptr(),
                color.red, color.green, color.blue, color.alpha,
                stroke.red, stroke.green, stroke.blue, stroke.alpha,
                command.stroke_width,
                self.transform.m11,
                self.transform.m12,
                self.transform.m21,
                self.transform.m22,
                self.transform.tx,
                self.transform.ty,
            )
            if result >= 0:
                self.frame_path_count += 1
            else:
                self.frame_fallback_count += 1
        elif command.kind == SCENE_TEXT:
            var color = _with_opacity(command.fill, self.opacity * command.opacity)
            var text = command.text
            if command.has_text_style and command.text_style.family == LABEL_FONT:
                var glyphs = label_glyphs(text)
                external_call["moxi_metal_draw_label_glyphs", NoneType](
                    glyphs.unsafe_ptr(), Int32(len(glyphs)), command.bounds.x, command.bounds.y,
                    color.red, color.green, color.blue, color.alpha,
                    self.transform.m11, self.transform.m12, self.transform.m21,
                    self.transform.m22, self.transform.tx, self.transform.ty,
                )
                self.frame_text_count += 1
                self.frame_text_glyph_count += len(glyphs)
                return
            var font_size = Float32(14.0)
            if command.has_text_style and command.text_style.size > 0.0:
                font_size = command.text_style.size
            var result: Int32
            if command.has_text_style and command.text_style.family == "system-ui":
                result = external_call["moxi_metal_draw_styled_text", Int32](
                    text.as_c_string_span().ptr(),
                    command.bounds.x, command.bounds.y,
                    command.bounds.width, command.bounds.height,
                    font_size,
                    Int32(command.text_style.weight),
                    Int32(command.text_style.align),
                    Int32(command.text_style.baseline),
                    color.red, color.green, color.blue, color.alpha,
                    self.transform.m11, self.transform.m12,
                    self.transform.m21, self.transform.m22,
                    self.transform.tx, self.transform.ty,
                )
            else:
                result = external_call["moxi_metal_draw_text", Int32](
                    text.as_c_string_span().ptr(),
                    command.bounds.x,
                    command.bounds.y,
                    command.bounds.width,
                    command.bounds.height,
                    font_size,
                    color.red,
                    color.green,
                    color.blue,
                    color.alpha,
                    self.transform.m11,
                    self.transform.m12,
                    self.transform.m21,
                    self.transform.m22,
                    self.transform.tx,
                    self.transform.ty,
                )
            if result >= 0:
                self.frame_text_count += 1
                self.frame_text_glyph_count += Int(result)
            else:
                self.frame_fallback_count += 1
        elif command.kind == SCENE_BITMAP:
            if command.raster.is_empty():
                return
            var result = external_call["moxi_metal_draw_bitmap", Int32](
                command.raster.pixels.unsafe_ptr(),
                UInt(len(command.raster.pixels)),
                Int32(command.raster.width),
                Int32(command.raster.height),
                command.bounds.x,
                command.bounds.y,
                command.bounds.width,
                command.bounds.height,
                self.opacity * command.opacity,
                self.transform.m11,
                self.transform.m12,
                self.transform.m21,
                self.transform.m22,
                self.transform.tx,
                self.transform.ty,
            )
            if result != 0:
                self.frame_image_count += 1
            else:
                self.frame_fallback_count += 1
        elif command.kind == SCENE_IMAGE:
            var bounds = command.bounds
            var result = external_call["moxi_metal_draw_image", Int32](
                Int32(command.resource_id),
                bounds.x,
                bounds.y,
                bounds.width,
                bounds.height,
                self.opacity * command.opacity,
                self.transform.m11,
                self.transform.m12,
                self.transform.m21,
                self.transform.m22,
                self.transform.tx,
                self.transform.ty,
            )
            if result != 0:
                self.frame_image_count += 1
            else:
                self.frame_fallback_count += 1

    def end_scene(mut self) raises:
        if self.initialized:
            external_call["moxi_metal_end", NoneType]()
            self.frame_text_texture_count = Int(
                external_call["moxi_metal_text_texture_count_value", Int32]()
            )
            self.frame_text_texture_cache_hit_count = Int(
                external_call["moxi_metal_text_texture_cache_hit_count_value", Int32]()
            )
            self.frame_text_texture_raster_count = Int(
                external_call["moxi_metal_text_texture_raster_count_value", Int32]()
            )
            self.frame_gpu_time_ms = external_call["moxi_metal_gpu_time_ms_value", Float32]()
            self.frame_cpu_encode_time_ms = external_call[
                "moxi_metal_cpu_encode_time_ms_value", Float32
            ]()
            self.frame_cpu_wait_time_ms = external_call[
                "moxi_metal_cpu_wait_time_ms_value", Float32
            ]()
            self.last_frame_time_ms = external_call["moxi_metal_frame_time_ms_value", Float32]()
            self.frame_gpu_timing_available = external_call[
                "moxi_metal_gpu_timing_available_value", Int32
            ]() != 0

    def resize(mut self, width: Int, height: Int) -> Bool:
        """Resize the logical offscreen target and preserve the scene contract."""
        if not self.initialized:
            return False
        var next_width = width if width > 0 else 1
        var next_height = height if height > 0 else 1
        var resized = external_call["moxi_metal_resize", Int32](
            Int32(next_width), Int32(next_height)
        ) != 0
        if resized:
            self.width = next_width
            self.height = next_height
        return resized

    def render_scene(mut self, scene: Scene) raises:
        self.begin_scene()
        for index in range(scene.count()):
            self.draw_scene_command(scene.command(index))
        self.end_scene()

    def draw_plot_packet(mut self, packet: PlotRenderPacket) raises -> Bool:
        """Draw ordered dense plot batches with one native call per batch.

        Packet coordinates are surface-space values.  The packet is rejected
        when it contains marks that still require the generic Scene fallback,
        preventing a partial fast path from silently changing the plot.
        """
        if not self.initialized or packet.fallback_required:
            return False
        if packet.batch_count() == 0:
            return True
        external_call["moxi_metal_push_clip", NoneType](
            packet.clip.x,
            packet.clip.y,
            packet.clip.width,
            packet.clip.height,
        )
        self.frame_clip_count += 1
        for batch_index in range(packet.batch_count()):
            var batch = packet.batch(batch_index)
            if batch.kind == PLOT_RENDER_LINES:
                external_call["moxi_metal_draw_plot_line_batch", NoneType](
                    packet.line_values.unsafe_ptr(),
                    Int32(batch.offset),
                    Int32(batch.count),
                )
                self.frame_plot_line_count += batch.count
            elif batch.kind == PLOT_RENDER_INSTANCES:
                external_call["moxi_metal_draw_plot_instance_batch", NoneType](
                    packet.instance_values.unsafe_ptr(),
                    Int32(batch.offset),
                    Int32(batch.count),
                )
                self.frame_plot_instance_count += batch.count
            self.frame_plot_submission_count += 1
        external_call["moxi_metal_pop_clip", NoneType]()
        return True

    def render_plot_packet(mut self, packet: PlotRenderPacket) raises -> Bool:
        """Render a dense plot packet as a complete synchronized frame."""
        self.begin_scene()
        var rendered = self.draw_plot_packet(packet)
        self.end_scene()
        return rendered

    def frame_count(self) -> Int:
        return Int(external_call["moxi_metal_frame_count_value", Int32]())

    def vertex_count(self) -> Int:
        return Int(external_call["moxi_metal_vertex_count_value", Int32]())

    def overflow_count(self) -> Int:
        return Int(external_call["moxi_metal_overflow_count_value", Int32]())

    def buffer_capacity(self) -> Int:
        return Int(external_call["moxi_metal_buffer_capacity_value", Int32]())

    def buffer_reallocation_count(self) -> Int:
        return Int(
            external_call["moxi_metal_buffer_reallocation_count_value", Int32]()
        )

    def draw_submission_count(self) -> Int:
        return Int(
            external_call["moxi_metal_draw_submission_count_value", Int32]()
        )

    def resize_count(self) -> Int:
        return Int(external_call["moxi_metal_resize_count_value", Int32]())

    def rendered_rect_count(self) -> Int:
        return self.frame_rect_count

    def rendered_line_count(self) -> Int:
        return self.frame_line_count

    def rendered_plot_line_count(self) -> Int:
        return self.frame_plot_line_count

    def rendered_plot_instance_count(self) -> Int:
        return self.frame_plot_instance_count

    def plot_submission_count(self) -> Int:
        return self.frame_plot_submission_count

    def rendered_text_count(self) -> Int:
        return self.frame_text_count

    def rendered_text_glyph_count(self) -> Int:
        return self.frame_text_glyph_count

    def rendered_text_texture_count(self) -> Int:
        """Return Unicode/CoreText text textures submitted in the last frame."""
        return self.frame_text_texture_count

    def rendered_text_texture_cache_hit_count(self) -> Int:
        """Return persistent text-cache hits recorded in the last frame."""
        return self.frame_text_texture_cache_hit_count

    def rendered_text_texture_raster_count(self) -> Int:
        """Return CoreText texture rasterizations recorded in the last frame."""
        return self.frame_text_texture_raster_count

    def rendered_text_ink_width_min(self) -> Int:
        """Return the smallest CoreText ink width in the last frame."""
        return Int(external_call["moxi_metal_text_ink_width_min_value", Int32]())

    def rendered_text_ink_width_max(self) -> Int:
        """Return the largest CoreText ink width in the last frame."""
        return Int(external_call["moxi_metal_text_ink_width_max_value", Int32]())

    def rendered_text_ink_height_min(self) -> Int:
        """Return the smallest CoreText ink height in the last frame."""
        return Int(external_call["moxi_metal_text_ink_height_min_value", Int32]())

    def rendered_text_ink_height_max(self) -> Int:
        """Return the largest CoreText ink height in the last frame."""
        return Int(external_call["moxi_metal_text_ink_height_max_value", Int32]())

    def enable_text_ink_metrics(mut self, enabled: Bool):
        """Enable optional native text ink diagnostics for a test frame."""
        external_call["moxi_metal_enable_text_ink_metrics", NoneType](
            Int32(1 if enabled else 0)
        )

    def rendered_image_count(self) -> Int:
        return self.frame_image_count

    def rendered_path_count(self) -> Int:
        return self.frame_path_count

    def gpu_time_ms(self) -> Float32:
        """Return GPU execution time for the last synchronized frame, when available."""
        return self.frame_gpu_time_ms

    def cpu_encode_time_ms(self) -> Float32:
        """Return CPU command encoding time for the last frame."""
        return self.frame_cpu_encode_time_ms

    def cpu_wait_time_ms(self) -> Float32:
        """Return CPU time spent waiting for completion in the last frame."""
        return self.frame_cpu_wait_time_ms

    def frame_time_ms(self) -> Float32:
        """Return synchronized begin-to-completion time for the last frame."""
        return self.last_frame_time_ms

    def gpu_timing_available(self) -> Bool:
        """Return whether the driver exposed valid GPU start/end timestamps."""
        return self.frame_gpu_timing_available

    def fallback_command_count(self) -> Int:
        return self.frame_fallback_count

    def clip_count(self) -> Int:
        return self.frame_clip_count

    def checksum(self) -> Int:
        return Int(external_call["moxi_metal_checksum", Int64]())

    def write_ppm(mut self, path: String) -> Bool:
        """Write the synchronized offscreen target as a binary RGB PPM."""
        if not self.initialized:
            return False
        var path_copy = path
        var c_path = path_copy.as_c_string_span()
        return external_call["moxi_metal_write_ppm", Int32](c_path.ptr()) != 0

    def register_image(self, resource: ImageResource) raises -> Bool:
        """Upload a file-backed image to the Metal resource cache."""
        var source = resource.source
        return external_call["moxi_metal_register_image_file", Int32](
            Int32(resource.id), source.as_c_string_span().ptr()
        ) != 0

    def release_image(self, resource_id: Int):
        """Release one cached Metal image texture."""
        external_call["moxi_metal_release_image", NoneType](Int32(resource_id))

    def shutdown(mut self):
        if self.initialized:
            external_call["moxi_metal_shutdown", NoneType]()
            self.initialized = False


struct MacOSMetalCanvasPainter(SegmentCanvasPainter):
    """GPU painter for dense component-owned canvases.

    The parent AppKit view still owns input, accessibility, and native
    controls. A CAMetalLayer is positioned over the canvas and receives only
    the canvas drawing commands, keeping the dense path out of AppKit's
    immediate-mode stroke API. Visible frames are submitted asynchronously;
    offscreen benchmark targets retain a synchronized completion contract.
    """

    var width: Int
    var height: Int
    var initialized: Bool
    var attached: Bool
    var origin: Point
    var clip_pushed: Bool
    var frame_count_value: Int
    var last_line_geometry_ms: Float32
    var last_cpu_encode_ms: Float32
    var last_cpu_wait_ms: Float32
    var last_gpu_ms: Float32
    var last_frame_ms: Float32
    var gpu_timing_available_value: Bool
    var total_line_geometry_ms: Float32
    var total_cpu_encode_ms: Float32
    var total_cpu_wait_ms: Float32
    var total_gpu_ms: Float32
    var total_frame_ms: Float32

    def __init__(out self, width: Int = 920, height: Int = 620):
        self.width = width if width > 0 else 1
        self.height = height if height > 0 else 1
        self.initialized = external_call["moxi_metal_init", Int32](
            Int32(self.width), Int32(self.height)
        ) != 0
        self.attached = False
        self.origin = Point(0.0, 0.0)
        self.clip_pushed = False
        self.frame_count_value = 0
        self.last_line_geometry_ms = 0.0
        self.last_cpu_encode_ms = 0.0
        self.last_cpu_wait_ms = 0.0
        self.last_gpu_ms = 0.0
        self.last_frame_ms = 0.0
        self.gpu_timing_available_value = False
        self.total_line_geometry_ms = 0.0
        self.total_cpu_encode_ms = 0.0
        self.total_cpu_wait_ms = 0.0
        self.total_gpu_ms = 0.0
        self.total_frame_ms = 0.0

    def is_ready(self) -> Bool:
        """Return whether a Metal device and renderer are available."""
        return self.initialized

    def attach_to_window(mut self, bounds: Rect) raises -> Bool:
        """Position the transparent GPU canvas in the regular AppKit host."""
        self.origin = Point(bounds.x, bounds.y)
        var next_width = Int(bounds.width) if bounds.width > 0.0 else 1
        var next_height = Int(bounds.height) if bounds.height > 0.0 else 1
        if not self.initialized:
            self.initialized = external_call["moxi_metal_init", Int32](
                Int32(next_width), Int32(next_height)
            ) != 0
        if not self.initialized:
            self.attached = False
            return False
        _ = external_call["moxi_metal_resize", Int32](
            Int32(next_width), Int32(next_height)
        )
        self.width = next_width
        self.height = next_height
        self.attached = external_call["moxi_metal_attach_canvas", Int32](
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
        ) != 0
        return self.attached

    def set_canvas_bounds(mut self, bounds: Rect) raises:
        if (
            self.attached and
            self.origin.x == bounds.x and
            self.origin.y == bounds.y and
            self.width == Int(bounds.width) and
            self.height == Int(bounds.height)
        ):
            return
        _ = self.attach_to_window(bounds)

    def begin(mut self, clip: Rect) raises:
        self.clip_pushed = False
        if not self.initialized:
            return
        external_call["moxi_metal_begin", NoneType](
            Float32(0.0),
            Float32(0.0),
            Float32(0.0),
            Float32(0.0),
        )
        var local_clip = Rect(
            clip.x - self.origin.x,
            clip.y - self.origin.y,
            clip.width,
            clip.height,
        )
        if local_clip.width > 0.0 and local_clip.height > 0.0:
            external_call["moxi_metal_push_clip", NoneType](
                local_clip.x,
                local_clip.y,
                local_clip.width,
                local_clip.height,
            )
            self.clip_pushed = True

    def end(mut self) raises:
        if not self.initialized:
            return
        if self.clip_pushed:
            external_call["moxi_metal_pop_clip", NoneType]()
            self.clip_pushed = False
        external_call["moxi_metal_end_async", NoneType]()
        self.last_line_geometry_ms = external_call[
            "moxi_metal_line_geometry_time_ms_value", Float32
        ]()
        self.last_cpu_encode_ms = external_call[
            "moxi_metal_cpu_encode_time_ms_value", Float32
        ]()
        self.last_cpu_wait_ms = external_call[
            "moxi_metal_cpu_wait_time_ms_value", Float32
        ]()
        self.last_gpu_ms = external_call["moxi_metal_gpu_time_ms_value", Float32]()
        self.last_frame_ms = external_call["moxi_metal_frame_time_ms_value", Float32]()
        self.gpu_timing_available_value = external_call[
            "moxi_metal_gpu_timing_available_value", Int32
        ]() != 0
        self.frame_count_value += 1
        self.total_line_geometry_ms += self.last_line_geometry_ms
        self.total_cpu_encode_ms += self.last_cpu_encode_ms
        self.total_cpu_wait_ms += self.last_cpu_wait_ms
        self.total_gpu_ms += self.last_gpu_ms
        self.total_frame_ms += self.last_frame_ms

    def begin_line_geometry(mut self) raises:
        if self.initialized:
            external_call["moxi_metal_begin_line_geometry", NoneType]()

    def end_line_geometry(mut self) raises:
        if self.initialized:
            external_call["moxi_metal_end_line_geometry", NoneType]()

    def synchronize(mut self):
        """Wait for submitted canvas frames; intended for benchmarks and snapshots."""
        if not self.initialized:
            return
        external_call["moxi_metal_synchronize", NoneType]()
        self.last_cpu_encode_ms = external_call[
            "moxi_metal_cpu_encode_time_ms_value", Float32
        ]()
        self.last_cpu_wait_ms = external_call[
            "moxi_metal_cpu_wait_time_ms_value", Float32
        ]()
        self.last_gpu_ms = external_call["moxi_metal_gpu_time_ms_value", Float32]()
        self.last_frame_ms = external_call["moxi_metal_frame_time_ms_value", Float32]()
        self.gpu_timing_available_value = external_call[
            "moxi_metal_gpu_timing_available_value", Int32
        ]() != 0

    def bitmap(mut self, raster: RasterImage, bounds: Rect) raises:
        """Upload a bounded RGBA surface using the active canvas clip."""
        if not self.initialized or raster.is_empty():
            return
        _ = external_call["moxi_metal_draw_bitmap", Int32](
            raster.pixels.unsafe_ptr(),
            UInt(len(raster.pixels)),
            Int32(raster.width),
            Int32(raster.height),
            bounds.x - self.origin.x,
            bounds.y - self.origin.y,
            bounds.width,
            bounds.height,
            Float32(1.0),
            Float32(1.0),
            Float32(0.0),
            Float32(0.0),
            Float32(1.0),
            Float32(0.0),
            Float32(0.0),
        )

    def fill_rect(
        mut self,
        bounds: Rect,
        fill: Color,
        border: Color,
        border_width: Float32,
    ) raises:
        if not self.initialized:
            return
        var local = Rect(
            bounds.x - self.origin.x,
            bounds.y - self.origin.y,
            bounds.width,
            bounds.height,
        )
        external_call["moxi_metal_draw_rect", NoneType](
            local.x,
            local.y,
            local.width,
            local.height,
            fill.red,
            fill.green,
            fill.blue,
            fill.alpha,
        )
        if border_width > 0.0 and border.alpha > 0.0:
            self.line(
                Point(bounds.x, bounds.y),
                Point(bounds.x + bounds.width, bounds.y),
                border,
                border_width,
            )
            self.line(
                Point(bounds.x + bounds.width, bounds.y),
                Point(bounds.x + bounds.width, bounds.y + bounds.height),
                border,
                border_width,
            )
            self.line(
                Point(bounds.x + bounds.width, bounds.y + bounds.height),
                Point(bounds.x, bounds.y + bounds.height),
                border,
                border_width,
            )
            self.line(
                Point(bounds.x, bounds.y + bounds.height),
                Point(bounds.x, bounds.y),
                border,
                border_width,
            )

    def line(
        mut self,
        start: Point,
        end: Point,
        color: Color,
        width: Float32,
    ) raises:
        if not self.initialized:
            return
        external_call["moxi_metal_draw_line", NoneType](
            start.x - self.origin.x,
            start.y - self.origin.y,
            end.x - self.origin.x,
            end.y - self.origin.y,
            width,
            color.red,
            color.green,
            color.blue,
            color.alpha,
        )

    def line_batch(
        mut self,
        ref segments: List[CanvasLineSegment],
        offset: Point,
        color: Color,
        width: Float32,
    ) raises:
        """Submit dense line endpoints through one borrowed-buffer FFI call."""
        if not self.initialized or len(segments) == 0:
            return
        var segment_pointer = segments.unsafe_ptr()
        external_call["moxi_metal_draw_line_batch", NoneType](
            segment_pointer,
            Int32(len(segments)),
            width,
            color.red,
            color.green,
            color.blue,
            color.alpha,
            offset.x - self.origin.x,
            offset.y - self.origin.y,
        )

    def circle(
        mut self,
        center: Point,
        radius: Float32,
        fill: Color,
        stroke: Color,
        stroke_width: Float32,
    ) raises:
        if not self.initialized:
            return
        var x = center.x - self.origin.x
        var y = center.y - self.origin.y
        if radius > 0.0 and fill.alpha > 0.0:
            external_call["moxi_metal_draw_circle", NoneType](
                x,
                y,
                radius,
                fill.red,
                fill.green,
                fill.blue,
                fill.alpha,
            )
        if radius > 0.0 and stroke_width > 0.0 and stroke.alpha > 0.0:
            var inner_radius = radius - stroke_width * 0.5
            var outer_radius = radius + stroke_width * 0.5
            external_call["moxi_metal_draw_circle_ring", NoneType](
                x,
                y,
                inner_radius,
                outer_radius,
                stroke.red,
                stroke.green,
                stroke.blue,
                stroke.alpha,
            )

    def line_geometry_ms(self) -> Float32:
        return self.last_line_geometry_ms

    def cpu_encode_ms(self) -> Float32:
        return self.last_cpu_encode_ms

    def cpu_wait_ms(self) -> Float32:
        return self.last_cpu_wait_ms

    def gpu_ms(self) -> Float32:
        return self.last_gpu_ms

    def frame_ms(self) -> Float32:
        return self.last_frame_ms

    def gpu_timing_available(self) -> Bool:
        return self.gpu_timing_available_value

    def reset_metrics(mut self):
        """Reset painter-side aggregates before measuring a new workload."""
        if self.initialized:
            external_call["moxi_metal_reset_timing_metrics", NoneType]()
        self.frame_count_value = 0
        self.last_line_geometry_ms = 0.0
        self.last_cpu_encode_ms = 0.0
        self.last_cpu_wait_ms = 0.0
        self.last_gpu_ms = 0.0
        self.last_frame_ms = 0.0
        self.gpu_timing_available_value = False
        self.total_line_geometry_ms = 0.0
        self.total_cpu_encode_ms = 0.0
        self.total_cpu_wait_ms = 0.0
        self.total_gpu_ms = 0.0
        self.total_frame_ms = 0.0

    def average_line_geometry_ms(self) -> Float32:
        if self.frame_count_value <= 0:
            return 0.0
        return self.total_line_geometry_ms / Float32(self.frame_count_value)

    def average_cpu_encode_ms(self) -> Float32:
        if self.frame_count_value <= 0:
            return 0.0
        return self.total_cpu_encode_ms / Float32(self.frame_count_value)

    def average_cpu_wait_ms(self) -> Float32:
        var completed = Int(
            external_call["moxi_metal_completed_frame_count_value", Int32]()
        ) if self.initialized else 0
        if completed <= 0:
            return 0.0
        return external_call["moxi_metal_total_cpu_wait_time_ms_value", Float32]() / Float32(completed)

    def average_gpu_ms(self) -> Float32:
        var completed = Int(
            external_call["moxi_metal_completed_frame_count_value", Int32]()
        ) if self.initialized else 0
        if completed <= 0:
            return 0.0
        return external_call["moxi_metal_total_gpu_time_ms_value", Float32]() / Float32(completed)

    def average_frame_ms(self) -> Float32:
        var completed = Int(
            external_call["moxi_metal_completed_frame_count_value", Int32]()
        ) if self.initialized else 0
        if completed <= 0:
            return 0.0
        return external_call["moxi_metal_total_frame_time_ms_value", Float32]() / Float32(completed)

    def vertex_count(self) -> Int:
        return Int(external_call["moxi_metal_vertex_count_value", Int32]())

    def line_count(self) -> Int:
        """Return the number of dense line segments submitted this frame."""
        return Int(external_call["moxi_metal_line_count_value", Int32]())

    def draw_submission_count(self) -> Int:
        return Int(
            external_call["moxi_metal_draw_submission_count_value", Int32]()
        )

    def overflow_count(self) -> Int:
        return Int(external_call["moxi_metal_overflow_count_value", Int32]())

    def in_flight_count(self) -> Int:
        return Int(external_call["moxi_metal_in_flight_count_value", Int32]())

    def completed_frame_count(self) -> Int:
        """Return the number of submitted frames whose completion was observed."""
        return Int(
            external_call["moxi_metal_completed_frame_count_value", Int32]()
        )

    def shutdown(mut self):
        if self.initialized:
            external_call["moxi_metal_detach_canvas", NoneType]()
            external_call["moxi_metal_shutdown", NoneType]()
            self.initialized = False
            self.attached = False


struct MacOSMetalWindow(WindowBackend):
    """AppKit window backed by a CAMetalLayer for scene demos."""

    var config: WindowConfig
    var opened: Bool

    def __init__(out self):
        self.config = WindowConfig("Moxi Metal", 640.0, 480.0)
        self.opened = False

    def open(mut self, config: WindowConfig) raises:
        self.config = config
        var title = config.title
        self.opened = external_call["moxi_metal_open_window", Int32](
            title.as_c_string_span().ptr(),
            config.width,
            config.height,
        ) != 0

    def pump(mut self) raises:
        external_call["moxi_metal_pump_window", NoneType]()
        self.opened = external_call["moxi_metal_window_is_open", Int32]() != 0
        if self.opened:
            self.config.width = external_call["moxi_metal_window_width", Float32]()
            self.config.height = external_call["moxi_metal_window_height", Float32]()

    def is_open(self) raises -> Bool:
        return self.opened and external_call["moxi_metal_window_is_open", Int32]() != 0

    def pointer_position(self) raises -> Point:
        """Return the current pointer in flipped window content coordinates."""
        return Point(
            external_call["moxi_metal_window_mouse_x", Float32](),
            external_call["moxi_metal_window_mouse_y", Float32](),
        )

    def left_mouse_down(self) raises -> Bool:
        """Return whether the left mouse button is currently held."""
        return external_call["moxi_metal_window_left_mouse_down", Int32]() != 0

    def poll_event(mut self) raises -> Event:
        return Event()

    def click_position(self) raises -> Point:
        return Point(0.0, 0.0)

    def size(self) raises -> Size:
        return Size(self.config.width, self.config.height)

    def close(mut self):
        external_call["moxi_metal_close_window", NoneType]()
        self.opened = False


trait MetalSceneApp:
    def pointer_event(mut self, kind: Int32, point: Point):
        pass

    def frame(mut self, bounds: Rect, pointer: Point, down: Bool, dt: Float32) -> Scene:
        ...


def run_metal_window[App: MetalSceneApp](mut component: App, config: WindowConfig) raises:
    """Drive a scene-producing app with the Metal window's pointer and clock."""
    var renderer = MacOSMetalRenderer(Int(config.width), Int(config.height))
    var window = MacOSMetalWindow()
    window.open(config)
    if not renderer.is_ready() or not window.is_open():
        print("Moxi Metal window unavailable")
        renderer.shutdown()
        return
    external_call["moxi_metal_enable_pointer_events", NoneType]()
    var previous_time = external_call["moxi_metal_time_seconds", Float64]()
    while window.is_open():
        window.pump()
        var x = Float32(0)
        var y = Float32(0)
        while True:
            var kind = external_call["moxi_metal_next_pointer_event", Int32](Pointer(to=x), Pointer(to=y))
            if kind == 0:
                break
            component.pointer_event(kind, Point(x, y))
        var current_time = external_call["moxi_metal_time_seconds", Float64]()
        var delta_seconds = Float32(current_time - previous_time)
        previous_time = current_time
        var bounds = Rect(0.0, 0.0, window.config.width, window.config.height)
        var scene = component.frame(
            bounds,
            window.pointer_position(),
            window.left_mouse_down(),
            delta_seconds,
        )
        renderer.render_scene(scene)
    renderer.shutdown()
