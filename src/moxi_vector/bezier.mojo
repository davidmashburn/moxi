"""Sparse editable cubic author geometry, independent of Studio and devices.

Absolute handles survive line/cubic switches, serialization and flattening.
Use mutation methods: direct writes to underscored storage, closed or revision
invalidate cursor guarantees. Flattening is a derived, uniform-width cache;
author geometry never changes to satisfy an output tolerance or resource cap.
"""
from std.collections import List
from std.math import isfinite, sqrt
from std.memory import bitcast
from .ink import InkVertex
from .visibility import InkBounds
from .predicates import orientation_sign
from .gradient import Gradient
from .svg_ink import _paint
from .svg_stream import SvgByteSink, SvgStream, SvgStreamState

comptime BEZIER_MAX_KNOTS = 65536
comptime BEZIER_MAX_POINTS = 600000
comptime BEZIER_MAX_WORK = 2000000
comptime BEZIER_MAX_DEPTH = 30
comptime BEZIER_MAX_FRAME_BYTES = 4*1024*1024
comptime _BEZIER_MAGIC: UInt64 = 0x31305A4542584F4D
comptime _FNV_OFFSET: UInt64 = 14695981039346656037
comptime _FNV_PRIME: UInt64 = 1099511628211


struct BezierKind(ImplicitlyCopyable, Equatable):
    var value: Int32

    def __init__(out self, value: Int):
        self.value = Int32(value if 0 <= value <= 1 else -1)

    comptime LINE = Self(0)
    comptime CUBIC = Self(1)


struct BezierKnot(ImplicitlyCopyable, Equatable):
    var x: Float64
    var y: Float64
    var in_x: Float64
    var in_y: Float64
    var out_x: Float64
    var out_y: Float64
    var outgoing: BezierKind
    # Length of the loop ending here. Single contours leave this zero.
    # Shares the original eight-byte kind word.
    var loop: Int32

    def __init__(out self, x: Float64, y: Float64, in_x: Float64,
                 in_y: Float64, out_x: Float64, out_y: Float64,
                 outgoing: BezierKind = BezierKind.LINE, loop: Int32 = 0):
        self.x = x
        self.y = y
        self.in_x = in_x
        self.in_y = in_y
        self.out_x = out_x
        self.out_y = out_y
        self.outgoing = outgoing
        self.loop = loop

    @staticmethod
    def anchor(x: Float64, y: Float64) -> Self:
        return Self(x,y,x,y,x,y)

    def valid(self) -> Bool:
        return (_coord(self.x) and _coord(self.y) and _coord(self.in_x)
                and _coord(self.in_y) and _coord(self.out_x)
                and _coord(self.out_y) and (self.outgoing == BezierKind.LINE
                                          or self.outgoing == BezierKind.CUBIC))


def _coord(value: Float64) -> Bool:
    return isfinite(value) and abs(value) <= 1e12


@fieldwise_init
struct BezierSegment(ImplicitlyCopyable):
    var p0: InkVertex
    var p1: InkVertex
    var p2: InkVertex
    var p3: InkVertex
    var kind: BezierKind

    def at(self, t: Float64) -> InkVertex:
        if t == 0:
            return self.p0
        if t == 1:
            return self.p3
        if self.kind == BezierKind.LINE:
            return _mix(self.p0,self.p3,t)
        var a = _mix(self.p0,self.p1,t)
        var b = _mix(self.p1,self.p2,t)
        var c = _mix(self.p2,self.p3,t)
        return _mix(_mix(a,b,t),_mix(b,c,t),t)


def _mix(a: InkVertex, b: InkVertex, t: Float64) -> InkVertex:
    return InkVertex(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,0)


@fieldwise_init
struct BezierSplit(ImplicitlyCopyable):
    var inserted: Int
    var left: BezierKnot
    var right: BezierKnot
    var closing: Bool
    var count: Int
    var revision: UInt64
    var owner: Int


