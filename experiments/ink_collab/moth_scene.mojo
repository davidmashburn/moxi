"""Draw an Ink moth projection as portable Moxi scene paths."""

from std.math import ceil, isfinite
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.raster import RasterImage
from moxi.geometry import Point
from moxi.scene import Scene
from moxi.scene_path import ScenePath, ScenePathStorage
from moxi.style import Color
from moxi_vector.bezier import BezierKind, BezierPath
from moxi_vector.ink import InkVertex
from moth import read_moth


def _color(rgba: UInt32) -> Color:
    return Color(
        Float32(rgba >> 24) / 255,
        Float32((rgba >> 16) & 255) / 255,
        Float32((rgba >> 8) & 255) / 255,
        Float32(rgba & 255) / 255,
    )


@fieldwise_init
struct _Placement(ImplicitlyCopyable):
    var x: Float32
    var y: Float32
    var scale: Float32

    def point(self, p: InkVertex) -> Point:
        return Point(self.x + self.scale * Float32(p.x), self.y + self.scale * Float32(p.y))

    def path(self, curve: BezierPath) raises -> ScenePath:
        if curve.compound() or not curve.segment_count():
            raise Error("Expected a single moth contour")
        var path = ScenePath(ScenePathStorage.EXTENDED)
        path.move_to(self.point(curve.segment(0).p0))
        for i in range(curve.segment_count()):
            var s = curve.segment(i)
            if s.kind == BezierKind.CUBIC:
                path.cubic_to(self.point(s.p1), self.point(s.p2), self.point(s.p3))
            elif not curve.closed or i + 1 < curve.segment_count():
                path.line_to(self.point(s.p3))
        if curve.closed:
            path.close()
        if not path.valid:
            raise Error("Moth contour exceeds scene path capacity")
        return path^


def draw_moth(mut scene: Scene, svg: String, x: Float32, y: Float32, scale: Float32) raises:
    """Append a projected 834 × 1042 moth with page origin (x, y)."""
    if not (scale > 0 and isfinite(x) and isfinite(y) and isfinite(scale)):
        raise Error("Invalid moth placement")
    var doc = read_moth(svg)
    var placement = _Placement(x, y, scale)
    var clear = Color(0, 0, 0, 0)
    # Stage all paths so an invalid input cannot leave half a moth on screen.
    var drawing = Scene()
    for slot in range(len(doc.studio.marks)):
        var row = Int(doc.studio.marks[slot].curve)
        if row < 0:
            raise Error("Expected an editable moth path")
        var paint = doc.studio.path_paint(slot)
        if paint.ramp.end or paint.outline:
            raise Error("Expected a solid moth fill or stroke")
        var path = placement.path(doc.studio.curves[row])
        var color = _color(paint.color)
        var id = scene.count() + slot + 1
        if paint.filled:
            drawing.append_typed_path(id, path, color, clear, 0)
        else:
            drawing.append_typed_path(id, path, clear, color, Float32(paint.width) * scale)
    for command in drawing.commands:
        scene.append(command)


# Bound transient raster memory before converting floating dimensions to Int.
comptime _MAX_PREVIEW_SIDE = 4096


def moth_bitmap(svg: String, scale: Float32) raises -> RasterImage:
    """Rasterize the same typed paths for scene consumers that accept bitmaps."""
    if not (scale > 0 and scale * 1042 <= _MAX_PREVIEW_SIDE):
        raise Error("Invalid moth preview size")
    var scene = Scene()
    draw_moth(scene, svg, 0, 0, scale)
    var width = Int(ceil(scale * 834))
    var height = Int(ceil(scale * 1042))
    var renderer = CanvasSceneRenderer(width, height)
    renderer.render_scene(scene)
    if renderer.error_count() or renderer.fallback_count:
        raise Error("Unable to render all moth paths")
    var image = RasterImage()
    image.width = width
    image.height = height
    image.pixels = renderer.rgba_bytes()
    return image^
