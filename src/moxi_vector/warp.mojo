"""Bend a single path with a compact, differentiable displacement field."""
from std.math import cos, sin, isfinite
from .bezier import BezierPath, BezierKnot, BezierKind, BezierSegment, _halves, _mix
from .ink import InkVertex

comptime MAX_VISITS = 16384
comptime MAX_DEPTH = 40


comptime MAX_TWIST = 3.141592653589793
comptime MAX_RADIAL = 0.9


struct WarpMode(ImplicitlyCopyable, Equatable):
    var value: Int

    def __init__(out self, value: Int):
        self.value = value

    comptime PUSH = Self(0)
    comptime TWIRL = Self(1)
    comptime PINCH = Self(2)
    comptime SWELL = Self(3)


struct WarpBrush(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var radius: Float64
    var dx: Float64
    var dy: Float64
    var mode: WarpMode
    var amount: Float64

    def __init__(out self, x: Float64, y: Float64, radius: Float64, dx: Float64, dy: Float64,
                 mode: WarpMode = WarpMode.PUSH, amount: Float64 = 0):
        self.x = x
        self.y = y
        self.radius = radius
        self.dx = dx
        self.dy = dy
        self.mode = mode
        self.amount = amount

    def valid(self) -> Bool:
        if not 1e-9 <= self.radius <= 1e12 or not isfinite(self.x) or not isfinite(self.y):
            return False
        if self.mode == WarpMode.PUSH:
            return 0.0 < self.dx*self.dx+self.dy*self.dy <= 16*self.radius*self.radius
        if self.mode == WarpMode.TWIRL:
            return 0.0 < abs(self.amount) <= MAX_TWIST
        if self.mode == WarpMode.PINCH:
            return 0.0 < -self.amount <= MAX_RADIAL
        return self.mode == WarpMode.SWELL and 0.0 < self.amount <= MAX_RADIAL

    def weight(self, p: InkVertex) -> Float64:
        var x = p.x-self.x
        var y = p.y-self.y
        return max(0.0,1-(x*x+y*y)/(self.radius*self.radius))

    def move(self, p: InkVertex) -> InkVertex:
        return self.handle(p,p)

    def handle(self, p: InkVertex, h: InkVertex) -> InkVertex:
        # Return F(p) + DF(p)(h-p). Both displacement and slope vanish at
        # the rim. Passing the anchor for h evaluates the point alone.
        var u = self.weight(p)
        if u == 0:
            return h
        var x = p.x-self.x
        var y = p.y-self.y
        var dot = x*(h.x-p.x)+y*(h.y-p.y)
        var w = u*u*u
        var derivative = -6*u*u*dot/(self.radius*self.radius)
        if self.mode == WarpMode.PUSH:
            return InkVertex(h.x+self.dx*(w+derivative),h.y+self.dy*(w+derivative),0)
        var k = self.amount*w
        var dk = self.amount*derivative
        if self.mode == WarpMode.TWIRL:
            var a = h.x-self.x-dk*y
            var b = h.y-self.y+dk*x
            var c = cos(k)
            var s = sin(k)
            return InkVertex(self.x+c*a-s*b,self.y+s*a+c*b,0)
        # For radial distance r/R = t, the derivative is
        # 1 + amount*(1-t²)²*(1-7t²). It stays positive for |amount| <= .9.
        return InkVertex(h.x+k*(h.x-self.x)+dk*x,h.y+k*(h.y-self.y)+dk*y,0)

    def approximate(self, s: BezierSegment) -> BezierSegment:
        return BezierSegment(self.move(s.p0),self.handle(s.p0,s.p1),
            self.handle(s.p3,s.p2),self.move(s.p3),BezierKind.CUBIC)


@fieldwise_init
struct _Piece(ImplicitlyCopyable):
    var s: BezierSegment
    var depth: Int


def _push_segment(mut stack: List[_Piece], mut out_segments: List[BezierSegment],
                  original: BezierSegment, field: WarpBrush, tolerance: Float64,
                  mut visits: Int, limit: Int) raises -> Bool:
    var s = original
    if s.kind == BezierKind.LINE:
        # Hidden line handles do not describe the parameterization.
        s.p1 = _mix(s.p0,s.p3,1.0/3)
        s.p2 = _mix(s.p3,s.p0,1.0/3)
    stack.append(_Piece(s,0))
    var changed = False
    while len(stack):
        visits += 1
        if visits > MAX_VISITS or len(out_segments) >= limit:
            raise Error("Warp work limit")
        var node = stack.pop()
        s = node.s
        var left = min(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
        var right = max(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
        var top = min(s.p0.y,s.p1.y,s.p2.y,s.p3.y)
        var bottom = max(s.p0.y,s.p1.y,s.p2.y,s.p3.y)
        var x = max(0.0,left-field.x,field.x-right)
        var y = max(0.0,top-field.y,field.y-bottom)
        if x*x+y*y >= field.radius*field.radius:
            out_segments.append(original if not node.depth else s)
            continue
        # Avoid jumping over the brush on a long, nearly straight edge
        # whose endpoints and midpoint all fall outside the circle.
        var split = max(right-left,bottom-top) > field.radius*0.375
        if not split:
            var candidate = field.approximate(s)
            for i in range(1,8):
                var t = Float64(i)/8
                var a = field.move(s.at(t))
                var b = candidate.at(t)
                var dx = a.x-b.x
                var dy = a.y-b.y
                if dx*dx+dy*dy > tolerance*tolerance:
                    split = True
                    break
            if not split:
                if field.weight(s.p0) > 0 or field.weight(s.p3) > 0:
                    out_segments.append(candidate)
                    changed = True
                else:
                    out_segments.append(s)
                continue
        if node.depth >= MAX_DEPTH:
            raise Error("Warp subdivision limit")
        var halves = _halves(s)
        stack.append(_Piece(halves[1],node.depth+1))
        stack.append(_Piece(halves[0],node.depth+1))
    if not changed:
        out_segments.clear()
        out_segments.append(original)
    elif original.kind == BezierKind.LINE:
        # Restore inactive author handles when only the middle of a line
        # was bent and its outer pieces are still straight.
        if out_segments[0].kind == BezierKind.LINE:
            out_segments[0].p1 = original.p1
        if out_segments[len(out_segments)-1].kind == BezierKind.LINE:
            out_segments[len(out_segments)-1].p2 = original.p2
    return changed


def warp(path: BezierPath, field: WarpBrush, scale: Float64, limit: Int = 4096) raises -> BezierPath:
    if (not 2 <= path.count() <= limit or not 0.0 < scale <= 1e9
            or not field.valid()):
        raise Error("Invalid warp brush")
    path.validate_loops()
    var stack = List[_Piece](capacity=MAX_DEPTH+1)
    var pieces = List[BezierSegment]()
    var result = BezierPath(limit)
    result.even_odd = path.even_odd
    var visits = 0
    var changed = False
    var start = 0
    var previous = path._knots[0]
    for i in range(path.segment_count()):
        pieces.clear()
        if _push_segment(stack,pieces,path._segment(i),field,0.08/scale,visits,limit):
            changed = True
        for j in range(len(pieces)):
            var s = pieces[j]
            previous.x = s.p0.x
            previous.y = s.p0.y
            previous.outgoing = s.kind
            previous.out_x = s.p1.x
            previous.out_y = s.p1.y
            result.append_knot(previous)
            previous = BezierKnot(s.p3.x,s.p3.y,s.p2.x,s.p2.y,s.p3.x,s.p3.y)
        if path.closed and (path._knots[i].loop or i+1 == path.count()):
            # Each closing segment supplies its own contour's incoming
            # handle. Subdivision changes the encoded length of this loop.
            var first = result._knots[start]
            first.in_x = previous.in_x
            first.in_y = previous.in_y
            result.set_knot(start,first)
            if path.compound():
                result.close_loop(start)
            start = result.count()
            if i+1 < path.count():
                previous = path._knots[i+1]
    if not changed:
        raise Error("Drag closer to the path")
    if path.closed:
        result.set_closed(True)
    else:
        var last = path._knots[path.count()-1]
        previous.outgoing = last.outgoing
        previous.out_x = last.out_x
        previous.out_y = last.out_y
        result.append_knot(previous)
    return result^