struct BezierPath(Movable):
    var _knots: List[BezierKnot]
    var closed: Bool
    var even_odd: Bool
    var revision: UInt64
    var max_knots: Int

    def __init__(out self, max_knots: Int = BEZIER_MAX_KNOTS):
        self._knots = List[BezierKnot]()
        self.closed = False
        self.even_odd = False
        self.revision = 0
        self.max_knots = max(1,min(BEZIER_MAX_KNOTS,max_knots))

    def count(self) -> Int:
        return len(self._knots)

    def knot(self, index: Int) raises -> BezierKnot:
        if index < 0 or index >= self.count():
            raise Error("Bezier knot index")
        return self._knots[index]

    def set_knot(mut self, index: Int, var knot: BezierKnot) raises:
        if index < 0 or index >= self.count() or not knot.valid():
            raise Error("Invalid Bezier knot edit")
        knot.loop = self._knots[index].loop
        self._knots[index] = knot
        self.revision += 1

    def set_closed(mut self, closed: Bool):
        if self.closed != closed:
            self.closed = closed
            self.revision += 1

    def append_knot(mut self, knot: BezierKnot) raises:
        if self.count() >= min(self.max_knots,BEZIER_MAX_KNOTS) or not knot.valid():
            raise Error("Invalid or oversized Bezier path")
        self._knots.append(knot)
        self.revision += 1

    def append_line(mut self, x: Float64, y: Float64) raises:
        var knot = BezierKnot.anchor(x,y)
        if self.closed or not knot.valid() or self.count() >= min(self.max_knots,BEZIER_MAX_KNOTS):
            raise Error("Invalid Bezier line append")
        if self.count() > 0:
            self._knots[self.count()-1].outgoing = BezierKind.LINE
        self.append_knot(knot)

    def append_cubic(mut self, c1x: Float64, c1y: Float64, c2x: Float64,
                     c2y: Float64, x: Float64, y: Float64) raises:
        var knot = BezierKnot(x,y,c2x,c2y,x,y)
        if (self.closed or self.count() == 0 or self.count() >= min(self.max_knots,BEZIER_MAX_KNOTS)
                or not knot.valid() or not _coord(c1x) or not _coord(c1y)):
            raise Error("Invalid Bezier cubic append")
        var last = self.count()-1
        self._knots[last].out_x = c1x
        self._knots[last].out_y = c1y
        self._knots[last].outgoing = BezierKind.CUBIC
        self.append_knot(knot)

    def compound(self) -> Bool:
        return self.count() > 0 and self._knots[self.count()-1].loop != 0

    def close_loop(mut self, start: Int) raises:
        """Mark every boundary, including the final one, in a compound."""
        var n = self.count()
        if not 0 <= start <= n-2 or (start > 0 and not self._knots[start-1].loop):
            raise Error("Invalid subpath boundary")
        self._knots[n-1].loop = Int32(n-start)
        self.revision += 1

    def validate_loops(self) raises:
        var start = 0
        for i in range(self.count()):
            var n = Int(self._knots[i].loop)
            if n:
                if not self.closed or n != i+1-start or n < 2:
                    raise Error("Invalid closed subpath")
                start = i+1
        if start and (start != self.count() or Int(self._knots[start-1].loop) == start):
            raise Error("Incomplete or redundant compound path")

    def contour(self, start: Int) raises -> Self:
        if (not self.compound() or not 0 <= start < self.count()
                or (start > 0 and not self._knots[start-1].loop)):
            raise Error("Expected a closed subpath")
        var result = Self(self.max_knots)
        for i in range(start,self.count()):
            var k = self._knots[i]
            var end = k.loop
            k.loop = 0
            result.append_knot(k)
            if end:
                if Int(end) != result.count():
                    raise Error("Invalid subpath size")
                result.set_closed(True)
                result.even_odd = self.even_odd
                return result^
        raise Error("Unclosed subpath")

    def next_index(self, i: Int) -> Int:
        var size = Int(self._knots[i].loop)
        if 2 <= size <= i+1:
            return i+1-size
        return 0 if i+1 == self.count() else i+1

    def previous_index(self, i: Int) -> Int:
        var prev = i-1 if i else self.count()-1
        if self._knots[prev].loop:
            for j in range(i,self.count()):
                if self._knots[j].loop:
                    return j
        return prev

    def segment_count(self) -> Int:
        return self.count() if self.closed else max(0,self.count()-1)

    def uses_handle(self, knot: Int, incoming: Bool) -> Bool:
        """Only grips on incident cubic segments affect the painted contour."""
        if not 0 <= knot < self.count():
            return False
        var index = self.previous_index(knot) if incoming else knot
        return index < self.segment_count() and self._knots[index].outgoing == BezierKind.CUBIC

    def segment(self, index: Int) raises -> BezierSegment:
        if index < 0 or index >= self.segment_count():
            raise Error("Bezier segment index")
        return self._segment(index)

    def _segment(self, index: Int) -> BezierSegment:
        var a = self._knots[index]
        var b = self._knots[self.next_index(index)]
        return BezierSegment(InkVertex(a.x,a.y,0),InkVertex(a.out_x,a.out_y,0),
                             InkVertex(b.in_x,b.in_y,0),InkVertex(b.x,b.y,0),a.outgoing)

    def split(mut self, segment: Int, t: Float64) raises -> BezierSplit:
        """de Casteljau split; token can restore exact pre-split author bits.

        Floating subdivision preserves the mathematical curve to roundoff.
        Undo is only accepted for the same unchanged path after this split.
        """
        if (self.compound() or segment < 0 or segment >= self.segment_count() or not isfinite(t)
                or t <= 0 or t >= 1 or self.count() >= min(self.max_knots,BEZIER_MAX_KNOTS)):
            raise Error("Invalid Bezier split")
        var a = self._knots[segment]
        var right_index = (segment+1)%self.count()
        var b = self._knots[right_index]
        var token = BezierSplit(segment+1,a,b,right_index == 0,self.count(),0,0)
        var s = self._segment(segment)
        var middle: BezierKnot
        if s.kind == BezierKind.LINE:
            var p = s.at(t)
            middle = BezierKnot.anchor(p.x,p.y)
        else:
            var q0 = _mix(s.p0,s.p1,t)
            var q1 = _mix(s.p1,s.p2,t)
            var q2 = _mix(s.p2,s.p3,t)
            var r0 = _mix(q0,q1,t)
            var r1 = _mix(q1,q2,t)
            var p = _mix(r0,r1,t)
            a.out_x = q0.x
            a.out_y = q0.y
            b.in_x = q2.x
            b.in_y = q2.y
            middle = BezierKnot(p.x,p.y,r0.x,r0.y,r1.x,r1.y,BezierKind.CUBIC)
        if right_index == segment:
            a.in_x = b.in_x
            a.in_y = b.in_y
            self._knots[segment] = a
        else:
            self._knots[segment] = a
            self._knots[right_index] = b
        self._knots.append(middle)
        for i in range(self.count()-1,segment+1,-1):
            self._knots[i] = self._knots[i-1]
        self._knots[segment+1] = middle
        self.revision += 1
        token.revision = self.revision
        token.owner = Int(self._knots.unsafe_ptr())
        return token

    def undo_split(mut self, token: BezierSplit) -> Bool:
        if (self.revision != token.revision or self.count() != token.count+1
                or Int(self._knots.unsafe_ptr()) != token.owner
                or token.inserted < 1 or token.inserted >= self.count()):
            return False
        for i in range(token.inserted,self.count()-1):
            self._knots[i] = self._knots[i+1]
        _ = self._knots.pop()
        self._knots[token.inserted-1] = token.left
        self._knots[0 if token.closing else token.inserted] = token.right
        self.revision += 1
        return True

    def delete_knot(mut self, index: Int, preserve_shape: Bool = True) -> Bool:
        """Default accepts only an interior, between-neighbor collinear line.

        A general cubic merge cannot preserve shape; use undo_split for an
        untouched split, or opt into an explicit shape-changing deletion.
        """
        var n = self.count()
        if self.compound() or index < 0 or index >= n:
            return False
        if preserve_shape:
            if n < 3 or (not self.closed and (index == 0 or index == n-1)):
                return False
            var a = self._knots[(index+n-1)%n]
            var b = self._knots[index]
            var c = self._knots[(index+1)%n]
            if (a.outgoing != BezierKind.LINE or b.outgoing != BezierKind.LINE
                    or orientation_sign(a.x,a.y,b.x,b.y,c.x,c.y) != 0
                    or b.x < min(a.x,c.x) or b.x > max(a.x,c.x)
                    or b.y < min(a.y,c.y) or b.y > max(a.y,c.y)):
                return False
        for i in range(index,n-1):
            self._knots[i] = self._knots[i+1]
        _ = self._knots.pop()
        self.revision += 1
        return True


def _norm(x: Float64, y: Float64) -> Float64:
    var scale = max(abs(x),abs(y))
    if scale == 0:
        return 0
    return scale*sqrt((x/scale)*(x/scale)+(y/scale)*(y/scale))


