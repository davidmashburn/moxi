"""Tangent fillets and straight bevels on authored line pairs."""
from std.math import sqrt
from .bezier import BezierPath, BezierKnot, BezierKind

comptime MAX_CORNER_SIZE = 128
comptime ALL_CORNERS = -1


@fieldwise_init
struct CornerStyle(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime ROUND = Self(0)
    comptime BEVEL = Self(1)
    comptime INVERTED = Self(2)


@fieldwise_init
struct CornerSpec(ImplicitlyCopyable):
    var vertex: Int
    var style: CornerStyle
    var size: Int


@fieldwise_init
struct CornerPair(ImplicitlyCopyable):
    var start: BezierKnot
    var stop: BezierKnot
    var limited: Bool


def trimmed(path: BezierPath, i: Int, style: CornerStyle, size: Int) -> Optional[CornerPair]:
    var n = path.count()
    if n < 3 or i < 0 or i >= n or (not path.closed and (i == 0 or i == n-1)):
        return None
    var a = path._knots[path.previous_index(i)]
    var b = path._knots[i]
    var c = path._knots[path.next_index(i)]
    if a.outgoing != BezierKind.LINE or b.outgoing != BezierKind.LINE:
        return None
    var ux = a.x-b.x
    var uy = a.y-b.y
    var vx = c.x-b.x
    var vy = c.y-b.y
    var left = sqrt(ux*ux+uy*uy)
    var right = sqrt(vx*vx+vy*vy)
    if min(left,right) <= 1e-9:
        return None
    ux /= left
    uy /= left
    vx /= right
    vy /= right
    # u and v point away from the corner. The turn is supplementary to
    # their angle. Reject both collinear directions before dividing.
    var dot = ux*vx+uy*vy
    if abs(dot) >= 1-1e-12:
        return None
    var cosine = sqrt((1-dot)*0.5)
    var requested = Float64(size)
    if style != CornerStyle.BEVEL:
        requested *= sqrt((1+dot)*0.5)/cosine
    var inset = min(requested,0.49*min(left,right))
    var first = BezierKnot.anchor(b.x+ux*inset,b.y+uy*inset)
    var last = BezierKnot.anchor(b.x+vx*inset,b.y+vy*inset)
    if ((first.x == b.x and first.y == b.y) or (last.x == b.x and last.y == b.y)
            or (first.x == last.x and first.y == last.y)):
        return None
    if style != CornerStyle.BEVEL:
        # Control length is 4/3 * radius * tan(turn/4). Expressing it
        # relative to the actual inset also handles short, clamped edges.
        var handle = inset*(4.0/3.0)*cosine/(1+cosine)
        first.outgoing = BezierKind.CUBIC
        if style == CornerStyle.INVERTED:
            # Reflect the fillet about the chord. Equal setbacks make
            # the reflected tangent parallel to the opposite edge.
            first.out_x += vx*handle
            first.out_y += vy*handle
            last.in_x += ux*handle
            last.in_y += uy*handle
        else:
            first.out_x -= ux*handle
            first.out_y -= uy*handle
            last.in_x -= vx*handle
            last.in_y -= vy*handle
    return CornerPair(first,last,inset < requested)


@fieldwise_init
struct CornerGrip(ImplicitlyCopyable):
    # Unit bisector in page coordinates. Leave space between the anchor
    # and the grip even for a one-unit radius at low zoom.
    var x: Float64
    var y: Float64
    var nx: Float64
    var ny: Float64

    def reach(self, size: Int, scale: Float64) -> Float64:
        return 24/scale+Float64(size)

    def hit(self, x: Float64, y: Float64, size: Int, scale: Float64) -> Bool:
        var r = self.reach(size,scale)
        return (x-self.x-self.nx*r)**2+(y-self.y-self.ny*r)**2 <= (22/scale)**2

    def adjust(self, size: Int, dx: Float64, dy: Float64) -> Int:
        var raw = Float64(size)+dx*self.nx+dy*self.ny
        return Int(max(1.0,min(Float64(MAX_CORNER_SIZE),raw))+0.5)


def corner_grip(path: BezierPath, i: Int) -> Optional[CornerGrip]:
    # Reuse the actual eligibility and seam rules. The midpoint of equal
    # setbacks lies on the angle bisector even at a concave vertex.
    var pair = trimmed(path,i,CornerStyle.BEVEL,MAX_CORNER_SIZE)
    if not pair:
        return None
    var b = path._knots[i]
    var dx = (pair.value().start.x-b.x)+(pair.value().stop.x-b.x)
    var dy = (pair.value().start.y-b.y)+(pair.value().stop.y-b.y)
    var length = sqrt(dx*dx+dy*dy)
    if length < 1e-12:
        return None
    return CornerGrip(b.x,b.y,dx/length,dy/length)


def corners(source: BezierPath, spec: CornerSpec, mut limited: Int, limit: Int) raises -> BezierPath:
    if (not 1 <= spec.size <= MAX_CORNER_SIZE or not 0 <= spec.style.value <= CornerStyle.INVERTED.value
            or not ALL_CORNERS <= spec.vertex < source.count() or source.count() >= limit):
        raise Error("Invalid corner request")
    var result = BezierPath(limit)
    limited = 0
    var start = 0
    for i in range(source.count()):
        var pair = Optional[CornerPair](None)
        if spec.vertex == ALL_CORNERS or spec.vertex == i:
            pair = trimmed(source,i,spec.style,spec.size)
        if pair:
            result.append_knot(pair.value().start)
            result.append_knot(pair.value().stop)
            if pair.value().limited:
                limited += 1
        else:
            var original = source._knots[i]
            original.loop = 0
            result.append_knot(original)
        if source._knots[i].loop:
            result.close_loop(start)
            start = result.count()
    if result.count() == source.count():
        raise Error("No eligible line corners")
    result.set_closed(source.closed)
    result.even_odd = source.even_odd
    return result^
