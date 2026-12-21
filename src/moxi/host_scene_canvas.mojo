"""Replay portable scenes into the scalar app host's vector paint API."""

from std.collections import List
from std.ffi import external_call
from std.math import ceil

from . import app_host
from .geometry import Point, Rect, Transform
from .label_font import LABEL_FONT, label_ink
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
    SCENE_RESET_TRANSFORM,
    SCENE_ROUNDED_RECT,
    SCENE_TEXT,
    SCENE_TRANSFORM,
    Scene,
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
from .scene_text import TEXT_ALIGN_CENTER, TEXT_ALIGN_END
from .software import SoftwareSceneRenderer
from .style import Color


def _channel(value: Float32) -> UInt8:
    var clamped = max(Float32(0.0), min(Float32(1.0), value))
    return UInt8(clamped * 255.0 + 0.5)


def _pack_scene_rgba(renderer: SoftwareSceneRenderer) -> List[UInt8]:
    var bytes = List[UInt8]()
    var count = renderer.width * renderer.height * 4
    bytes.reserve(count)
    for index in range(renderer.width * renderer.height):
        var color = renderer.pixels[index]
        bytes.append(_channel(color.red))
        bytes.append(_channel(color.green))
        bytes.append(_channel(color.blue))
        bytes.append(_channel(color.alpha))
    return bytes^


def _rgba_color(color: Color, opacity: Float32 = 1.0) -> UInt32:
    return (
        UInt32(_channel(color.red)) << 24
        | UInt32(_channel(color.green)) << 16
        | UInt32(_channel(color.blue)) << 8
        | UInt32(_channel(color.alpha * opacity))
    )


def _compose_transform(outer: Transform, inner: Transform) -> Transform:
    return Transform(
        outer.m11 * inner.m11 + outer.m21 * inner.m12,
        outer.m12 * inner.m11 + outer.m22 * inner.m12,
        outer.m11 * inner.m21 + outer.m21 * inner.m22,
        outer.m12 * inner.m21 + outer.m22 * inner.m22,
        outer.m11 * inner.tx + outer.m21 * inner.ty + outer.tx,
        outer.m12 * inner.tx + outer.m22 * inner.ty + outer.ty,
    )


def _transform_rect(transform: Transform, bounds: Rect) -> Rect:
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


def _scene_needs_software_bitmap(scene: Scene) -> Bool:
    """Reserve the software raster path for offscreen layers or absent native surfaces."""
    for index in range(scene.count()):
        var command = scene.command(index)
        if command.kind == SCENE_IMAGE:
            return True
        if command.kind == SCENE_PUSH_LAYER and command.offscreen:
            return True
    return False


def _consider_scene_point(
    mut min_x: Float32,
    mut min_y: Float32,
    mut saw_geometry: Bool,
    x: Float32,
    y: Float32,
):
    saw_geometry = True
    if x < min_x:
        min_x = x
    if y < min_y:
        min_y = y


def _scene_origin_minimum(scene: Scene) -> Point:
    """Lower-left extent of drawable scene geometry in scene coordinates."""
    var min_x = Float32(1.0e9)
    var min_y = Float32(1.0e9)
    var saw_geometry = False
    for index in range(scene.count()):
        var command = scene.command(index)
        if (
            command.kind == SCENE_PUSH_LAYER
            or command.kind == SCENE_POP_LAYER
            or command.kind == SCENE_POP_CLIP
            or command.kind == SCENE_RESET_TRANSFORM
        ):
            continue
        var bounds = command.bounds
        if bounds.width > 0.0 or bounds.height > 0.0 or command.text:
            _consider_scene_point(min_x, min_y, saw_geometry, bounds.x, bounds.y)
        if command.kind == SCENE_LINE:
            _consider_scene_point(
                min_x, min_y, saw_geometry, command.point_start.x, command.point_start.y
            )
            _consider_scene_point(
                min_x, min_y, saw_geometry, command.point_end.x, command.point_end.y
            )
        elif command.kind == SCENE_LINEAR_GRADIENT:
            _consider_scene_point(
                min_x,
                min_y,
                saw_geometry,
                command.gradient_start.x,
                command.gradient_start.y,
            )
            _consider_scene_point(
                min_x,
                min_y,
                saw_geometry,
                command.gradient_end.x,
                command.gradient_end.y,
            )
        elif command.kind == SCENE_CLIP:
            _consider_scene_point(min_x, min_y, saw_geometry, bounds.x, bounds.y)

    if not saw_geometry:
        return Point(0.0, 0.0)
    return Point(min_x, min_y)


