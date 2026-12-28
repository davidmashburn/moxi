"""Trace visible strips and round nib arcs into a single editable silhouette.

Every strip end is inside a nib disc. Only the two long sides and the
circumferences can survive. Follow each exposed boundary in its original
direction so a stroke that circles back can enclose transparent holes.
"""
from std.math import sqrt, cos, sin, tan, acos, atan2
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, _halves
from .visibility import InkBounds
from .ink import InkVertex, InkQuad, ink_quad

comptime OUTLINE_POINTS = 256
comptime OUTLINE_EDGES = 1536
comptime _TAU = 6.2831853071795864769
comptime _EPS = 1e-8
comptime _MATCH = 1e-6


@fieldwise_init
struct _Span(ImplicitlyCopyable):
    var lo: Float64
    var hi: Float64


def _remove(mut spans: List[_Span], lo: Float64, hi: Float64):
    if hi <= lo:
        return
    # Each cut can produce at most one new interval.
    for i in range(len(spans)-1,-1,-1):
        var old = spans[i]
        if old.hi <= lo or old.lo >= hi:
            continue
        if old.lo < lo:
            spans[i].hi = lo
            if hi < old.hi:
                spans.append(_Span(hi,old.hi))
        elif hi < old.hi:
            spans[i].lo = hi
        else:
            spans[i] = spans[len(spans)-1]
            _ = spans.pop()


def _cone(mut arcs: List[_Span], nx: Float64, ny: Float64, threshold: Float64):
    """Remove angles where dot(unit normal, unit radial) exceeds threshold."""
    if threshold >= 1-1e-13:
        return
    if threshold <= -1+1e-13:
        arcs.clear()
        return
    var center = atan2(ny,nx)
    if center < 0:
        center += _TAU
    var half = acos(threshold)
    _remove(arcs,center-half,center+half)
    if center < half:
        _remove(arcs,center-half+_TAU,_TAU)
    if center+half > _TAU:
        _remove(arcs,0,center+half-_TAU)


@fieldwise_init
struct _Wall(ImplicitlyCopyable):
    var a: InkVertex
    var nx: Float64
    var ny: Float64

    @staticmethod
    def at(a: InkVertex, b: InkVertex) -> Self:
        # Outward normal. Interior points have nonpositive distance.
        var dx = b.x-a.x
        var dy = b.y-a.y
        var inv = 1/sqrt(dx*dx+dy*dy)
        return Self(a,dy*inv,-dx*inv)

    def distance(self, v: InkVertex) -> Float64:
        return self.nx*(v.x-self.a.x)+self.ny*(v.y-self.a.y)


@fieldwise_init
struct _Strip(Movable):
    var q: InkQuad
    var walls: List[_Wall]
    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64

    @staticmethod
    def between(a: InkVertex, b: InkVertex) -> Self:
        var q = ink_quad(a,b)
        var walls: List[_Wall] = [_Wall.at(q.a,q.b),_Wall.at(q.b,q.c),
                                           _Wall.at(q.c,q.d),_Wall.at(q.d,q.a)]
        return Self(q,walls^,min(q.a.x,q.b.x,q.c.x,q.d.x),min(q.a.y,q.b.y,q.c.y,q.d.y),
                         max(q.a.x,q.b.x,q.c.x,q.d.x),max(q.a.y,q.b.y,q.c.y,q.d.y))

    def clip_arc(self, mut arcs: List[_Span], p: InkVertex, mut covered: List[_Span]):
        var r = p.width/2
        if p.x+r < self.left or p.x-r > self.right or p.y+r < self.top or p.y-r > self.bottom:
            return
        covered.clear()
        covered.append(_Span(0,_TAU))
        for i in range(4):
            var w = self.walls[i]
            _cone(covered,w.nx,w.ny,-w.distance(p)/r)
            if not len(covered):
                return
        for part in covered:
            _remove(arcs,part.lo,part.hi)

    def clip_line(self, mut spans: List[_Span], a: InkVertex, b: InkVertex, earlier: Bool):
        if (max(a.x,b.x) < self.left or min(a.x,b.x) > self.right
                or max(a.y,b.y) < self.top or min(a.y,b.y) > self.bottom):
            return
        var lo = Float64(0)
        var hi = Float64(1)
        for i in range(4):
            var w = self.walls[i]
            var u = w.distance(a)
            var v = w.distance(b)
            if abs(u) < _EPS and abs(v) < _EPS:
                # Two coincident sides facing the same way need one owner.
                if not earlier and (b.y-a.y)*w.nx-(b.x-a.x)*w.ny > 0:
                    return
            elif u > 0:
                if v > 0:
                    return
                lo = max(lo,u/(u-v))
            elif v > 0:
                hi = min(hi,u/(u-v))
        _remove(spans,lo,hi)