def _distance(p: InkVertex, a: InkVertex, b: InkVertex) -> Float64:
    var dx = b.x-a.x
    var dy = b.y-a.y
    var length = _norm(dx,dy)
    if length == 0:
        return _norm(p.x-a.x,p.y-a.y)
    dx /= length
    dy /= length
    var t = min(length,max(0.0,(p.x-a.x)*dx+(p.y-a.y)*dy))
    return _norm((p.x-a.x)-t*dx,(p.y-a.y)-t*dy)


def _guard(s: BezierSegment) -> Float64:
    if s.kind == BezierKind.LINE:
        return 16e-15*max(1.0,max(max(abs(s.p0.x),abs(s.p0.y)),max(abs(s.p3.x),abs(s.p3.y))))
    return 16e-15*max(1.0,max(max(abs(s.p0.x),abs(s.p0.y)),
             max(max(abs(s.p1.x),abs(s.p1.y)),
             max(max(abs(s.p2.x),abs(s.p2.y)),max(abs(s.p3.x),abs(s.p3.y))))))


def _flatness(s: BezierSegment) -> Float64:
    if s.kind == BezierKind.LINE:
        return 0
    # Distance to the finite chord, not its supporting line: catches retraces,
    # cusps, a zero-length chord, and collinear overshooting control polygons.
    if (orientation_sign(s.p0.x,s.p0.y,s.p3.x,s.p3.y,s.p1.x,s.p1.y) == 0
            and orientation_sign(s.p0.x,s.p0.y,s.p3.x,s.p3.y,s.p2.x,s.p2.y) == 0
            and min(s.p0.x,s.p3.x) <= min(s.p1.x,s.p2.x)
            and max(s.p1.x,s.p2.x) <= max(s.p0.x,s.p3.x)
            and min(s.p0.y,s.p3.y) <= min(s.p1.y,s.p2.y)
            and max(s.p1.y,s.p2.y) <= max(s.p0.y,s.p3.y)):
        return 0
    return max(_distance(s.p1,s.p0,s.p3),_distance(s.p2,s.p0,s.p3))+_guard(s)


@fieldwise_init
struct _BezierNode(ImplicitlyCopyable):
    var segment: BezierSegment
    var depth: Int
    var roundoff: Float64


def _halves(s: BezierSegment) -> Tuple[BezierSegment,BezierSegment]:
    return _subdivide(s,0.5)


def _extreme(a: Float64, b: Float64, c: Float64, d: Float64) -> Float64:
    # One change in derivative sign. Include the turning point as a
    # vertex so an axis-aligned tangent can meet the actual extremum.
    var u = b-a
    var v = c-b
    var w = d-c
    if u*w >= 0:
        return 0
    var lo: Float64 = 0
    var hi: Float64 = 1
    for _ in range(54):
        var t = (lo+hi)/2
        var r = (1-t)*((1-t)*u+t*v)+t*((1-t)*v+t*w)
        if not r:
            return t
        if (r < 0) == (u < 0):
            lo = t
        else:
            hi = t
    return (lo+hi)/2


def _subdivide(s: BezierSegment, t: Float64) -> Tuple[BezierSegment,BezierSegment]:
    """de Casteljau on cubic controls. Lines need handles at the thirds."""
    var a = _mix(s.p0,s.p1,t)
    var b = _mix(s.p1,s.p2,t)
    var c = _mix(s.p2,s.p3,t)
    var d = _mix(a,b,t)
    var e = _mix(b,c,t)
    var p = _mix(d,e,t)
    return (BezierSegment(s.p0,a,d,p,s.kind),BezierSegment(p,e,c,s.p3,s.kind))


@fieldwise_init
struct PathLocation(ImplicitlyCopyable):
    var segment: Int
    var t: Float64

    @staticmethod
    def missed() -> Self:
        return Self(-1,0.5)


@fieldwise_init
struct _Interval(ImplicitlyCopyable):
    var curve: BezierSegment
    var start: Float64
    var stop: Float64


def locate_segment(path: BezierPath, x: Float64, y: Float64, radius: Float64,
                   tolerance: Float64, budget: Int = 16384,
                   include_ends: Bool = False) -> PathLocation:
    """Closest visible edge within radius, in author coordinates.

    Bisect where the cubic differs from its *parameterized* chord. A straight
    cubic with both controls at its start has x proportional to t cubed, so
    geometric flatness alone would put the new knot at the wrong position.
    Return no candidate on budget exhaustion, never a partially searched hit.
    """
    var best = PathLocation.missed()
    if not (tolerance > 0 and tolerance <= radius and isfinite(radius) and isfinite(x) and isfinite(y)):
        return best
    var limit = radius*radius
    var stack = List[_Interval](capacity=BEZIER_MAX_DEPTH+1)
    var work = 0
    for i in range(path.segment_count()):
        var original = path._segment(i)
        stack.append(_Interval(original,0,1))
        while len(stack):
            if work >= budget:
                return PathLocation.missed()
            work += 1
            var node = stack.pop()
            var s = node.curve
            var dx = s.p3.x-s.p0.x
            var dy = s.p3.y-s.p0.y
            if s.kind == BezierKind.CUBIC:
                # The control hull encloses every point on this subcurve.
                var gap_x = max(0.0,min(s.p0.x,s.p1.x,s.p2.x,s.p3.x)-x,
                                x-max(s.p0.x,s.p1.x,s.p2.x,s.p3.x))
                var gap_y = max(0.0,min(s.p0.y,s.p1.y,s.p2.y,s.p3.y)-y,
                                y-max(s.p0.y,s.p1.y,s.p2.y,s.p3.y))
                if gap_x*gap_x+gap_y*gap_y > limit:
                    continue
                var error = max(abs((s.p1.x-s.p0.x)-dx/3),abs((s.p1.y-s.p0.y)-dy/3),
                                abs((s.p3.x-s.p2.x)-dx/3),abs((s.p3.y-s.p2.y)-dy/3))
                if error > tolerance:
                    if node.stop-node.start <= 1.0/Float64(1 << BEZIER_MAX_DEPTH):
                        return PathLocation.missed()
                    var halves = _halves(s)
                    var mid = (node.start+node.stop)/2
                    stack.append(_Interval(halves[1],mid,node.stop))
                    stack.append(_Interval(halves[0],node.start,mid))
                    continue
            var length2 = dx*dx+dy*dy
            if length2 == 0:
                continue
            var u = min(1.0,max(0.0,((x-s.p0.x)*dx+(y-s.p0.y)*dy)/length2))
            var t = node.start+(node.stop-node.start)*u
            var p = original.at(t)
            var distance = (p.x-x)**2+(p.y-y)**2
            if (include_ends or 0.0 < t < 1.0) and distance < limit:
                best = PathLocation(i,t)
                limit = distance
    return best


