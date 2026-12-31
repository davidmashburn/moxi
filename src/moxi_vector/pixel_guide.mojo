"""A frozen page-space guide for painting independent of vector selection and zoom."""
from std.collections import List
from std.math import abs, ceil, sqrt
from moxi.pixel_tiles import MAX_SIDE
from .selection_trace import SelectionTrace
from .bezier import BezierPath, flatten_bezier


comptime MAX_GUIDE_KNOTS = 1024
comptime MAX_GUIDE_POINTS = 8192
comptime MAX_GUIDE_LENGTH = MAX_SIDE


@fieldwise_init
struct GuidePoint(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var start: Bool

    def distance(self, other: Self) -> Float64:
        var dx = self.x-other.x
        var dy = self.y-other.y
        return sqrt(dx*dx+dy*dy)


struct PixelGuide(Movable):
    """Store edges only. A long straight line costs two points at any zoom."""
    var _points: List[GuidePoint]
    var length: Float64

    def __init__(out self, path: BezierPath, dx: Float64 = 0, dy: Float64 = 0) raises:
        self._points = List[GuidePoint]()
        self.length = 0
        if not path.segment_count() or path.count() > MAX_GUIDE_KNOTS:
            raise Error("Choose a simpler guide")
        path.validate_loops()
        if path.compound():
            var start = 0
            while start < path.count():
                var loop = path.contour(start)
                self._append(loop,dx,dy)
                start += loop.count()
        else:
            self._append(path,dx,dy)

    def __init__(out self, var trace: SelectionTrace) raises:
        """The tracer only returns closed, axis-aligned contours. Skip curve subdivision."""
        var path = trace^.finish()
        self._points = List[GuidePoint]()
        self.length = 0
        var start = 0
        for i in range(path.count()):
            var k = path.knot(i)
            self._add(GuidePoint(k.x,k.y,i == start))
            if k.loop or i+1 == path.count():
                var first = path.knot(start)
                self._add(GuidePoint(first.x,first.y,False))
                start = i+1

    def _add(mut self, p: GuidePoint) raises:
        if self.count() >= MAX_GUIDE_POINTS:
            raise Error("Too many guide points")
        if not p.start:
            self.length += p.distance(self._points[len(self._points)-1])
            if self.length > MAX_GUIDE_LENGTH:
                raise Error("Guide is too long")
        self._points.append(p)

    def _append(mut self, path: BezierPath, dx: Float64, dy: Float64) raises:
        # Flattening repeats the first anchor only for closed contours.
        var flat = flatten_bezier(path,error_px=0.125,max_points=MAX_GUIDE_POINTS-len(self._points))
        for i in range(len(flat)):
            var p = GuidePoint(flat[i].x+dx,flat[i].y+dy,i == 0)
            if not (abs(p.x) <= 4*MAX_SIDE and abs(p.y) <= 4*MAX_SIDE):
                raise Error("Guide is too far from the page")
            self._add(p)

    def count(self) -> Int:
        return len(self._points)


struct GuideCursor(Movable):
    """Split long edges lazily. Return each exact endpoint once, with a lift at each new contour."""
    var _points: List[GuidePoint]
    var _index: Int
    var _step: Int
    var _parts: Int
    var _span: Float64

    def __init__(out self, guide: PixelGuide, span: Int) raises:
        if not 1 <= span <= 64:
            raise Error("Invalid guide step")
        self._points = guide._points.copy()
        self._index = 0
        self._step = 0
        self._parts = 0
        self._span = Float64(span)

    def done(self) -> Bool:
        return self._index == len(self._points)

    def next(mut self) raises -> GuidePoint:
        if self.done():
            raise Error("Guide is complete")
        var p = self._points[self._index]
        if not p.start:
            var a = self._points[self._index-1]
            if not self._step:
                self._parts = max(1,Int(ceil(p.distance(a)/self._span)))
            self._step += 1
            if self._step < self._parts:
                var t = Float64(self._step)/Float64(self._parts)
                return GuidePoint(a.x+t*(p.x-a.x),a.y+t*(p.y-a.y),False)
        self._step = 0
        self._index += 1
        return p