@fieldwise_init
struct _Edge(ImplicitlyCopyable):
    var a: BezierKnot
    var b: BezierKnot


def _near(a: BezierKnot, b: BezierKnot) -> Bool:
    return abs(a.x-b.x) < _MATCH and abs(a.y-b.y) < _MATCH


def _add(mut edges: List[_Edge], a: BezierKnot, b: BezierKnot) raises:
    if len(edges) >= OUTLINE_EDGES:
        raise Error("Too many outline fragments")
    if not _near(a,b):
        edges.append(_Edge(a,b))


def _arc_edges(mut edges: List[_Edge], points: List[InkVertex], strips: List[_Strip], index: Int) raises:
    var p = points[index]
    var r = p.width/2
    var arcs: List[_Span] = [_Span(0,_TAU)]
    for j in range(len(points)):
        if index == j:
            continue
        var q = points[j]
        var x = q.x-p.x
        var y = q.y-p.y
        var radius = q.width/2
        if max(abs(x),abs(y)) > r+radius:
            continue
        var d = sqrt(x*x+y*y)
        if d < _EPS:
            if radius > r or (radius == r and j < index):
                return
        elif d < r+radius:
            _cone(arcs,x,y,(d*d+r*r-radius*radius)/(2*d*r))
            if not len(arcs):
                return
    var covered = List[_Span](capacity=5)
    for s in range(len(strips)):
        strips[s].clip_arc(arcs,p,covered)
        if not len(arcs):
            return
    for arc in arcs:
        var start = arc.lo
        while start < arc.hi:
            var stop = min(start+_TAU/4,arc.hi)
            var k = r*(4.0/3.0)*tan((stop-start)/4)
            var a = BezierKnot.anchor(p.x+r*cos(start),p.y+r*sin(start))
            var b = BezierKnot.anchor(p.x+r*cos(stop),p.y+r*sin(stop))
            a.out_x -= k*sin(start)
            a.out_y += k*cos(start)
            a.outgoing = BezierKind.CUBIC
            b.in_x += k*sin(stop)
            b.in_y -= k*cos(stop)
            _add(edges,a,b)
            start = stop


def _side_edges(mut edges: List[_Edge], points: List[InkVertex], strips: List[_Strip],
                index: Int, a: InkVertex, b: InkVertex) raises:
    var spans: List[_Span] = [_Span(0,1)]
    var x = b.x-a.x
    var y = b.y-a.y
    var length2 = x*x+y*y
    for p in points:
        var r = p.width/2
        if (p.x+r < min(a.x,b.x) or p.x-r > max(a.x,b.x)
                or p.y+r < min(a.y,b.y) or p.y-r > max(a.y,b.y)):
            continue
        var u = p.x-a.x
        var v = p.y-a.y
        var cross = x*v-y*u
        var height = r*r-cross*cross/length2
        if height > 1e-13*r*r:
            var mid = (u*x+v*y)/length2
            var delta = sqrt(height/length2)
            _remove(spans,mid-delta,mid+delta)
    for j in range(len(strips)):
        if j != index:
            strips[j].clip_line(spans,a,b,j < index)
            if not len(spans):
                return
    for span in spans:
        _add(edges,BezierKnot.anchor(a.x+x*span.lo,a.y+y*span.lo),
                   BezierKnot.anchor(a.x+x*span.hi,a.y+y*span.hi))


def _straight(a: BezierKnot, b: BezierKnot, c: BezierKnot) -> Bool:
    var dx = c.x-a.x
    var dy = c.y-a.y
    return (a.outgoing == BezierKind.LINE and b.outgoing == BezierKind.LINE
            and abs((b.x-a.x)*dy-(b.y-a.y)*dx) <= _EPS*max(abs(dx),abs(dy))
            and (b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y) > 0)


@fieldwise_init
struct _Pair(ImplicitlyCopyable):
    var a: BezierSegment
    var b: BezierSegment


def _hull(s: BezierSegment) -> InkBounds:
    return InkBounds(min(s.p0.x,s.p1.x,s.p2.x,s.p3.x)-_EPS,
                     min(s.p0.y,s.p1.y,s.p2.y,s.p3.y)-_EPS,
                     max(s.p0.x,s.p1.x,s.p2.x,s.p3.x)+_EPS,
                     max(s.p0.y,s.p1.y,s.p2.y,s.p3.y)+_EPS)