def axis_roots(p0: Float64, p1: Float64, p2: Float64, p3: Float64,
               conservative: Bool = False) -> Tuple[SIMD[DType.float64,2],Int]:
    """Stationary parameters. Negative count requests conservative hull bounds."""
    var d0 = p1-p0
    var d1 = p2-p1
    var d2 = p3-p2
    var a = d0-2*d1+d2
    var b = 2*(d1-d0)
    var c = d0
    var roots = SIMD[DType.float64,2](0)
    var count = 0
    if a == 0:
        if b != 0:
            roots[0] = -c/b
            count = 1
    else:
        var discriminant = b*b-4*a*c
        var uncertainty = 32e-15*(abs(b*b)+abs(4*a*c))
        if conservative and abs(discriminant) <= uncertainty:
            # A cancellation-sensitive repeated root: conservative hull.
            return (roots,-1)
        if discriminant > 0:
            var root = sqrt(discriminant)
            var q = -0.5*(b+(root if b >= 0 else -root))
            roots[0] = q/a
            count = 1
            if q != 0:
                roots[1] = c/q
                count = 2
    return roots,count


def _axis_bounds(p0: Float64, p1: Float64, p2: Float64,
                 p3: Float64, conservative: Bool = True) -> Tuple[Float64,Float64]:
    var lo = min(p0,p3)
    var hi = max(p0,p3)
    var roots,count = axis_roots(p0,p1,p2,p3,conservative)
    if count < 0:
        return (min(lo,min(p1,p2)),max(hi,max(p1,p2)))
    for i in range(count):
        var t = roots[i]
        if t > 0 and t < 1:
            var a0 = p0+(p1-p0)*t
            var a1 = p1+(p2-p1)*t
            var a2 = p2+(p3-p2)*t
            var b0 = a0+(a1-a0)*t
            var b1 = a1+(a2-a1)*t
            var value = b0+(b1-b0)*t
            lo = min(lo,value)
            hi = max(hi,value)
    return (lo,hi)


def bezier_geometry_bounds(path: BezierPath) raises -> InkBounds:
    """Unpadded extrema for relative paint coordinates. Never use for culling."""
    var first = path.knot(0)
    var bounds = InkBounds(first.x,first.y,first.x,first.y)
    for i in range(path.segment_count()):
        var s = path._segment(i)
        if s.kind == BezierKind.CUBIC:
            var x = _axis_bounds(s.p0.x,s.p1.x,s.p2.x,s.p3.x,False)
            var y = _axis_bounds(s.p0.y,s.p1.y,s.p2.y,s.p3.y,False)
            bounds = bounds.union(InkBounds(x[0],y[0],x[1],y[1]))
        else:
            bounds = bounds.union(InkBounds(s.p3.x,s.p3.y,s.p3.x,s.p3.y))
    return bounds


