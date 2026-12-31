"""Endpoint decorations for expanded, uniform strokes.

Trim the neighboring cubic or straight run. The two offset rails and the marker
share boundary vertices, so even a translucent arrow paints exactly once.
"""
from std.math import sqrt
from .bezier import BezierKind, BezierSegment, _subdivide
from .predicates import orientation_sign
from .ink import InkVertex
from .parallel import _line, _round, _sub, _length, _dot, _add


@fieldwise_init
struct MarkerKind(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime ARROW = Self(1)
    comptime SWEPT = Self(2)
    comptime DIAMOND = Self(3)
    comptime BAR = Self(4)
    comptime CIRCLE = Self(5)


@fieldwise_init
struct Marker(ImplicitlyCopyable):
    var kind: MarkerKind
    var percent: Int
    var extend: Bool

    @staticmethod
    def plain() -> Self:
        return Self(MarkerKind.NONE,100,False)

    def active(self) -> Bool:
        return self.kind != MarkerKind.NONE

    def valid(self) -> Bool:
        return 0 <= self.kind.value <= MarkerKind.CIRCLE.value and 50 <= self.percent <= 300

    def depth(self, width: Float64) -> Float64:
        var size = width*Float64(self.percent)/100
        if self.kind == MarkerKind.ARROW:
            return 4*size
        if self.kind == MarkerKind.SWEPT or self.kind == MarkerKind.DIAMOND:
            return 3*size
        if self.kind == MarkerKind.BAR:
            return size
        if self.kind == MarkerKind.CIRCLE:
            # Connect the circle where the chord equals the shaft width.
            var r = 1.5*size
            return width/2+sqrt(r*r-width*width/4)+r
        return 0


@fieldwise_init
struct Markers(ImplicitlyCopyable):
    var start: Marker
    var end: Marker

    @staticmethod
    def plain() -> Self:
        return Self(Marker.plain(),Marker.plain())

    def active(self) -> Bool:
        return self.start.active() or self.end.active()


def _reverse(s: BezierSegment) -> BezierSegment:
    return BezierSegment(s.p3,s.p2,s.p1,s.p0,s.kind)


def continue_line(mut source: List[BezierSegment], s: BezierSegment) -> Bool:
    # A straight run can carry a marker across redundant Pencil samples.
    # Never remove even a shallow bend, a reversal or a cubic control.
    if not source or s.kind != BezierKind.LINE:
        return False
    var last = len(source)-1
    var prev = source[last]
    if prev.kind != BezierKind.LINE:
        return False
    var a = prev.p0
    var b = prev.p3
    var c = s.p3
    if orientation_sign(a.x,a.y,b.x,b.y,c.x,c.y) != 0 or _dot(_sub(b,a),_sub(c,b)) <= 0:
        return False
    source[last] = _line(a,c)
    return True


def _shorten(s: BezierSegment, depth: Float64) raises -> BezierSegment:
    # Measure from p0 and reject a hidden reversal in the discarded part.
    var span = _sub(s.p3,s.p0)
    var distance = _length(span)
    if distance <= depth+1e-8:
        raise Error("Marker would consume a corner")
    if s.kind == BezierKind.LINE:
        return _line(_add(s.p0,span,depth/distance),s.p3)
    var lo = Float64(0)
    var hi = Float64(1)
    for _ in range(56):
        var mid = (lo+hi)/2
        if _length(_sub(s.at(mid),s.p0)) < depth:
            lo = mid
        else:
            hi = mid
    var parts = _subdivide(s,hi)
    var prefix = parts[0]
    var u = _sub(prefix.p1,s.p0)
    var v = _sub(prefix.p2,prefix.p1)
    var w = _sub(prefix.p3,prefix.p2)
    # Pairwise nonnegative control differences imply the squared radius
    # is nondecreasing throughout this prefix. Bisection found the first
    # crossing even if the remaining part of the curve bends back later.
    if (_dot(u,v) < 0 or _dot(u,w) < 0 or _dot(v,w) < 0 or
            abs(_length(_sub(prefix.p3,s.p0))-depth) > 1e-7):
        raise Error("Marker crosses a turn")
    return parts[1]


def shorten_shaft(mut source: List[BezierSegment], width: Float64, markers: Markers) raises:
    if markers.start.active() and not markers.start.extend:
        source[0] = _shorten(source[0],markers.start.depth(width))
    if markers.end.active() and not markers.end.extend:
        var last = len(source)-1
        source[last] = _reverse(_shorten(_reverse(source[last]),markers.end.depth(width)))


@fieldwise_init
struct _Frame(ImplicitlyCopyable):
    var base: InkVertex
    var axis: InkVertex

    def at(self, along: Float64, across: Float64) -> InkVertex:
        return InkVertex(self.base.x+along*self.axis.x+across*self.axis.y,
                         self.base.y+along*self.axis.y-across*self.axis.x,0)


def marker_cap(mut edges: List[BezierSegment], head: Marker, width: Float64,
               original: InkVertex, base: InkVertex, a: InkVertex, b: InkVertex) raises:
    var size = width*Float64(head.percent)/100
    var depth = head.depth(width)
    var tangent = InkVertex((base.y-a.y)*2/width,(a.x-base.x)*2/width,0)
    var axis = tangent
    var tip = original
    if head.extend:
        tip = _add(base,tangent,depth)
    else:
        var chord = _sub(original,base)
        var d = _length(chord)
        if d <= 0 or abs(d-depth) > 1e-7:
            raise Error("Marker position is not representable")
        axis = InkVertex(chord.x/d,chord.y/d,0)
        if _dot(tangent,axis) < 0.9:
            raise Error("Marker would fold across the stroke")
    var f = _Frame(base,axis)
    if head.kind == MarkerKind.CIRCLE:
        var center = f.at(depth-1.5*size,0)
        var near = f.at(width/2,width/2)
        var far = f.at(width/2,-width/2)
        edges.append(_line(a,near))
        _round(edges,center,near,tip)
        _round(edges,center,tip,far)
        edges.append(_line(far,b))
        return
    var reach = Float64(0)
    var half = 1.75*size
    if head.kind == MarkerKind.SWEPT:
        reach = -size
    elif head.kind == MarkerKind.DIAMOND:
        reach = 1.25*size
        half = 1.5*size
    var near = f.at(reach,half)
    var far = f.at(reach,-half)
    edges.append(_line(a,near))
    if head.kind == MarkerKind.BAR:
        var top = f.at(depth,half)
        var bottom = f.at(depth,-half)
        edges.append(_line(near,top))
        edges.append(_line(top,bottom))
        edges.append(_line(bottom,far))
    else:
        edges.append(_line(near,tip))
        edges.append(_line(tip,far))
    edges.append(_line(far,b))
