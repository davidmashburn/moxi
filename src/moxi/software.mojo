"""Small deterministic software scene renderer for headless validation."""

from std.collections import List
from std.math import ceil, isfinite

from .geometry import Point, Rect, Transform
from .label_font import uses_label_ink, raster_label_ink
from .scene import (
    SCENE_CLIP,
    SCENE_IMAGE,
    SCENE_LINEAR_GRADIENT,
    SCENE_LINE,
    SCENE_POP_CLIP,
    SCENE_POP_LAYER,
    SCENE_PATH,
    SCENE_PUSH_LAYER,
    SCENE_RESET_TRANSFORM,
    SCENE_RECT,
    SCENE_ROUNDED_RECT,
    SCENE_TEXT,
    SCENE_TRANSFORM,
    SceneCommand,
    SceneRenderer,
)
from .scene_path import (
    SCENE_PATH_CLOSE,
    SCENE_PATH_CUBIC_TO,
    SCENE_PATH_LINE_TO,
    SCENE_PATH_MOVE_TO,
    SCENE_PATH_QUAD_TO,
    ScenePath,
)
from .style import Color
from .plot_render import (
    PLOT_RENDER_INSTANCES,
    PLOT_RENDER_LINES,
    PlotRenderPacket,
)


def _pixel_boundary(edge: Float64, limit: Int) -> Int:
    """First pixel whose center is at or beyond edge, clipped to the surface."""
    return Int(ceil(max(Float64(0), min(Float64(limit), edge - 0.5))))


def _clamp_unit(value: Float32) -> Float32:
    if value < 0.0:
        return 0.0
    if value > 1.0:
        return 1.0
    return value


def _lerp(left: Float32, right: Float32, amount: Float32) -> Float32:
    return left + (right - left) * amount


def _over(background: Color, foreground: Color) -> Color:
    """Composite one source color over a destination color."""
    var alpha = _clamp_unit(foreground.alpha)
    var inverse = 1.0 - alpha
    return Color(
        foreground.red * alpha + background.red * inverse,
        foreground.green * alpha + background.green * inverse,
        foreground.blue * alpha + background.blue * inverse,
        alpha + background.alpha * inverse,
    )


def _with_opacity(color: Color, opacity: Float32) -> Color:
    var value = _clamp_unit(opacity)
    return Color(color.red, color.green, color.blue, color.alpha * value)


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


def _line_distance_squared(
    px: Float32,
    py: Float32,
    start: Point,
    end: Point,
) -> Float32:
    """Return the squared distance from a point to a line segment."""
    var dx = end.x - start.x
    var dy = end.y - start.y
    var length_squared = dx * dx + dy * dy
    if length_squared <= 0.0:
        var point_dx = px - start.x
        var point_dy = py - start.y
        return point_dx * point_dx + point_dy * point_dy
    var amount = ((px - start.x) * dx + (py - start.y) * dy) / length_squared
    if amount < 0.0:
        amount = 0.0
    if amount > 1.0:
        amount = 1.0
    var closest_x = start.x + amount * dx
    var closest_y = start.y + amount * dy
    var point_dx = px - closest_x
    var point_dy = py - closest_y
    return point_dx * point_dx + point_dy * point_dy