def bezier_bounds(path: BezierPath, width: Float64 = 0) raises -> InkBounds:
    """Derivative extrema, outward numeric guard, round stroke expansion.

    Usually tight to Float64 roundoff. Cancellation-sensitive derivative roots
    use the control hull instead of risking an under-bound. O(knots), no heap.
    """
    if not isfinite(width) or width < 0 or width > 1e6:
        raise Error("Invalid Bezier bounds width")
    if path.count() == 0:
        return InkBounds.empty()
    var first = path._knots[0]
    var bounds = InkBounds(first.x,first.y,first.x,first.y)
    for i in range(path.segment_count()):
        var s = path._segment(i)
        var bx = (min(s.p0.x,s.p3.x),max(s.p0.x,s.p3.x))
        var by = (min(s.p0.y,s.p3.y),max(s.p0.y,s.p3.y))
        if s.kind == BezierKind.CUBIC:
            bx = _axis_bounds(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
            by = _axis_bounds(s.p0.y,s.p1.y,s.p2.y,s.p3.y)
        var guard = _guard(s)+width/2
        bounds = bounds.union(InkBounds(bx[0]-guard,by[0]-guard,bx[1]+guard,by[1]+guard))
    if path.segment_count() == 0:
        var guard = 16e-15*max(1.0,max(abs(first.x),abs(first.y)))+width/2
        bounds = InkBounds(first.x-guard,first.y-guard,first.x+guard,first.y+guard)
    return bounds


struct BezierFlattenCursor(Movable):
    var _points: List[InkVertex]
    var _stack: List[_BezierNode]
    var _revision: UInt64
    var _owner: Int
    var _count: Int
    var _closed: Bool
    var _segment: Int
    var tolerance: Float64
    var width: Float64
    var max_points: Int
    var max_depth: Int
    var max_work: Int
    var work: Int
    var last_work: Int
    var max_error: Float64
    var done: Bool
    var failed: Bool

    def __init__(out self, path: BezierPath, error_px: Float64 = 0.25,
                 zoom: Float64 = 1, width: Float64 = 1,
                 max_points: Int = BEZIER_MAX_POINTS,
                 max_depth: Int = 24, max_work: Int = BEZIER_MAX_WORK) raises:
        if (not isfinite(error_px) or error_px < 0 or not isfinite(zoom)
                or zoom < 1e-6 or zoom > 1e6 or not isfinite(width)
                or width < 0 or width > 1e6 or max_points < 1
                or max_points > BEZIER_MAX_POINTS or max_depth < 0
                or max_depth > BEZIER_MAX_DEPTH or max_work < 1
                or max_work > BEZIER_MAX_WORK):
            raise Error("Invalid Bezier flatten limits")
        if path.compound():
            raise Error("Flatten compound contours separately")
        self._points = List[InkVertex]()
        self._stack = List[_BezierNode](capacity=max_depth+1)
        self._revision = path.revision
        self._owner = Int(path._knots.unsafe_ptr())
        self._count = path.count()
        self._closed = path.closed
        self._segment = 0
        self.tolerance = error_px/zoom
        self.width = width
        self.max_points = max_points
        self.max_depth = max_depth
        self.max_work = max_work
        self.work = 0
        self.last_work = 0
        self.max_error = 0
        self.done = path.count() == 0
        self.failed = False
        if path.count() > 0:
            var p = path._knots[0]
            self._points.append(InkVertex(p.x,p.y,width))

    def point_count(self) -> Int:
        return len(self._points)

    def advance(mut self, path: BezierPath, max_work: Int = 512, stop_at_knot: Bool = False) raises -> Bool:
        if (self.failed or max_work < 1 or max_work > 4096
                or path.revision != self._revision or path.count() != self._count
                or path.closed != self._closed or Int(path._knots.unsafe_ptr()) != self._owner):
            self.failed = True
            raise Error("Invalid or changed Bezier flatten source")
        self.last_work = 0
        if self.done:
            return True
        try:
            while self.last_work < max_work:
                if len(self._stack) == 0:
                    if self._segment == path.segment_count():
                        self.done = True
                        return True
                    self._stack.append(_BezierNode(path._segment(self._segment),0,0))
                    self._segment += 1
                if self.work == self.max_work:
                    raise Error("Bezier flatten work cap")
                var node = self._stack.pop()
                self.work += 1
                self.last_work += 1
                var error = _flatness(node.segment)+node.roundoff
                if error <= self.tolerance:
                    if len(self._points) == self.max_points:
                        raise Error("Bezier flatten point cap")
                    var p = node.segment.p3
                    self._points.append(InkVertex(p.x,p.y,self.width))
                    self.max_error = max(self.max_error,error)
                    # A path follower can now attach the original segment's
                    # endpoint tangents to the exact samples it produced.
                    if stop_at_knot and not len(self._stack):
                        self.done = self._segment == path.segment_count()
                        return self.done
                else:
                    if node.depth == self.max_depth:
                        raise Error("Bezier flatten depth or numeric precision cap")
                    var halves = _halves(node.segment)
                    var roundoff = node.roundoff+_guard(node.segment)
                    self._stack.append(_BezierNode(halves[1],node.depth+1,roundoff))
                    self._stack.append(_BezierNode(halves[0],node.depth+1,roundoff))
            return False
        except error:
            self.failed = True
            raise error

    def take(mut self) raises -> List[InkVertex]:
        if not self.done or self.failed:
            raise Error("Bezier flatten is incomplete")
        self.failed = True
        var result = self._points^
        self._points = List[InkVertex]()
        return result^


def flatten_bezier(path: BezierPath, error_px: Float64 = 0.25,
                   zoom: Float64 = 1, width: Float64 = 1,
                   max_points: Int = BEZIER_MAX_POINTS) raises -> List[InkVertex]:
    var cursor = BezierFlattenCursor(path,error_px,zoom,width,max_points)
    while not cursor.advance(path):
        pass
    return cursor.take()


@fieldwise_init
struct BezierHitState(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime PENDING = Self(0)
    comptime MISS = Self(1)
    comptime HIT = Self(2)
    comptime UNRESOLVED = Self(3)


def _on(p: InkVertex, a: InkVertex, b: InkVertex) -> Bool:
    return (min(a.x,b.x) <= p.x <= max(a.x,b.x)
            and min(a.y,b.y) <= p.y <= max(a.y,b.y)
            and orientation_sign(a.x,a.y,b.x,b.y,p.x,p.y) == 0)


def _winding(a: InkVertex, b: InkVertex, p: InkVertex) -> Int:
    if a.y <= p.y < b.y and orientation_sign(a.x,a.y,b.x,b.y,p.x,p.y) > 0:
        return 1
    if b.y <= p.y < a.y and orientation_sign(a.x,a.y,b.x,b.y,p.x,p.y) < 0:
        return -1
    return 0


struct _BezierArea(ImplicitlyCopyable):
    var first: InkVertex
    var second: InkVertex
    var have_second: Bool
    var area: Bool

    def __init__(out self):
        self.first = InkVertex(0,0,0)
        self.second = self.first
        self.have_second = False
        self.area = False

    def point(mut self, p: InkVertex):
        if self.area:
            return
        if not self.have_second:
            if p.x != self.first.x or p.y != self.first.y:
                self.second = p
                self.have_second = True
        elif orientation_sign(self.first.x,self.first.y,self.second.x,self.second.y,p.x,p.y) != 0:
            self.area = True

    def segment(mut self, s: BezierSegment):
        self.point(s.p0)
        self.point(s.p3)
        if s.kind == BezierKind.CUBIC:
            self.point(s.p1)
            self.point(s.p2)


def bezier_fill_valid(path: BezierPath) -> Bool:
    """At least three noncollinear points in the active control polygon.

    One closed cubic knot can enclose area. Unused handles have no effect.
    As with freehand fill_valid, cancelling noncollinear retraces are allowed;
    their traced boundary remains pickable even if all interiors cancel.
    """
    if path.count() == 0:
        return False
    var area = _BezierArea()
    area.first = InkVertex(path._knots[0].x,path._knots[0].y,0)
    for i in range(path.segment_count()):
        area.segment(path._segment(i))
        if area.area:
            return True
    return False


struct BezierHitCursor(Movable):
    """Bounded direct queries against author curves, without a flatten cache.

    radius is stroke half-width PLUS pick padding, in local coordinates. For
    nonzero fills set filled=True and radius=0; open fills close implicitly.
    HIT/MISS use control-hull/chord interval certificates with roundoff guards.
    Exact/near cubic tangency or a hard depth/work cap yields UNRESOLVED, never
    an invented exact Boolean result. Endpoints and line boundaries are exact
    predicate cases. Translated marks subtract their offset from the query.
    """
    var _stack: List[_BezierNode]
    var _revision: UInt64
    var _owner: Int
    var _count: Int
    var _closed: Bool
    var _segment: Int
    var _segments: Int
    var _query: InkVertex
    var _radius: Float64
    var _filled: Bool
    var _even_odd: Bool
    var _area: _BezierArea
    var _area_roots: Int
    var _boundary: Bool
    var _uncertain: Bool
    var _failed: Bool
    var _max_depth: Int
    var _max_work: Int
    var winding: Int
    var work: Int
    var last_work: Int
    var done: Bool
    var result: BezierHitState

    def __init__(out self, path: BezierPath, x: Float64, y: Float64,
                 radius: Float64 = 0, filled: Bool = False,
                 max_depth: Int = 24, max_work: Int = BEZIER_MAX_WORK) raises:
        if (not _coord(x) or not _coord(y) or not isfinite(radius)
                or radius < 0 or radius > 1e6 or (filled and radius != 0)
                or max_depth < 0 or max_depth > BEZIER_MAX_DEPTH
                or max_work < 1 or max_work > BEZIER_MAX_WORK):
            raise Error("Invalid Bezier query limits")
        self._stack = List[_BezierNode](capacity=max_depth+1)
        self._revision = path.revision
        self._owner = Int(path._knots.unsafe_ptr())
        self._count = path.count()
        self._closed = path.closed
        self._segment = 0
        self._segments = path.segment_count()
        if filled and not path.closed and path.count() > 1:
            self._segments += 1
        elif not filled and path.count() == 1:
            self._segments = max(1,self._segments)
        self._query = InkVertex(x,y,0)
        self._radius = radius
        self._filled = filled
        self._even_odd = path.even_odd
        self._area = _BezierArea()
        self._area_roots = 0
        if path.count() > 0:
            self._area.first = InkVertex(path._knots[0].x,path._knots[0].y,0)
        self._boundary = False
        self._uncertain = False
        self._failed = False
        self._max_depth = max_depth
        self._max_work = max_work
        self.winding = 0
        self.work = 0
        self.last_work = 0
        self.done = False
        self.result = BezierHitState.PENDING

    def _finish(mut self):
        self.done = True
        if (self._filled and not self._area.area
                and self._area_roots == self._segments):
            self.result = BezierHitState.MISS
        elif self._uncertain:
            self.result = BezierHitState.UNRESOLVED
        elif self._filled and (self._boundary or (self.winding%2 != 0 if self._even_odd else self.winding != 0)):
            self.result = BezierHitState.HIT
        else:
            self.result = BezierHitState.MISS

    def _touch(mut self):
        if self._filled:
            self._boundary = True
            if not self._area.area:
                return
        self.result = BezierHitState.HIT
        self.done = True

    def advance(mut self, path: BezierPath, max_work: Int = 512) raises -> Bool:
        if (self._failed or max_work < 1 or max_work > 4096
                or path.revision != self._revision or path.count() != self._count
                or path.closed != self._closed or Int(path._knots.unsafe_ptr()) != self._owner):
            self._failed = True
            raise Error("Invalid or changed Bezier query source")
        self.last_work = 0
        if self.done:
            return True
        var q = self._query
        var numeric = 16e-15*max(1.0,max(self._radius,max(abs(q.x),abs(q.y))))
        while self.last_work < max_work:
            if len(self._stack) == 0:
                if self._segment == self._segments:
                    self._finish()
                    return True
                var s: BezierSegment
                if self._segment < path.segment_count():
                    s = path._segment(self._segment)
                else:
                    var a = path._knots[path.count()-1]
                    var b = path._knots[0]
                    s = BezierSegment(InkVertex(a.x,a.y,0),InkVertex(a.x,a.y,0),
                                      InkVertex(b.x,b.y,0),InkVertex(b.x,b.y,0),BezierKind.LINE)
                self._segment += 1
                self._stack.append(_BezierNode(s,0,0))
            if self.work == self._max_work:
                self._uncertain = True
                self._finish()
                return True
            var node = self._stack.pop()
            var s = node.segment
            self.work += 1
            self.last_work += 1
            if self._filled and node.depth == 0:
                self._area.segment(s)
                self._area_roots += 1
                if self._boundary and self._area.area:
                    self._touch()
                    return True
            if node.depth == 0 and ((q.x == s.p0.x and q.y == s.p0.y)
                                   or (q.x == s.p3.x and q.y == s.p3.y)):
                self._touch()
                if self.done:
                    return True
                continue
            if s.kind == BezierKind.LINE:
                if _on(q,s.p0,s.p3):
                    self._touch()
                elif self._filled:
                    self.winding += _winding(s.p0,s.p3,q)
                else:
                    var d = _distance(q,s.p0,s.p3)
                    var guard = numeric+_guard(s)
                    if d+guard <= self._radius:
                        self._touch()
                    elif d-guard <= self._radius:
                        self._uncertain = True
                if self.done:
                    return True
                continue
            var min_x = min(min(s.p0.x,s.p1.x),min(s.p2.x,s.p3.x))-node.roundoff
            var max_x = max(max(s.p0.x,s.p1.x),max(s.p2.x,s.p3.x))+node.roundoff
            var min_y = min(min(s.p0.y,s.p1.y),min(s.p2.y,s.p3.y))-node.roundoff
            var max_y = max(max(s.p0.y,s.p1.y),max(s.p2.y,s.p3.y))+node.roundoff
            if self._filled:
                if q.y < min_y or q.y > max_y or q.x > max_x:
                    continue
                if q.x < min_x:
                    self.winding += _winding(s.p0,s.p3,q)
                    continue
            else:
                var dx = max(0.0,max(min_x-q.x,q.x-max_x))
                var dy = max(0.0,max(min_y-q.y,q.y-max_y))
                if _norm(dx,dy) > self._radius+numeric+_guard(s):
                    continue
            var error = _flatness(s)+node.roundoff
            var d = _distance(q,s.p0,s.p3)
            var guard = numeric+_guard(s)
            if error == 0 and _on(q,s.p0,s.p3):
                self._touch()
                if self.done:
                    return True
                continue
            if self._filled:
                if d > error+guard:
                    self.winding += _winding(s.p0,s.p3,q)
                    continue
            else:
                if d+error+guard <= self._radius:
                    self._touch()
                    return True
                if d-error-guard > self._radius:
                    continue
            if node.depth == self._max_depth:
                self._uncertain = True
                continue
            var halves = _halves(s)
            var roundoff = node.roundoff+_guard(s)
            self._stack.append(_BezierNode(halves[1],node.depth+1,roundoff))
            self._stack.append(_BezierNode(halves[0],node.depth+1,roundoff))
        return False


def bezier_hit(path: BezierPath, x: Float64, y: Float64, radius: Float64 = 0,
               filled: Bool = False) raises -> BezierHitState:
    var cursor = BezierHitCursor(path,x,y,radius,filled)
    while not cursor.advance(path):
        pass
    return cursor.result


def _bits_equal(a: Float64, b: Float64) -> Bool:
    return bitcast[DType.uint64](a) == bitcast[DType.uint64](b)


def _tag(knot: BezierKnot) -> UInt8:
    var tag = UInt8(knot.outgoing.value)
    if knot.loop:
        tag |= 8
    if not _bits_equal(knot.x,knot.in_x) or not _bits_equal(knot.y,knot.in_y):
        tag |= 2
    if not _bits_equal(knot.x,knot.out_x) or not _bits_equal(knot.y,knot.out_y):
        tag |= 4
    return tag


def bezier_frame_bytes(path: BezierPath) raises -> Int:
    path.validate_loops()
    var size = 32
    if path.count() > BEZIER_MAX_KNOTS:
        raise Error("Bezier frame knot cap")
    for knot in path._knots:
        if not knot.valid():
            raise Error("Invalid Bezier frame knot")
        var tag = _tag(knot)
        size += 17+(16 if tag & 2 else 0)+(16 if tag & 4 else 0)
    return size


def _put(mut data: List[UInt8], value: UInt64, count: Int):
    for i in range(count):
        data.append(UInt8((value >> UInt64(8*i)) & 255))


def _read(data: List[UInt8], offset: Int, count: Int) -> UInt64:
    var result: UInt64 = 0
    for i in range(count):
        result |= UInt64(data[offset+i]) << UInt64(8*i)
    return result


def _hash(data: List[UInt8], offset: Int, length: Int) -> UInt64:
    var result = _FNV_OFFSET
    for i in range(length):
        if i < 24 or i >= 32:
            result = (result ^ UInt64(data[offset+i]))*_FNV_PRIME
    return result


def encode_bezier(path: BezierPath, max_bytes: Int = BEZIER_MAX_FRAME_BYTES) raises -> List[UInt8]:
    var size = bezier_frame_bytes(path)
    if max_bytes < 32 or max_bytes > BEZIER_MAX_FRAME_BYTES or size > max_bytes:
        raise Error("Bezier frame byte cap")
    var data = List[UInt8](capacity=size)
    _put(data,_BEZIER_MAGIC,8)
    _put(data,1,2)
    _put(data,UInt64(path.closed) | (UInt64(path.even_odd) << 1),2)
    _put(data,UInt64(path.count()),4)
    _put(data,UInt64(size),4)
    _put(data,0,4)
    _put(data,0,8)
    for knot in path._knots:
        var tag = _tag(knot)
        data.append(tag)
        _put(data,bitcast[DType.uint64](knot.x),8)
        _put(data,bitcast[DType.uint64](knot.y),8)
        if tag & 2:
            _put(data,bitcast[DType.uint64](knot.in_x),8)
            _put(data,bitcast[DType.uint64](knot.in_y),8)
        if tag & 4:
            _put(data,bitcast[DType.uint64](knot.out_x),8)
            _put(data,bitcast[DType.uint64](knot.out_y),8)
    var checksum = _hash(data,0,size)
    for i in range(8):
        data[24+i] = UInt8((checksum >> UInt64(8*i)) & 255)
    return data^


def bezier_frame_length(data: List[UInt8], offset: Int = 0,
                        max_bytes: Int = BEZIER_MAX_FRAME_BYTES) raises -> Int:
    if (offset < 0 or offset > len(data) or len(data)-offset < 32
            or max_bytes < 32 or max_bytes > BEZIER_MAX_FRAME_BYTES):
        raise Error("Truncated Bezier frame header")
    if (_read(data,offset,8) != _BEZIER_MAGIC or _read(data,offset+8,2) != 1
            or _read(data,offset+10,2) > 3 or _read(data,offset+20,4) != 0):
        raise Error("Unsupported Bezier frame")
    var size = Int(_read(data,offset+16,4))
    var count = Int(_read(data,offset+12,4))
    if (count > BEZIER_MAX_KNOTS or size > max_bytes or size < 32+17*count
            or size > 32+49*count):
        raise Error("Oversized Bezier frame")
    return size


def _read_knot(data: List[UInt8], offset: Int) -> Tuple[BezierKnot,Int]:
    var tag = data[offset]
    var x = bitcast[DType.float64](_read(data,offset+1,8))
    var y = bitcast[DType.float64](_read(data,offset+9,8))
    var result = BezierKnot.anchor(x,y)
    result.outgoing = BezierKind(Int(tag & 1))
    var end = offset+17
    if tag & 2:
        result.in_x = bitcast[DType.float64](_read(data,end,8))
        result.in_y = bitcast[DType.float64](_read(data,end+8,8))
        end += 16
    if tag & 4:
        result.out_x = bitcast[DType.float64](_read(data,end,8))
        result.out_y = bitcast[DType.float64](_read(data,end+8,8))
        end += 16
    return (result,end)


def decode_bezier(data: List[UInt8], offset: Int = 0,
                  max_bytes: Int = BEZIER_MAX_FRAME_BYTES,
                  max_knots: Int = BEZIER_MAX_KNOTS) raises -> BezierPath:
    """Validate the whole bounded frame before allocating author knots.

    Trailing bytes belong to subsequent host journal frames; use frame_length.
    FNV checks accidental corruption, not hostile authenticated provenance.
    """
    var size = bezier_frame_length(data,offset,max_bytes)
    var count = Int(_read(data,offset+12,4))
    if (max_knots < 1 or max_knots > BEZIER_MAX_KNOTS or count > max_knots
            or size > len(data)-offset):
        raise Error("Truncated or oversized Bezier frame")
    var end = offset+size
    var position = offset+32
    for _ in range(count):
        if position >= end:
            raise Error("Truncated Bezier knot tag")
        var tag = data[position]
        var record = 17+(16 if tag & 2 else 0)+(16 if tag & 4 else 0)
        if tag > 15 or record > end-position:
            raise Error("Invalid Bezier knot tag or length")
        var knot = _read_knot(data,position)
        if not knot[0].valid():
            raise Error("Invalid Bezier frame coordinate")
        position = knot[1]
    if position != end or _hash(data,offset,size) != _read(data,offset+24,8):
        raise Error("Bezier frame checksum or length mismatch")
    var result = BezierPath(max_knots)
    result._knots.reserve(count)
    result.closed = (_read(data,offset+10,2) & 1) != 0
    result.even_odd = (_read(data,offset+10,2) & 2) != 0
    position = offset+32
    var start = 0
    for _ in range(count):
        var knot = _read_knot(data,position)
        result._knots.append(knot[0])
        if data[position] & 8:
            result.close_loop(start)
            start = result.count()
        position = knot[1]
    result.validate_loops()
    return result^


def _stop_opacity(alpha: UInt32) -> String:
    if alpha == 255:
        return String()
    return String(' stop-opacity="',Float64(alpha)/255,'"')


struct BezierSvgCursor(ImplicitlyCopyable):
    var _revision: UInt64
    var _owner: Int
    var _count: Int
    var _closed: Bool
    var _position: Int
    var _started: Bool
    var _failed: Bool
    var done: Bool
    var color: UInt32
    var width: Float64
    var filled: Bool
    var outline: UInt32
    var clipping: Bool
    var ramp: Gradient
    var offset_x: Float64
    var offset_y: Float64
    var last_segments: Int

    def __init__(out self, path: BezierPath, color: UInt32, width: Float64 = 1,
                 filled: Bool = False, offset_x: Float64 = 0,
                 offset_y: Float64 = 0, outline: UInt32 = 0,
                 ramp: Gradient = Gradient()) raises:
        if ramp != Gradient() and (not filled or not path.closed or not ramp.valid()):
            raise Error("Invalid gradient for SVG")
        self.ramp = ramp
        self.clipping = False
        if ((outline != 0 and (not filled or not path.closed or (outline & 255) == 0))
                or not isfinite(width) or width < 0 or width > 1e6
                or not _coord(offset_x) or not _coord(offset_y)):
            raise Error("Invalid Bezier SVG style")
        self._revision = path.revision
        self._owner = Int(path._knots.unsafe_ptr())
        self._count = path.count()
        self._closed = path.closed
        self._position = 0
        self._started = False
        self._failed = False
        self.done = False
        self.color = color
        self.width = width
        self.outline = outline
        self.filled = filled
        self.offset_x = offset_x
        self.offset_y = offset_y
        self.last_segments = 0

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S],
                                path: BezierPath, max_segments: Int = 256) raises -> Bool:
        if (self._failed or max_segments < 1 or max_segments > 4096
                or path.revision != self._revision or path.count() != self._count
                or path.closed != self._closed or Int(path._knots.unsafe_ptr()) != self._owner):
            self._failed = True
            stream.state = SvgStreamState.FAILED
            raise Error("Invalid or changed Bezier SVG source")
        self.last_segments = 0
        if self.done:
            return True
        try:
            if not self._started:
                if stream.state != SvgStreamState.OPEN:
                    raise Error("Bezier SVG page not open")
                self._started = True
                if self._count == 0:
                    self.done = True
                    return True
                stream.state = SvgStreamState.MARK
                if self.offset_x != 0 or self.offset_y != 0:
                    stream._emit(String('<g transform="translate(',stream._num(self.offset_x,True),' ',
                                        stream._num(self.offset_y,True),')">'))
                var opacity = String()
                if (self.color & 255) != 255:
                    opacity = String(' opacity="',Float64(self.color & 255)/255,'"')
                var fill = _paint(self.color)
                if self.ramp.end:
                    var r = self.ramp
                    if r.stops.fades and (self.color & 255) != 255:
                        opacity = String(' fill-opacity="',Float64(self.color & 255)/255,'"')
                    stream.gradients += 1
                    var name = String("moxiPaint",stream.gradients)
                    var tag = String("radialGradient" if r.radial else "linearGradient")
                    var geom: String
                    if r.radial:
                        # Keep transform coefficients within the ordinary SVG reader's
                        # limit. Power-of-two scaling preserves the exact binary axes.
                        var radius = 1.0
                        var size = max(max(abs(r.u-r.x),abs(r.v-r.y)),max(abs(r.sx),abs(r.sy)))
                        while size > 1e6*radius:
                            radius *= 2
                        geom = String('cx="0" cy="0" r="',Int(radius),'" gradientTransform="matrix(',
                                      stream._num((r.u-r.x)/radius,True),' ',stream._num((r.v-r.y)/radius,True),' ',
                                      stream._num(r.sx/radius,True),' ',stream._num(r.sy/radius,True),' ',
                                      stream._num(r.x,True),' ',stream._num(r.y,True),')"')
                    else:
                        geom = String('x1="',stream._num(r.x,True),'" y1="',stream._num(r.y,True),
                                      '" x2="',stream._num(r.u,True),'" y2="',stream._num(r.v,True),'"')
                    stream._emit(String('<defs><',tag,' id="',name,'" gradientUnits="userSpaceOnUse" ',geom,
                                        '><stop offset="0" stop-color="',fill,'"',_stop_opacity(r.stops.alpha(0)),'/>'))
                    for j in range(r.stops.count()):
                        stream._emit(String('<stop offset="',stream._num(r.stops.offsets[j],True),
                                            '" stop-color="',_paint(r.stops.colors[j]),'"',_stop_opacity(r.stops.alpha(j+1)),'/>'))
                    stream._emit(String('<stop offset="1" stop-color="',
                                        _paint(r.end),'"',_stop_opacity(r.stops.alpha(r.stops.count()+1)),'/></',tag,'></defs>'))
                    fill = String('url(#',name,')')
                var rule = String("evenodd" if path.even_odd else "nonzero")
                if self.clipping:
                    stream._emit(String('<path clip-rule="',rule,'" d="M'))
                elif self.outline:
                    # Object opacity would flatten the stroke over the fill.
                    stream._emit(String('<path fill="',fill,'" fill-rule="',rule,'" fill-opacity="',
                                        Float64(self.color & 255)/255,'" stroke="',_paint(self.outline),
                                        '" stroke-opacity="',Float64(self.outline & 255)/255,'" stroke-width="',
                                        stream._num(self.width,True),'" stroke-linecap="round" stroke-linejoin="round" d="M'))
                elif self.filled:
                    stream._emit(String('<path fill="',fill,'" fill-rule="',rule,'"',opacity,' d="M'))
                else:
                    var latent = String(' fill-rule="evenodd"' if path.even_odd else '')
                    stream._emit(String('<path fill="none"',latent,' stroke="',_paint(self.color),'" stroke-width="',
                                        stream._num(self.width,True),'" stroke-linecap="round" stroke-linejoin="round"',opacity,' d="M'))
                var p = path._knots[0]
                stream._emit(stream._xy(p.x,p.y,True))
                if (not self.filled and (path.segment_count() == 0
                        or (path.count() == 1 and path._knots[0].outgoing == BezierKind.LINE))):
                    stream._emit(String('L',stream._xy(p.x,p.y,True)))
            if stream.state != SvgStreamState.MARK:
                raise Error("Bezier SVG stream changed")
            while self._position < path.segment_count() and self.last_segments < max_segments:
                var s = path._segment(self._position)
                if s.kind == BezierKind.CUBIC:
                    stream._emit(String('C',stream._xy(s.p1.x,s.p1.y,True),' ',
                                        stream._xy(s.p2.x,s.p2.y,True),' ',stream._xy(s.p3.x,s.p3.y,True)))
                elif not (path.closed and (path._knots[self._position].loop
                                           or self._position == path.segment_count()-1)):
                    stream._emit(String('L',stream._xy(s.p3.x,s.p3.y,True)))
                if path._knots[self._position].loop and self._position+1 < path.count():
                    var start = path._knots[self._position+1]
                    stream._emit(String('ZM',stream._xy(start.x,start.y,True)))
                self._position += 1
                self.last_segments += 1
            if self._position < path.segment_count():
                return False
            # A lone anchor is the editor's round tap, even when closed.
            # SVG Z would suppress its only cap and erase the visible dot.
            if path.closed and (self.filled or path.count() != 1
                                or path._knots[0].outgoing != BezierKind.LINE):
                stream._emit('Z')
            stream._emit('"/>\n')
            if self.offset_x != 0 or self.offset_y != 0:
                stream._emit('</g>\n')
            stream.state = SvgStreamState.OPEN
            self.done = True
            return True
        except error:
            self._failed = True
            stream.state = SvgStreamState.FAILED
            raise error