def _check_separation(path: BezierPath) raises:
    """Prove non-neighbor spans disjoint on the actual output cubics.

    Arc approximation can turn even a single disc tangency into two
    crossings. Endpoint matching alone cannot see either crossing.
    """
    var spans = List[BezierSegment](capacity=path.count())
    var boxes = List[InkBounds](capacity=path.count())
    var pending = List[_Pair]()
    var remaining = 65536
    var start = 0
    for i in range(path.count()):
        if i and path._knots[i-1].loop:
            start = i
        var s = path._segment(i)
        if s.kind == BezierKind.LINE:
            # A monotone cubic on the chord can use the same subdivision.
            s.p1 = s.p0
            s.p2 = s.p3
        var box = _hull(s)
        # Only consecutive edges of the same contour are neighbors.
        # Adjacent storage across contours confers no exemption.
        var closing = path._knots[i].loop != 0 or i == path.count()-1
        for j in range(i):
            if (i > start and j == i-1) or (closing and j == start):
                continue
            if not box.overlaps(boxes[j]):
                continue
            pending.append(_Pair(s,spans[j]))
            while len(pending):
                if not remaining:
                    raise Error("Outline too complex to separate")
                remaining -= 1
                var pair = pending.pop()
                var a = _hull(pair.a)
                var b = _hull(pair.b)
                if not a.overlaps(b):
                    continue
                var da = max(a.x1-a.x0,a.y1-a.y0)
                var db = max(b.x1-b.x0,b.y1-b.y0)
                if max(da,db) < _MATCH:
                    raise Error("Outline touches or crosses itself")
                if da < db:
                    pair = _Pair(pair.b,pair.a)
                var halves = _halves(pair.a)
                pending.append(_Pair(halves[0],pair.b))
                pending.append(_Pair(halves[1],pair.b))
        spans.append(s)
        boxes.append(box)


def _chain(mut edges: List[_Edge], limit: Int) raises -> BezierPath:
    if not len(edges):
        raise Error("No outline")
    var result = BezierPath(limit)
    while len(edges):
        var start = result.count()
        var first = edges.pop()
        var prev = first.b
        result.append_knot(first.a)
        while True:
            var closed = _near(prev,first.a)
            var found = -1
            for i in range(len(edges)):
                if _near(prev,edges[i].a):
                    if closed or found >= 0:
                        raise Error("Ambiguous outline junction")
                    found = i
            if closed:
                break
            if found < 0:
                raise Error("Disconnected outline")
            var edge = edges[found]
            edges[found] = edges[len(edges)-1]
            _ = edges.pop()
            var anchor = edge.a
            anchor.in_x = prev.in_x
            anchor.in_y = prev.in_y
            if not _straight(result._knots[result.count()-1],anchor,edge.b):
                result.append_knot(anchor)
            prev = edge.b
        if result.count()-start < 3:
            raise Error("Invalid stroke outline")
        result._knots[start].in_x = prev.in_x
        result._knots[start].in_y = prev.in_y
        if start or len(edges):
            result.close_loop(start)
    result.set_closed(True)
    result.validate_loops()
    _check_separation(result)
    return result^


def stroke_outline(points: List[InkVertex], limit: Int) raises -> BezierPath:
    if not 1 <= len(points) <= OUTLINE_POINTS:
        raise Error("Select a shorter stroke")
    var strips = List[_Strip](capacity=len(points))
    for i in range(len(points)):
        var p = points[i]
        if not (abs(p.x) <= 1e6 and abs(p.y) <= 1e6 and p.width >= 0.001 and p.width <= 256):
            raise Error("Stroke width or coordinate outside outline limits")
        if i:
            var a = points[i-1]
            if p.x != a.x or p.y != a.y:
                if max(abs(p.x-a.x),abs(p.y-a.y)) < _MATCH:
                    raise Error("Tiny stroke segment")
                strips.append(_Strip.between(a,p))
    var edges = List[_Edge]()
    for i in range(len(strips)):
        var q = strips[i].q
        _side_edges(edges,points,strips,i,q.b,q.c)
        _side_edges(edges,points,strips,i,q.d,q.a)
    for i in range(len(points)):
        _arc_edges(edges,points,strips,i)
    return _chain(edges,limit)