struct SoftwareSceneRenderer(SceneRenderer):
    """Rasterize basic scene primitives into a deterministic RGBA buffer.

    This is intentionally a compact verification backend, not a replacement
    for a GPU compositor. Rectangles, rounded rectangles, gradients, line
    segments, paths and built-in bitmap labels are rasterized. Other text
    and images are counted without inventing resource-dependent pixels.
    """

    var width: Int
    var height: Int
    var background: Color
    var pixels: List[Color]
    var command_count: Int
    var frame_count: Int
    var rasterized_pixels: Int
    var clip_stack: List[Rect]
    var layer_stack: List[Float32]
    var has_clip: Bool
    var clip: Rect
    var opacity: Float32
    var transform: Transform
    var layer_mode_stack: List[Int]
    var layer_pixels: List[Color]
    var layer_pixel_offsets: List[Int]
    var layer_opacity_stack: List[Float32]

    def __init__(
        out self,
        width: Int,
        height: Int,
        background: Color = Color(0.0, 0.0, 0.0, 0.0),
    ):
        self.width = width if width > 0 else 1
        self.height = height if height > 0 else 1
        self.background = background
        self.pixels = List[Color]()
        self.command_count = 0
        self.frame_count = 0
        self.rasterized_pixels = 0
        self.clip_stack = List[Rect]()
        self.layer_stack = List[Float32]()
        self.has_clip = False
        self.clip = Rect(0.0, 0.0, 0.0, 0.0)
        self.opacity = 1.0
        self.transform = Transform()
        self.layer_mode_stack = List[Int]()
        self.layer_pixels = List[Color]()
        self.layer_pixel_offsets = List[Int]()
        self.layer_opacity_stack = List[Float32]()
        self.clear()

    def clear(mut self):
        """Clear the complete software surface to its background color."""
        var pixel_count = self.width * self.height
        if len(self.pixels) != pixel_count:
            self.pixels = List[Color](capacity=pixel_count)
            for _ in range(pixel_count):
                self.pixels.append(self.background)
        else:
            # Reuse the pixel allocation across frames. This is the hot path
            # for the deterministic renderer and avoids a per-frame buffer
            # allocation when the surface size is stable.
            for index in range(pixel_count):
                self.pixels[index] = self.background

    def begin_scene(mut self) raises:
        self.clear()
        self.command_count = 0
        self.rasterized_pixels = 0
        self.clip_stack = List[Rect]()
        self.layer_stack = List[Float32]()
        self.has_clip = False
        self.clip = Rect(0.0, 0.0, 0.0, 0.0)
        self.opacity = 1.0
        self.transform = Transform()
        self.layer_mode_stack = List[Int]()
        self.layer_pixels = List[Color]()
        self.layer_pixel_offsets = List[Int]()
        self.layer_opacity_stack = List[Float32]()

    def _begin_offscreen_layer(mut self, opacity: Float32):
        self.layer_mode_stack.append(2)
        self.layer_pixel_offsets.append(len(self.layer_pixels))
        for pixel in self.pixels:
            self.layer_pixels.append(pixel)
        self.layer_opacity_stack.append(opacity)
        for index in range(len(self.pixels)):
            self.pixels[index] = Color(0.0, 0.0, 0.0, 0.0)
        self.opacity = 1.0

    def _remove_layer_pixels(mut self, start: Int):
        var remaining = List[Color](capacity=start)
        for index in range(start):
            remaining.append(self.layer_pixels[index])
        self.layer_pixels = remaining^

    def _composite_offscreen(mut self):
        var start = self.layer_pixel_offsets[len(self.layer_pixel_offsets) - 1]
        var opacity = _clamp_unit(self.layer_opacity_stack[len(self.layer_opacity_stack) - 1])
        for index in range(len(self.pixels)):
            var source = self.pixels[index]
            var destination = self.layer_pixels[start + index]
            var source_alpha = _clamp_unit(source.alpha * opacity)
            var destination_alpha = _clamp_unit(destination.alpha)
            var output_alpha = source_alpha + destination_alpha * (1.0 - source_alpha)
            if output_alpha <= 0.0:
                self.pixels[index] = Color(0.0, 0.0, 0.0, 0.0)
            else:
                var source_factor = source_alpha / output_alpha
                var destination_factor = destination_alpha * (1.0 - source_alpha) / output_alpha
                self.pixels[index] = Color(
                    source.red * source_factor + destination.red * destination_factor,
                    source.green * source_factor + destination.green * destination_factor,
                    source.blue * source_factor + destination.blue * destination_factor,
                    output_alpha,
                )
        _ = self.layer_pixel_offsets.pop()
        _ = self.layer_opacity_stack.pop()
        self._remove_layer_pixels(start)
        self.opacity = self.layer_stack.pop() if len(self.layer_stack) > 0 else 1.0

    def draw_scene_command(mut self, command: SceneCommand) raises:
        self.command_count += 1
        if command.kind == SCENE_CLIP:
            if self.has_clip:
                self.clip = self.clip.intersection(command.bounds)
            else:
                self.clip = command.bounds
                self.has_clip = True
            self.clip_stack.append(self.clip)
        elif command.kind == SCENE_POP_CLIP:
            if len(self.clip_stack) > 1:
                var restored = List[Rect]()
                for index in range(len(self.clip_stack) - 1):
                    restored.append(self.clip_stack[index])
                self.clip_stack = restored^
                self.clip = self.clip_stack[len(self.clip_stack) - 1]
            elif len(self.clip_stack) == 1:
                self.clip_stack = List[Rect]()
                self.has_clip = False
        elif command.kind == SCENE_PUSH_LAYER:
            if command.offscreen:
                self.layer_stack.append(self.opacity)
                self._begin_offscreen_layer(command.opacity)
            else:
                self.layer_mode_stack.append(1)
                self.layer_stack.append(self.opacity)
                self.opacity *= _clamp_unit(command.opacity)
        elif command.kind == SCENE_POP_LAYER:
            if len(self.layer_mode_stack) > 0:
                var mode = self.layer_mode_stack.pop()
                if mode == 2:
                    self._composite_offscreen()
                elif len(self.layer_stack) > 0:
                    var restored = List[Float32]()
                    for index in range(len(self.layer_stack) - 1):
                        restored.append(self.layer_stack[index])
                    self.opacity = self.layer_stack[len(self.layer_stack) - 1]
                    self.layer_stack = restored^
            elif len(self.layer_stack) > 0:
                var restored = List[Float32]()
                for index in range(len(self.layer_stack) - 1):
                    restored.append(self.layer_stack[index])
                self.opacity = self.layer_stack[len(self.layer_stack) - 1]
                self.layer_stack = restored^
        elif command.kind == SCENE_TRANSFORM:
            self.transform = _compose(self.transform, command.transform)
        elif command.kind == SCENE_RESET_TRANSFORM:
            self.transform = Transform()
        elif command.kind == SCENE_RECT:
            self.fill_rect(
                _transformed_bounds(self.transform, command.bounds),
                _with_opacity(command.fill, self.opacity * command.opacity),
            )
        elif command.kind == SCENE_ROUNDED_RECT:
            self.fill_rounded_rect(
                _transformed_bounds(self.transform, command.bounds),
                _with_opacity(command.fill, self.opacity * command.opacity),
                command.corner_radius,
            )
        elif command.kind == SCENE_LINEAR_GRADIENT:
            self.fill_gradient(
                _transformed_bounds(self.transform, command.bounds),
                self.transform.apply(command.gradient_start),
                self.transform.apply(command.gradient_end),
                _with_opacity(
                    command.gradient_start_color,
                    self.opacity * command.opacity,
                ),
                _with_opacity(
                    command.gradient_end_color,
                    self.opacity * command.opacity,
                ),
            )
        elif command.kind == SCENE_LINE:
            var start = self.transform.apply(command.point_start)
            var end = self.transform.apply(command.point_end)
            var stroke_width = command.stroke_width if command.stroke_width > 0.0 else 1.0
            self.stroke_line(
                start,
                end,
                _with_opacity(command.stroke, self.opacity * command.opacity),
                stroke_width,
            )
        elif command.kind == SCENE_PATH and command.has_typed_path:
            if command.stroke_width == 0 and self._fill_polygon(
                command.typed_path,
                _with_opacity(command.fill, self.opacity * command.opacity),
            ):
                return
            self._stroke_typed_path(
                command.typed_path,
                _with_opacity(command.stroke if command.stroke_width > 0.0 else command.fill,
                              self.opacity * command.opacity),
                command.stroke_width if command.stroke_width > 0.0 else 1.0,
            )
        elif command.kind == SCENE_PATH:
            self.fill_rect(
                _transformed_bounds(self.transform, command.bounds),
                _with_opacity(command.fill, self.opacity * command.opacity),
            )
        elif command.kind == SCENE_TEXT and command.has_text_style and uses_label_ink(command.text_style):
            for pixel in raster_label_ink(command.text, command.bounds, command.text_style):
                self.fill_rect(_transformed_bounds(self.transform, pixel), _with_opacity(command.fill, self.opacity * command.opacity))
        elif command.kind == SCENE_TEXT or command.kind == SCENE_IMAGE:
            # Text bounds describe layout, not glyph ink. Filling the line
            # would obscure overlays such as translucent carets.
            pass

    def end_scene(mut self) raises:
        self.frame_count += 1

    def draw_plot_packet(mut self, packet: PlotRenderPacket):
        """Rasterize a compact plot packet inside its declared clip.

        Packet coordinates are already in surface space and deliberately do
        not participate in the renderer transform stack.  This makes the
        method a useful software oracle for the native batch path; callers
        should use the ordinary Scene path when they need transformed marks.
        """
        var saved_has_clip = self.has_clip
        var saved_clip = self.clip
        if self.has_clip:
            self.clip = self.clip.intersection(packet.clip)
        else:
            self.clip = packet.clip
            self.has_clip = True

        for batch_index in range(packet.batch_count()):
            var batch = packet.batch(batch_index)
            if batch.kind == PLOT_RENDER_LINES:
                for item_index in range(batch.count):
                    var line = packet.line(batch.offset + item_index)
                    self.stroke_line(
                        line.start,
                        line.end,
                        _with_opacity(line.color, self.opacity * line.opacity),
                        line.width,
                    )
            elif batch.kind == PLOT_RENDER_INSTANCES:
                for item_index in range(batch.count):
                    var instance = packet.instance(batch.offset + item_index)
                    var color = _with_opacity(
                        instance.color,
                        self.opacity * instance.opacity,
                    )
                    if instance.corner_radius > 0.0:
                        self.fill_rounded_rect(
                            instance.bounds,
                            color,
                            instance.corner_radius,
                        )
                    else:
                        self.fill_rect(instance.bounds, color)
        self.has_clip = saved_has_clip
        self.clip = saved_clip

    def render_plot_packet(mut self, packet: PlotRenderPacket) raises:
        """Render a packet as a complete deterministic software frame."""
        self.begin_scene()
        self.draw_plot_packet(packet)
        self.end_scene()

    def fill_rect(mut self, bounds: Rect, color: Color):
        var visible = bounds
        if self.has_clip:
            visible = visible.intersection(self.clip)
        var left = Int(visible.x)
        var top = Int(visible.y)
        var right = Int(visible.x + visible.width)
        var bottom = Int(visible.y + visible.height)
        if left < 0:
            left = 0
        if top < 0:
            top = 0
        if right > self.width:
            right = self.width
        if bottom > self.height:
            bottom = self.height
        if right <= left or bottom <= top:
            return
        for y in range(top, bottom):
            for x in range(left, right):
                self.pixels[y * self.width + x] = _over(
                    self.pixels[y * self.width + x],
                    color,
                )
                self.rasterized_pixels += 1

    def fill_rounded_rect(mut self, bounds: Rect, color: Color, radius: Float32):
        """Fill an axis-aligned rounded rectangle with optional clipping."""
        var visible = bounds
        if self.has_clip:
            visible = visible.intersection(self.clip)
        var left = Int(visible.x)
        var top = Int(visible.y)
        var right = Int(visible.x + visible.width)
        var bottom = Int(visible.y + visible.height)
        if left < 0:
            left = 0
        if top < 0:
            top = 0
        if right > self.width:
            right = self.width
        if bottom > self.height:
            bottom = self.height
        if right <= left or bottom <= top:
            return
        var safe_radius = radius
        if safe_radius < 0.0:
            safe_radius = 0.0
        var half_width = bounds.width * 0.5
        var half_height = bounds.height * 0.5
        if safe_radius > half_width:
            safe_radius = half_width
        if safe_radius > half_height:
            safe_radius = half_height
        var radius_squared = safe_radius * safe_radius
        for y in range(top, bottom):
            for x in range(left, right):
                var px = Float32(x) + 0.5
                var py = Float32(y) + 0.5
                var inside = True
                if safe_radius > 0.0:
                    var corner_x = bounds.x + safe_radius
                    if px > bounds.x + bounds.width - safe_radius:
                        corner_x = bounds.x + bounds.width - safe_radius
                    var corner_y = bounds.y + safe_radius
                    if py > bounds.y + bounds.height - safe_radius:
                        corner_y = bounds.y + bounds.height - safe_radius
                    var in_horizontal = (
                        px >= bounds.x + safe_radius
                        and px <= bounds.x + bounds.width - safe_radius
                    )
                    var in_vertical = (
                        py >= bounds.y + safe_radius
                        and py <= bounds.y + bounds.height - safe_radius
                    )
                    if not in_horizontal and not in_vertical:
                        var dx = px - corner_x
                        var dy = py - corner_y
                        inside = dx * dx + dy * dy <= radius_squared
                if inside:
                    self.pixels[y * self.width + x] = _over(
                        self.pixels[y * self.width + x],
                        color,
                    )
                    self.rasterized_pixels += 1

    def _fill_polygon(mut self, path: ScenePath, color: Color) -> Bool:
        """Fill one closed linear contour. Other paths retain stroke fallback."""
        var count = path.command_count - 1
        if count < 3 or path.command(0).kind != SCENE_PATH_MOVE_TO or path.command(count).kind != SCENE_PATH_CLOSE:
            return False
        # Classify the whole path first. A nonfinite point in an earlier
        # contour must not suppress a later contour handled by the fallback.
        for i in range(1, count):
            if path.command(i).kind != SCENE_PATH_LINE_TO:
                return False
        var vertices = List[Point](capacity=count)
        var left = self.width
        var right = 0
        var top = self.height
        var bottom = 0
        for i in range(count):
            var point = self.transform.apply(path.command(i).point1)
            if not (isfinite(point.x) and isfinite(point.y)):
                return True
            vertices.append(point)
            var x = _pixel_boundary(Float64(point.x), self.width)
            var y = _pixel_boundary(Float64(point.y), self.height)
            left = min(left, x)
            right = max(right, x)
            top = min(top, y)
            bottom = max(bottom, y)
        if self.has_clip:
            left = max(left, _pixel_boundary(Float64(self.clip.x), self.width))
            right = min(right, _pixel_boundary(Float64(self.clip.x + self.clip.width), self.width))
            top = max(top, _pixel_boundary(Float64(self.clip.y), self.height))
            bottom = min(bottom, _pixel_boundary(Float64(self.clip.y + self.clip.height), self.height))
        if left >= right or top >= bottom:
            return True

        # Toggle parity at each crossing instead of sorting intersections.
        # Fold crossings left of the clip into its first visible pixel.
        var toggles = List[Bool]()
        toggles.resize(right - left, fill=False)
        for y in range(top, bottom):
            var cy = Float64(y) + 0.5
            for i in range(count):
                ref a = vertices[i]
                ref b = vertices[(i + 1) % count]
                # Half-open edges count shared vertices once and skip horizontals.
                if (Float64(a.y) > cy) == (Float64(b.y) > cy):
                    continue
                # Evaluate shared edges in the same direction in both triangles.
                var low = a if a.y < b.y else b
                var high = b if a.y < b.y else a
                # At a vertex use its exact coordinate. The line equation
                # can lose that coordinate when the other end is far away.
                var cx = Float64(low.x)
                if cy != Float64(low.y):
                    var dx = Float64(high.x) - Float64(low.x)
                    var dy = Float64(high.y) - Float64(low.y)
                    # Float32 vertex products fit exactly in Float64. Avoid
                    # adding a small offset to a distant endpoint.
                    var intercept = Float64(low.x) * Float64(high.y) - Float64(high.x) * Float64(low.y)
                    cx = (intercept + cy * dx) / dy
                var start = max(left, _pixel_boundary(cx, right))
                if start < right:
                    toggles[start - left] = not toggles[start - left]
            var inside = False
            for x in range(left, right):
                if toggles[x - left]:
                    inside = not inside
                    toggles[x - left] = False
                if inside:
                    var index = y * self.width + x
                    self.pixels[index] = _over(self.pixels[index], color)
                    self.rasterized_pixels += 1
        return True

    def _stroke_typed_path(
        mut self,
        path: ScenePath,
        color: Color,
        width: Float32,
    ):
        var current = Point(0.0, 0.0)
        var has_current = False
        for index in range(path.command_count):
            var segment = path.command(index)
            if segment.kind == SCENE_PATH_MOVE_TO:
                current = self.transform.apply(segment.point1)
                has_current = True
            elif segment.kind == SCENE_PATH_LINE_TO and has_current:
                var point = self.transform.apply(segment.point1)
                self.stroke_line(current, point, color, width)
                current = point
            elif segment.kind == SCENE_PATH_QUAD_TO and has_current:
                var control = self.transform.apply(segment.point1)
                var end = self.transform.apply(segment.point2)
                var previous = current
                for step in range(1, 9):
                    var amount = Float32(step) / 8.0
                    var inverse = 1.0 - amount
                    var sample = Point(
                        inverse * inverse * previous.x + 2.0 * inverse * amount * control.x + amount * amount * end.x,
                        inverse * inverse * previous.y + 2.0 * inverse * amount * control.y + amount * amount * end.y,
                    )
                    self.stroke_line(current, sample, color, width)
                    current = sample
                current = end
            elif segment.kind == SCENE_PATH_CUBIC_TO and has_current:
                var control1 = self.transform.apply(segment.point1)
                var control2 = self.transform.apply(segment.point2)
                var end = self.transform.apply(segment.point3)
                var previous = current
                for step in range(1, 10):
                    var amount = Float32(step) / 9.0
                    var inverse = 1.0 - amount
                    var sample = Point(
                        inverse * inverse * inverse * previous.x
                        + 3.0 * inverse * inverse * amount * control1.x
                        + 3.0 * inverse * amount * amount * control2.x
                        + amount * amount * amount * end.x,
                        inverse * inverse * inverse * previous.y
                        + 3.0 * inverse * inverse * amount * control1.y
                        + 3.0 * inverse * amount * amount * control2.y
                        + amount * amount * amount * end.y,
                    )
                    self.stroke_line(current, sample, color, width)
                    current = sample
                current = end
            elif segment.kind == SCENE_PATH_CLOSE and has_current:
                has_current = True

    def stroke_line(
        mut self,
        start: Point,
        end: Point,
        color: Color,
        width: Float32,
    ):
        """Rasterize a line segment with a circular coverage threshold."""
        var half_width = width * 0.5
        if half_width <= 0.0:
            half_width = 0.5
        var left = start.x if start.x < end.x else end.x
        var right = start.x if start.x > end.x else end.x
        var top = start.y if start.y < end.y else end.y
        var bottom = start.y if start.y > end.y else end.y
        left -= half_width
        right += half_width
        top -= half_width
        bottom += half_width
        var visible = Rect(left, top, right - left, bottom - top)
        if self.has_clip:
            visible = visible.intersection(self.clip)
        var first_x = Int(visible.x)
        var first_y = Int(visible.y)
        var last_x = Int(visible.x + visible.width)
        var last_y = Int(visible.y + visible.height)
        if first_x < 0:
            first_x = 0
        if first_y < 0:
            first_y = 0
        if last_x > self.width:
            last_x = self.width
        if last_y > self.height:
            last_y = self.height
        if last_x <= first_x or last_y <= first_y:
            return
        var threshold = half_width * half_width
        for y in range(first_y, last_y):
            for x in range(first_x, last_x):
                var px = Float32(x) + 0.5
                var py = Float32(y) + 0.5
                if _line_distance_squared(px, py, start, end) <= threshold:
                    self.pixels[y * self.width + x] = _over(
                        self.pixels[y * self.width + x],
                        color,
                    )
                    self.rasterized_pixels += 1

    def fill_gradient(
        mut self,
        bounds: Rect,
        start: Point,
        end: Point,
        start_color: Color,
        end_color: Color,
    ):
        var visible = bounds
        if self.has_clip:
            visible = visible.intersection(self.clip)
        var left = Int(visible.x)
        var top = Int(visible.y)
        var right = Int(visible.x + visible.width)
        var bottom = Int(visible.y + visible.height)
        if left < 0:
            left = 0
        if top < 0:
            top = 0
        if right > self.width:
            right = self.width
        if bottom > self.height:
            bottom = self.height
        if right <= left or bottom <= top:
            return
        var delta_x = end.x - start.x
        var delta_y = end.y - start.y
        var span = delta_x * delta_x + delta_y * delta_y
        if span <= 0.0:
            span = bounds.width * bounds.width
            if span <= 0.0:
                span = 1.0
        for y in range(top, bottom):
            for x in range(left, right):
                var amount = (
                    (Float32(x) - start.x) * delta_x
                    + (Float32(y) - start.y) * delta_y
                ) / span
                amount = _clamp_unit(amount)
                var color = Color(
                    _lerp(
                        start_color.red,
                        end_color.red,
                        amount,
                    ),
                    _lerp(
                        start_color.green,
                        end_color.green,
                        amount,
                    ),
                    _lerp(
                        start_color.blue,
                        end_color.blue,
                        amount,
                    ),
                    _lerp(
                        start_color.alpha,
                        end_color.alpha,
                        amount,
                    ),
                )
                self.pixels[y * self.width + x] = _over(
                    self.pixels[y * self.width + x],
                    color,
                )
                self.rasterized_pixels += 1

    def pixel(self, x: Int, y: Int) -> Color:
        """Read a pixel, returning transparent black outside the surface."""
        if x < 0 or x >= self.width or y < 0 or y >= self.height:
            return Color(0.0, 0.0, 0.0, 0.0)
        return self.pixels[y * self.width + x]

    def checksum(self) -> Int:
        """Return a stable integer checksum for snapshot-style tests."""
        var result = 0
        for index in range(len(self.pixels)):
            var color = self.pixels[index]
            result += Int(_clamp_unit(color.red) * 255.0)
            result += Int(_clamp_unit(color.green) * 255.0) * 3
            result += Int(_clamp_unit(color.blue) * 255.0) * 7
            result += Int(_clamp_unit(color.alpha) * 255.0) * 11
        return result

    def ppm(self) -> String:
        """Return the exact RGB surface as a deterministic ASCII PPM image.

        PPM is intentionally used at this boundary because it is lossless,
        dependency-free, and easy for CI to archive or convert to PNG. The
        renderer's configured background should normally be opaque; when it is
        not, the RGB channels still preserve the software oracle's clamped
        surface values while the checksum continues to include alpha.
        """
        var result = String("P3\n", self.width, " ", self.height, "\n255\n")
        for y in range(self.height):
            for x in range(self.width):
                var color = self.pixels[y * self.width + x]
                result += String(
                    Int(_clamp_unit(color.red) * 255.0),
                    " ",
                    Int(_clamp_unit(color.green) * 255.0),
                    " ",
                    Int(_clamp_unit(color.blue) * 255.0),
                )
                if x + 1 == self.width:
                    result += "\n"
                else:
                    result += " "
        return result

    def supports_incremental(self) -> Bool:
        return False