def _scene_uses_canvas_local_coordinates(scene: Scene, bounds: Rect) -> Bool:
    """True when scene IR uses card-local coordinates (0, 0) instead of layout space."""
    for index in range(scene.count()):
        var command = scene.command(index)
        if command.kind == SCENE_RECT or command.kind == SCENE_ROUNDED_RECT:
            var rect = command.bounds
            if (
                abs(rect.x - bounds.x) < 0.5
                and abs(rect.y - bounds.y) < 0.5
                and abs(rect.width - bounds.width) < 0.5
                and abs(rect.height - bounds.height) < 0.5
            ):
                return False
            return rect.x < 0.5 and rect.y < 0.5
    var origin = _scene_origin_minimum(scene)
    return origin.x < 0.5 and origin.y < 0.5


def _replay_typed_path(path: ScenePath, transform: Transform):
    var count = path.command_count
    for index in range(count):
        var segment = path.command(index)
        if segment.kind == SCENE_PATH_MOVE_TO:
            var point = transform.apply(segment.point1)
            app_host.path_move(point.x, point.y)
        elif segment.kind == SCENE_PATH_LINE_TO:
            var point = transform.apply(segment.point1)
            app_host.path_line(point.x, point.y)
        elif segment.kind == SCENE_PATH_QUAD_TO:
            var control = transform.apply(segment.point1)
            var point = transform.apply(segment.point2)
            app_host.path_quad(control.x, control.y, point.x, point.y)
        elif segment.kind == SCENE_PATH_CUBIC_TO:
            var control1 = transform.apply(segment.point1)
            var control2 = transform.apply(segment.point2)
            var point = transform.apply(segment.point3)
            app_host.path_cubic(
                control1.x,
                control1.y,
                control2.x,
                control2.y,
                point.x,
                point.y,
            )
        elif segment.kind == SCENE_PATH_CLOSE:
            app_host.path_close()


def _text_align(style_align: Int) -> Int32:
    if style_align == TEXT_ALIGN_CENTER:
        return Int32(app_host.ALIGN_CENTER)
    if style_align == TEXT_ALIGN_END:
        return Int32(app_host.ALIGN_RIGHT)
    return Int32(app_host.ALIGN_LEFT)


