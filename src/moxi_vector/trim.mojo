"""Split round pressure strokes by fractional sample index, preserving nib width."""
from std.math import floor
from .ink import InkVertex
from .widths import WIDTH_LIMIT


@fieldwise_init
struct Span(ImplicitlyCopyable):
    var first: Float64
    var last: Float64
    var keep: Bool


@fieldwise_init
struct Pieces(Movable):
    var primary: List[InkVertex]
    var tail: List[InkVertex]


def project_ink(source: List[InkVertex], x: Float64, y: Float64, scale: Float64) -> Float64:
    """Nearest centerline within 22 screen points. Prefer the earliest tie."""
    if not (2 <= len(source) <= WIDTH_LIMIT and 1e-6 <= scale <= 1e6):
        return -1
    var best = Float64(-1)
    var limit = (22/scale)**2
    for i in range(len(source)-1):
        var a = source[i]
        var b = source[i+1]
        var dx = b.x-a.x
        var dy = b.y-a.y
        var squared = dx*dx+dy*dy
        if squared == 0:
            continue
        var t = max(Float64(0),min(Float64(1),((x-a.x)*dx+(y-a.y)*dy)/squared))
        var d = (x-(a.x+t*dx))**2+(y-(a.y+t*dy))**2
        if d < limit or (best < 0 and d == limit):
            limit = d
            best = Float64(i)+t
    return best


def ink_at(source: List[InkVertex], u: Float64) -> InkVertex:
    var i = Int(floor(u))
    var a = source[i]
    var t = u-Float64(i)
    if t == 0:
        return a
    var b = source[i+1]
    return InkVertex(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),a.width+t*(b.width-a.width))


def _section(source: List[InkVertex], lo: Float64, hi: Float64, allow_dot: Bool = False) raises -> List[InkVertex]:
    var start = Int(floor(lo))+1
    var stop = Int(floor(hi))
    if Float64(stop) < hi:
        stop += 1
    var points = List[InkVertex](capacity=stop-start+2)
    points.append(ink_at(source,lo))
    for j in range(start,stop):
        points.append(source[j])
    points.append(ink_at(source,hi))
    for i in range(1,len(points)):
        if points[i].x != points[0].x or points[i].y != points[0].y:
            return points^
    if allow_dot:
        # A stationary pressure change can leave a visible shorter dab.
        return points^
    raise Error("A stationary span cannot be trimmed")


def trim_ink(source: List[InkVertex], span: Span) raises -> Pieces:
    var end = Float64(len(source)-1)
    var a = span.first
    var b = span.last
    if (not 2 <= len(source) <= WIDTH_LIMIT or not (Float64(0) <= a < b <= end)
            or (a == 0 and b == end)):
        raise Error("Select part of a stroke")
    var inside = _section(source,a,b)
    if span.keep:
        return Pieces(inside^,List[InkVertex]())
    if a == 0:
        return Pieces(_section(source,b,end),List[InkVertex]())
    var before = _section(source,0,a)
    if b == end:
        return Pieces(before^,List[InkVertex]())
    return Pieces(before^,_section(source,b,end))

# The gesture and the recovery reader share this canonical representation.
comptime MAX_CUTS = 512
comptime CUT_SAMPLES = 65536


@fieldwise_init
struct Gap(ImplicitlyCopyable):
    var slot: Int
    var first: Float64
    var last: Float64


def surviving_sections(source: List[InkVertex], gaps: List[Gap], start: Int,
                       stop: Int) raises -> List[List[InkVertex]]:
    """Intersect the ordered complement with [0,n-1]. A dot has domain [0,0]."""
    var result = List[List[InkVertex]]()
    var end = Float64(len(source)-1)
    var previous = Float64(0)
    for i in range(start,stop):
        var g = gaps[i]
        if (not previous <= g.first <= g.last <= end or (i > start and g.first == previous)
                or (g.first == g.last and end != 0)):
            raise Error("Invalid eraser interval")
        if previous < g.first:
            result.append(_section(source,previous,g.first,allow_dot=True))
        previous = g.last
    if previous < end:
        result.append(_section(source,previous,end,allow_dot=True))
    return result^
