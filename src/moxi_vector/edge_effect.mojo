"""Decorate each original span in author space, keeping its endpoints exact."""
from .bezier import BezierPath, BezierKnot, BezierKind, BezierSegment, BEZIER_MAX_KNOTS, _subdivide, _mix, _norm
from .ink import InkVertex

comptime MAX_CYCLES = 32
comptime MAX_SIZE = 128
comptime SEED_PERIOD = 2147483647


@fieldwise_init
struct EdgeEffect(ImplicitlyCopyable):
    var cycles: Int
    var size: Float64
    var smooth: Bool
    var flip: Bool
    var rough: Bool
    var seed: Int


def cycle_limit(path: BezierPath, limit: Int) -> Int:
    var spans = path.segment_count()
    if path.count() < 2 or path.count() > limit or limit > BEZIER_MAX_KNOTS:
        return 0
    return min(MAX_CYCLES,(limit-path.count())//(2*spans))


def _offset(span: BezierSegment, t: Float64, amount: Float64) -> InkVertex:
    # Evaluate the derivative on the full source span, independent of earlier
    # splits. At a stationary point prefer the chord, then a control edge.
    var u = 1-t
    var dx = u*u*(span.p1.x-span.p0.x)+2*t*u*(span.p2.x-span.p1.x)+t*t*(span.p3.x-span.p2.x)
    var dy = u*u*(span.p1.y-span.p0.y)+2*t*u*(span.p2.y-span.p1.y)+t*t*(span.p3.y-span.p2.y)
    var length = _norm(dx,dy)
    if length <= 1e-12:
        dx = span.p3.x-span.p0.x
        dy = span.p3.y-span.p0.y
        length = _norm(dx,dy)
    if length <= 1e-12:
        dx = span.p1.x-span.p0.x
        dy = span.p1.y-span.p0.y
        length = _norm(dx,dy)
    if length <= 1e-12:
        dx = span.p3.x-span.p2.x
        dy = span.p3.y-span.p2.y
        length = _norm(dx,dy)
    if length <= 1e-12:
        return InkVertex(0,0,0)
    return InkVertex(amount*(dy/length),-amount*(dx/length),0)


def _join(mut result: BezierPath, span: BezierSegment, a: InkVertex, b: InkVertex,
          smooth: Bool, closing: Int) raises:
    var last = result.count()-1
    var left = result._knots[last]
    var right = result._knots[closing] if closing >= 0 else BezierKnot.anchor(span.p3.x+b.x,span.p3.y+b.y)
    left.outgoing = BezierKind.CUBIC if smooth else span.kind
    if left.outgoing == BezierKind.LINE:
        left.out_x = left.x
        left.out_y = left.y
        right.in_x = right.x
        right.in_y = right.y
    else:
        # Smooth shifts both handles with their anchors, retaining tangents.
        # Sharp adds a linear displacement to the original cubic polynomial.
        var h1 = a if smooth else _mix(a,b,1.0/3)
        var h2 = b if smooth else _mix(b,a,1.0/3)
        left.out_x = span.p1.x+h1.x
        left.out_y = span.p1.y+h1.y
        right.in_x = span.p2.x+h2.x
        right.in_y = span.p2.y+h2.y
    result.set_knot(last,left)
    if closing >= 0:
        result.set_knot(closing,right)
    else:
        result.append_knot(right)


def decorate(path: BezierPath, effect: EdgeEffect, limit: Int = 4096) raises -> BezierPath:
    if (not 1 <= effect.cycles <= cycle_limit(path,limit) or not 0.0 < effect.size <= Float64(MAX_SIZE)
            or not 1 <= effect.seed < SEED_PERIOD):
        raise Error("Invalid edge settings or too many nodes")
    path.validate_loops()
    var result = BezierPath(limit)
    var peaks = 2*effect.cycles
    result._knots = List[BezierKnot](capacity=path.count()+peaks*path.segment_count())
    result.even_odd = path.even_odd
    var seed = effect.seed
    var start = 0
    var moved = False
    for i in range(path.segment_count()):
        if i == 0 or path._knots[i-1].loop:
            start = result.count()
            result.append_knot(path._knots[i])
        var span = path._segment(i)
        if span.kind == BezierKind.LINE:
            span.p1 = _mix(span.p0,span.p3,1.0/3)
            span.p2 = _mix(span.p0,span.p3,2.0/3)
        var rest = span
        var previous = InkVertex(0,0,0)
        for j in range(peaks):
            var t = (Float64(j)+0.5)/Float64(peaks)
            var local = t if j == 0 else 1.0/(Float64(peaks-j)+0.5)
            var parts = _subdivide(rest,local)
            var amount = -effect.size if Bool(j%2) != effect.flip else effect.size
            if effect.rough:
                # One Park–Miller step per peak. Retuning size keeps the pattern.
                seed = Int((Int64(seed)*48271)%Int64(SEED_PERIOD))
                amount *= 0.15+0.85*Float64(seed)/Float64(SEED_PERIOD)
            var offset = _offset(span,t,amount)
            if offset.x != 0 or offset.y != 0:
                moved = True
            _join(result,parts[0],previous,offset,effect.smooth,-1)
            previous = offset
            rest = parts[1]
        var closing = path.closed and path.next_index(i) <= i
        _join(result,rest,previous,InkVertex(0,0,0),effect.smooth,start if closing else -1)
        if closing and path.compound():
            result.close_loop(start)
    if not moved:
        raise Error("No usable edges")
    result.set_closed(path.closed)
    if not path.closed:
        var last = path._knots[path.count()-1]
        var index = result.count()-1
        last.in_x = result._knots[index].in_x
        last.in_y = result._knots[index].in_y
        result.set_knot(index,last)
    return result^