struct HostImmediateSceneRenderer(SceneRenderer):
    """Draw scene IR through CoreGraphics-backed ``moxi_host_*`` commands."""

    var opacity: Float32
    var opacity_stack: List[Float32]
    var transform: Transform
    var clip_depth: Int

    def __init__(out self):
        self.opacity = 1.0
        self.opacity_stack = List[Float32]()
        self.transform = Transform()
        self.clip_depth = 0

    def begin_scene(mut self) raises:
        self.opacity = 1.0
        self.transform = Transform()
        self.clip_depth = 0
        self.opacity_stack = List[Float32]()

    def _opacity(self, command: SceneCommand) -> Float32:
        return self.opacity * command.opacity

    def draw_scene_command(mut self, command: SceneCommand) raises:
        if command.kind == SCENE_CLIP:
            var bounds = _transform_rect(self.transform, command.bounds)
            app_host.clip(bounds.x, bounds.y, bounds.width, bounds.height, 0.0)
            self.clip_depth += 1
        elif command.kind == SCENE_POP_CLIP:
            if self.clip_depth > 0:
                app_host.pop_clip()
                self.clip_depth -= 1
        elif command.kind == SCENE_PUSH_LAYER:
            if command.offscreen:
                raise Error("offscreen layers use the software bitmap fallback")
            self.opacity_stack.append(self.opacity)
            self.opacity *= max(Float32(0.0), min(Float32(1.0), command.opacity))
        elif command.kind == SCENE_POP_LAYER:
            if len(self.opacity_stack) > 0:
                self.opacity = self.opacity_stack.pop()
        elif command.kind == SCENE_TRANSFORM:
            self.transform = _compose_transform(self.transform, command.transform)
        elif command.kind == SCENE_RESET_TRANSFORM:
            self.transform = Transform()
        elif command.kind == SCENE_RECT:
            var bounds = _transform_rect(self.transform, command.bounds)
            app_host.rect(
                bounds.x,
                bounds.y,
                bounds.width,
                bounds.height,
                0.0,
                _rgba_color(command.fill, self._opacity(command)),
            )
            if command.stroke_width > 0.0 and command.stroke.alpha > 0.0:
                app_host.stroke_rounded_rect(
                    bounds.x,
                    bounds.y,
                    bounds.width,
                    bounds.height,
                    0.0,
                    command.stroke_width,
                    _rgba_color(command.stroke, self._opacity(command)),
                )
        elif command.kind == SCENE_ROUNDED_RECT:
            var bounds = _transform_rect(self.transform, command.bounds)
            if command.fill.alpha > 0.0:
                app_host.rect(
                    bounds.x,
                    bounds.y,
                    bounds.width,
                    bounds.height,
                    command.corner_radius,
                    _rgba_color(command.fill, self._opacity(command)),
                )
            if command.stroke_width > 0.0 and command.stroke.alpha > 0.0:
                app_host.stroke_rounded_rect(
                    bounds.x,
                    bounds.y,
                    bounds.width,
                    bounds.height,
                    command.corner_radius,
                    command.stroke_width,
                    _rgba_color(command.stroke, self._opacity(command)),
                )
        elif command.kind == SCENE_LINEAR_GRADIENT:
            var bounds = _transform_rect(self.transform, command.bounds)
            var start = self.transform.apply(command.gradient_start)
            var end = self.transform.apply(command.gradient_end)
            app_host.linear_gradient(
                bounds.x,
                bounds.y,
                bounds.width,
                bounds.height,
                start.x,
                start.y,
                end.x,
                end.y,
                _rgba_color(command.gradient_start_color, self._opacity(command)),
                _rgba_color(command.gradient_end_color, self._opacity(command)),
                self._opacity(command),
            )
        elif command.kind == SCENE_LINE:
            var start = self.transform.apply(command.point_start)
            var end = self.transform.apply(command.point_end)
            var stroke_width = command.stroke_width if command.stroke_width > 0.0 else 1.0
            app_host.line(
                start.x,
                start.y,
                end.x,
                end.y,
                stroke_width,
                _rgba_color(command.stroke, self._opacity(command)),
            )
        elif command.kind == SCENE_PATH and command.has_typed_path:
            app_host.path_begin()
            _replay_typed_path(command.typed_path, self.transform)
            var fill_opacity = command.fill.alpha * self._opacity(command)
            var stroke_opacity = command.stroke.alpha * self._opacity(command)
            app_host.path_paint(
                _rgba_color(command.fill, 1.0),
                fill_opacity,
                _rgba_color(command.stroke, 1.0),
                command.stroke_width,
                stroke_opacity,
            )
        elif command.kind == SCENE_TEXT and command.has_text_style and command.text_style.family == LABEL_FONT:
            for pixel in label_ink(command.text, command.bounds.x, command.bounds.y):
                var ink = _transform_rect(self.transform, pixel)
                app_host.rect(
                    ink.x,
                    ink.y,
                    ink.width,
                    ink.height,
                    0.0,
                    _rgba_color(command.fill, self._opacity(command)),
                )
        elif command.kind == SCENE_TEXT and command.text.byte_length() > 0:
            var bounds = _transform_rect(self.transform, command.bounds)
            var size = Float32(14.0)
            var face = Int32(app_host.FONT_SYSTEM)
            var weight = Int32(app_host.WEIGHT_REGULAR)
            var align = Int32(app_host.ALIGN_LEFT)
            if command.has_text_style:
                size = command.text_style.size
                if command.text_style.family == "Georgia" or command.text_style.family == "serif":
                    face = Int32(app_host.FONT_SERIF)
                if command.text_style.weight >= 600:
                    weight = Int32(app_host.WEIGHT_BOLD)
                align = _text_align(command.text_style.align)
            app_host.text(
                Int32(0),
                bounds.x,
                bounds.y,
                bounds.width,
                bounds.height,
                command.text,
                size,
                face=face,
                weight=weight,
                align=align,
                color=_rgba_color(command.fill, self._opacity(command)),
            )
        elif command.kind == SCENE_BITMAP:
            if command.raster.is_empty():
                return
            var image_bounds = _transform_rect(self.transform, command.bounds)
            external_call["moxi_host_bitmap", NoneType](
                command.raster.pixels.unsafe_ptr(),
                Int32(len(command.raster.pixels)),
                Int32(command.raster.width),
                Int32(command.raster.height),
                image_bounds.x,
                image_bounds.y,
                image_bounds.width,
                image_bounds.height,
                self._opacity(command),
            )

    def end_scene(mut self) raises:
        while self.clip_depth > 0:
            app_host.pop_clip()
            self.clip_depth -= 1


