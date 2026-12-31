"""Pick exposed upper-wing paint in a bitmap of Ink's 19-path moth."""

from std.math import ceil, isfinite
from moxi.geometry import Point, Rect
from moxi_vector.fill import fill_contains
from moxi_vector.ink import InkVertex
from moxi_vector.pick import InkSweep, stroke_hit
from moxi_vector.studio import curve_samples
from moxi_vector.visibility import InkBounds, ink_bounds
from moth import project_moth, read_moth
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB

comptime NO_WING = -1


@fieldwise_init
struct _Shape(Movable):
    var points: List[InkVertex]
    var bounds: InkBounds
    var filled: Bool

    def covers(self, x: Float64, y: Float64) -> Bool:
        if not (self.bounds.x0 <= x <= self.bounds.x1 and self.bounds.y0 <= y <= self.bounds.y1):
            return False
        if self.filled:
            return fill_contains(self.points, x, y)
        return stroke_hit(self.points, InkSweep(x, y, x, y, 0))


struct MothPicker(Movable):
    """One immutable base SVG and raster scale. The display rectangle may change."""

    var _shapes: List[_Shape]
    var _width: Float64
    var _height: Float64

    @no_inline
    def __init__(out self, svg: String, scale: Float32 = 0.60) raises:
        if not (scale > 0 and scale * 1042 <= 4096):
            raise Error("Invalid moth bitmap scale")
        # Validate the wing bindings, then sample the very same plain SVG
        # used for the bitmap. Color changes never change these contours.
        var doc = read_moth(project_moth(svg, DEFAULT_RGB, DEFAULT_RGB))
        self._shapes = List[_Shape]()
        for slot in range(len(doc.studio.marks)):
            var row = Int(doc.studio.marks[slot].curve)
            if row < 0:
                raise Error("Expected an editable moth path")
            ref path = doc.studio.curves[row]
            var paint = doc.studio.path_paint(slot)
            var offset = doc.studio.offset(slot)
            if (path.compound() or path.even_odd or paint.ramp.end or paint.outline
                    or offset.x != 0 or offset.y != 0 or paint.color & 255 != 255):
                raise Error("Expected simple opaque moth paths")
            var points = curve_samples(path, doc.studio.curve_info[row].width)
            var bounds = ink_bounds(points)
            self._shapes.append(_Shape(points^, bounds, paint.filled))
        # moth_bitmap rounds *up* to whole texels. AppKit scales the full
        # bitmap to bounds, including its fractional clear right/bottom edge.
        self._width = Float64(ceil(scale * 834)) / Float64(scale)
        self._height = Float64(ceil(scale * 1042)) / Float64(scale)

    @no_inline
    def hit(self, point: Point, bounds: Rect) -> Int:
        if not (bounds.contains(point) and isfinite(bounds.width) and isfinite(bounds.height)):
            return NO_WING
        var x = (Float64(point.x) - Float64(bounds.x)) * self._width / Float64(bounds.width)
        var y = (Float64(point.y) - Float64(bounds.y)) * self._height / Float64(bounds.height)
        # Only the first two paths are editable. A later eye, highlight or
        # body path covers that paint and must block the click.
        if not self._shapes[LEFT_WING].bounds.union(
                self._shapes[RIGHT_WING].bounds).contains(InkBounds(x, y, x, y)):
            return NO_WING
        for slot in range(len(self._shapes) - 1, -1, -1):
            if self._shapes[slot].covers(x, y):
                return slot if slot == LEFT_WING or slot == RIGHT_WING else NO_WING
        return NO_WING
