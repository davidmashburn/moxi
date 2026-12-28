"""Replace one span by hand. Split only the two edges touched by the pen."""
from std.math import sqrt
from .bezier import BezierPath, BezierKind, PathLocation, locate_segment
from .contours import oriented
from .ink import InkVertex
from .pencil import pencil_path
from .studio import MAX_PATH_KNOTS


def attach(path: BezierPath, p: InkVertex, scale: Float64) raises -> PathLocation:
    var end = locate_segment(path,p.x,p.y,14/scale,0.04/scale,include_ends=True)
    if end.segment < 0:
        raise Error("Start and finish on the path")
    # Use one representation of an anchor, including the closing seam.
    if end.t == 1 and (path.closed or end.segment+1 < path.segment_count()):
        return PathLocation((end.segment+1)%path.count(),0)
    return end


def _distance(a: InkVertex, b: InkVertex) -> Float64:
    return sqrt((b.x-a.x)**2+(b.y-a.y)**2)


comptime TARGET_RADIUS = 14


@fieldwise_init
struct Tip(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NEAREST = Self(0)
    comptime START = Self(1)
    comptime END = Self(2)


def pick_tip(path: BezierPath, p: InkVertex, scale: Float64, choice: Tip) raises -> Int:
    if path.closed or path.compound() or path.count() < 2 or not 1e-6 <= scale <= 1e6:
        raise Error("Choose an open path")
    var first = path._knots[0]
    var last = path._knots[path.count()-1]
    var a = (first.x-p.x)**2+(first.y-p.y)**2
    var b = (last.x-p.x)**2+(last.y-p.y)**2
    var start = choice == Tip.START or (choice == Tip.NEAREST and a < b)
    if not (a if start else b) <= (Float64(TARGET_RADIUS)/scale)**2:
        raise Error("Start on an endpoint")
    return 0 if start else path.count()-1


def extension(path: BezierPath, points: List[InkVertex], scale: Float64,
              smoothing: Float64, choice: Tip, straight: Bool) raises -> BezierPath:
    if not 2 <= len(points) <= MAX_PATH_KNOTS:
        raise Error("Draw a longer stroke")
    var k = path._knots[pick_tip(path,points[0],scale,choice)]
    var anchor = InkVertex(k.x,k.y,1)
    var last = points[len(points)-1]
    if min(_distance(points[0],last),_distance(anchor,last))*scale < 2:
        raise Error("Move away from the endpoint")
    if straight:
        var line = BezierPath(MAX_PATH_KNOTS)
        line.append_line(k.x,k.y)
        line.append_line(last.x,last.y)
        return line^
    var samples = points.copy()
    samples[0] = anchor
    return pencil_path(samples,scale,smoothing)


struct Redraw(Movable):
    var source: BezierPath
    var first: Int
    var last: Int
    var replacement: BezierPath
    var wrap: Bool

    def __init__(out self, path: BezierPath, mut points: List[InkVertex],
                 scale: Float64, smoothing: Float64) raises:
        if path.compound() or not 2 <= len(points) <= MAX_PATH_KNOTS or not 1e-6 <= scale <= 1e6:
            raise Error("Invalid redraw")
        var a = attach(path,points[0],scale)
        var b = attach(path,points[len(points)-1],scale)
        var backward = a.segment > b.segment or (a.segment == b.segment and a.t > b.t)
        if backward:
            swap(a,b)
        if a.segment == b.segment and a.t == b.t:
            raise Error("Choose distinct endpoints")
        # A full path can still shrink. Allow both cuts in scratch.
        self.source = BezierPath(MAX_PATH_KNOTS+2)
        self.source._knots = path._knots.copy()
        self.source.closed = path.closed
        self.source.even_odd = path.even_odd
        self.first = a.segment+Int(a.t > 0)
        self.last = b.segment+Int(b.t > 0)
        if 0.0 < b.t < 1.0:
            _ = self.source.split(b.segment,b.t)
            if a.segment == b.segment:
                a.t /= b.t
        if 0.0 < a.t < 1.0:
            _ = self.source.split(a.segment,a.t)
            self.last += 1
        var p = self.source._knots[self.first]
        var q = self.source._knots[self.last]
        var begin = InkVertex(p.x,p.y,1)
        var end = InkVertex(q.x,q.y,1)
        if _distance(begin,end)*scale < 2:
            raise Error("Choose distinct endpoints")
        points[0] = end if backward else begin
        points[len(points)-1] = begin if backward else end
        self.replacement = pencil_path(points,scale,smoothing)
        if self.replacement.count() < 2:
            raise Error("Draw a longer stroke")
        if backward:
            var forward = BezierPath(MAX_PATH_KNOTS)
            for i in range(self.replacement.count()):
                forward.append_knot(oriented(self.replacement,i,True))
            swap(self.replacement,forward)
        self.wrap = False
        if path.closed:
            var balance = Float64(0)
            for i in range(self.source.count()):
                var s = self.source._segment(i)
                var d = _distance(s.p0,s.p3)
                if s.kind == BezierKind.CUBIC:
                    d = _distance(s.p0,s.p1)+_distance(s.p1,s.p2)+_distance(s.p2,s.p3)
                balance += d if self.first <= i < self.last else -d
            self.wrap = balance > 0

    def splice(self) raises -> BezierPath:
        if self.wrap and not self.source.closed:
            raise Error("Open path has one route")
        var result = BezierPath(MAX_PATH_KNOTS)
        var left = self.last if self.wrap else self.first
        var right = self.first if self.wrap else self.last
        # When replacing across the closing seam, start at the retained arc.
        for i in range(self.first if self.wrap else 0,left):
            result.append_knot(self.source._knots[i])
        for i in range(self.replacement.count()):
            var k = oriented(self.replacement,i,self.wrap)
            if i == 0:
                var start = self.source._knots[left]
                start.out_x = k.out_x
                start.out_y = k.out_y
                start.outgoing = k.outgoing
                k = start
            elif i == self.replacement.count()-1:
                var stop = self.source._knots[right]
                stop.in_x = k.in_x
                stop.in_y = k.in_y
                if self.wrap:
                    result._knots[0] = stop
                    break
                k = stop
            result.append_knot(k)
        if not self.wrap:
            for i in range(right+1,self.source.count()):
                result.append_knot(self.source._knots[i])
        result.set_closed(self.source.closed)
        result.even_odd = self.source.even_odd
        return result^