def present_scene_in_rect(scene: Scene, bounds: Rect, background: Color):
    """Vector-replay a scene through host drawing commands (bitmap only when required)."""
    if bounds.width <= 1.0 or bounds.height <= 1.0 or scene.count() == 0:
        return
    if _scene_needs_software_bitmap(scene):
        var pixel_width = Int(ceil(Float64(bounds.width)))
        var pixel_height = Int(ceil(Float64(bounds.height)))
        if pixel_width < 1:
            pixel_width = 1
        if pixel_height > 2048:
            pixel_height = 2048
        if pixel_width > 2048:
            pixel_width = 2048
        var renderer = SoftwareSceneRenderer(pixel_width, pixel_height, background)
        try:
            renderer.begin_scene()
            renderer.transform = Transform(tx=-bounds.x, ty=-bounds.y)
            for index in range(scene.count()):
                renderer.draw_scene_command(scene.command(index))
            renderer.end_scene()
        except:
            return
        var rgba = _pack_scene_rgba(renderer)
        if len(rgba) == 0:
            return
        app_host.clip(bounds.x, bounds.y, bounds.width, bounds.height, 0.0)
        external_call["moxi_host_bitmap", NoneType](
            rgba.unsafe_ptr(),
            Int32(len(rgba)),
            Int32(pixel_width),
            Int32(pixel_height),
            bounds.x,
            bounds.y,
            bounds.width,
            bounds.height,
            Float32(1.0),
        )
        app_host.pop_clip()
        return

    app_host.clip(bounds.x, bounds.y, bounds.width, bounds.height, 0.0)
    var renderer = HostImmediateSceneRenderer()
    try:
        renderer.begin_scene()
        if _scene_uses_canvas_local_coordinates(scene, bounds):
            renderer.transform = Transform(tx=bounds.x, ty=bounds.y)
        for index in range(scene.count()):
            renderer.draw_scene_command(scene.command(index))
        renderer.end_scene()
    except:
        app_host.pop_clip()
        return
    app_host.pop_clip()