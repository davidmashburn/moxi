"""Construct portable, editable boundaries for a uniform vector stroke."""
from .bezier import BezierKind, BezierPath, BezierSegment
from .contours import oriented
from .curve_mix import Mesh, PAIR_LIMIT, _unit
from .markers import Markers, continue_line, marker_cap, shorten_shaft
from .ink import InkVertex
from .offset import MAX_OFFSET_KNOTS
from .parallel import JoinStyle, MAX_PARALLEL, _assemble, _line, _rail, _relation, _ring, _round
from .polygon import _validate, _same, _MAX_COORD


@fieldwise_init
struct CapStyle(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BUTT = Self(0)
    comptime ROUND = Self(1)
    comptime SQUARE = Self(2)


@fieldwise_init
struct StrokeSide(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime INSIDE = Self(-1)
    comptime CENTER = Self(0)
    comptime OUTSIDE = Self(1)


@fieldwise_init
struct StrokeStyle(ImplicitlyCopyable):
    var cap: CapStyle
    var join: JoinStyle
    var miter: Float64

    @staticmethod
    def round() -> Self:
        return Self(CapStyle.ROUND,JoinStyle.ROUND,4)

    def valid(self) -> Bool:
        return (0 <= self.cap.value <= CapStyle.SQUARE.value and 0 <= self.join.value <= JoinStyle.BEVEL.value
                and 1.0 <= self.miter <= 1e6)


def _box(a: InkVertex, b: InkVertex, x: Float64, y: Float64, square: Bool, capacity: Int) raises -> BezierPath:
    """Half-width tangent (x,y), rotated to a normal. No rail lists or mesh."""
    var dx = x if square else 0.0
    var dy = y if square else 0.0
    var path = BezierPath(capacity)
    path._knots.reserve(4)
    path.append_line(a.x-dx+y,a.y-dy-x)
    path.append_line(b.x+dx+y,b.y+dy-x)
    path.append_line(b.x+dx-y,b.y+dy+x)
    path.append_line(a.x-dx-y,a.y-dy+x)
    for p in path._knots:
        if max(abs(p.x),abs(p.y)) > _MAX_COORD:
            raise Error("Stroke outside outline range")
    path.set_closed(True)
    return path^


def _cap(mut edges: List[BezierSegment], p: InkVertex, a: InkVertex, b: InkVertex, cap: CapStyle):
    if cap == CapStyle.ROUND:
        _round(edges,p,a,b,True)
    elif cap == CapStyle.SQUARE:
        # Rotate the first radius by a quarter turn in both travel directions.
        var x = p.y-a.y
        var y = a.x-p.x
        var left = InkVertex(a.x+x,a.y+y,0)
        var right = InkVertex(b.x+x,b.y+y,0)
        edges.append(_line(a,left))
        edges.append(_line(left,right))
        edges.append(_line(right,b))
    else:
        edges.append(_line(a,b))


def _annulus(source: BezierPath, right: List[BezierSegment], left: List[BezierSegment],
             capacity: Int, mut budget: Int) raises -> BezierPath:
    var a = _assemble(right,capacity,False)
    var b = _assemble(left,capacity,False)
    var outside = _relation(source,a,budget)
    var inside = _relation(source,b,budget)
    var positive = outside[0] > 0
    if (outside[1] != outside[0] or inside[1] != outside[0] or inside[0] != outside[0]
            or outside[2] != positive or inside[3] != positive
            or outside[3] == positive or inside[2] == positive):
        raise Error("Stroke collapses a boundary")
    return _pair(a,b,capacity)


def _pair(a: BezierPath, b: BezierPath, capacity: Int) raises -> BezierPath:
    var result = BezierPath(capacity)
    for k in a._knots:
        result.append_knot(k)
    result.close_loop(0)
    for i in range(b.count()):
        result.append_knot(oriented(b,i,True))
    result.close_loop(a.count())
    result.set_closed(True)
    return result^


def expand_uniform(path: BezierPath, width: Float64, style: StrokeStyle,
                   capacity: Int, mut budget: Int, side: StrokeSide = StrokeSide.CENTER,
                   markers: Markers = Markers.plain()) raises -> BezierPath:
    """The caller shares a refinement budget across the whole SVG import."""
    if (not 0.001 <= width <= 256 or not style.valid() or path.compound()
            or not 2 <= path.count() <= MAX_OFFSET_KNOTS):
        raise Error("Unsupported stroke settings")
    if not markers.start.valid() or not markers.end.valid() or (path.closed and markers.active()):
        raise Error("Choose valid markers on an open stroke")
    if side != StrokeSide.CENTER:
        if not path.closed or abs(side.value) != 1 or width > 128:
            raise Error("Side alignment needs a simple closed stroke up to 128 wide")
        # An inside border keeps the outside precisely on the author's
        # curve. Reversing the path must never swap the painted side.
        var mesh = Mesh(1,MAX_PARALLEL)
        mesh.path(path,0,0)
        var sign = _validate(_ring(mesh,0,len(mesh.pieces)))
        var d = Float64(sign*side.value)*width
        var edges = _rail(mesh.sources,d,style.join,True,style.miter)
        var rail = _assemble(edges,capacity,False)
        var relation = _relation(path,rail,budget)
        var outside = side == StrokeSide.OUTSIDE
        if (relation[0] != sign or relation[1] != sign or relation[2] != outside or relation[3] == outside):
            raise Error("Stroke changes topology")
        # Keep the source as the first loop. Only its final loop length
        # changes. The opposite winding cuts out the counter on either side.
        return _pair(path,rail,capacity)
    if (not path.closed and path.count() == 2 and path._knots[0].outgoing == BezierKind.LINE
            and style.cap != CapStyle.ROUND and not markers.active()):
        # Bill the same six edge pairs as the general outline validator.
        budget -= 6
        if budget < 0:
            raise Error("Too many stroke comparisons")
        var s = path._segment(0)
        var u = _unit(s)
        return _box(s.p0,s.p3,u.x*width/2,u.y*width/2,style.cap == CapStyle.SQUARE,capacity)
    var sources = List[BezierSegment]()
    for i in range(path.segment_count()):
        var s = path._segment(i)
        if s.kind == BezierKind.LINE and _same(s.p0,s.p3):
            if path.closed and i == path.count()-1:
                continue
            raise Error("Duplicate stroke anchor")
        if markers.active() and continue_line(sources,s):
            continue
        sources.append(s)
    var n = len(sources)
    if markers.active():
        shorten_shaft(sources,width,markers)
    var right = _rail(sources,width/2,style.join,path.closed,style.miter)
    var left = _rail(sources,-width/2,style.join,path.closed,style.miter)
    if path.closed:
        return _annulus(path,right,left,capacity,budget)
    var first = right[0].p0
    var last = right[len(right)-1].p3
    if markers.end.active():
        marker_cap(right,markers.end,width,path._segment(path.segment_count()-1).p3,sources[n-1].p3,last,left[len(left)-1].p3)
    else:
        _cap(right,sources[n-1].p3,last,left[len(left)-1].p3,style.cap)
    for i in range(len(left)):
        var s = left[len(left)-1-i]
        right.append(BezierSegment(s.p3,s.p2,s.p1,s.p0,s.kind))
    if markers.start.active():
        marker_cap(right,markers.start,width,path._segment(0).p0,sources[0].p0,left[0].p0,first)
    else:
        _cap(right,sources[0].p0,left[0].p0,first,style.cap)
    var result = _assemble(right,capacity,False)
    var mesh = Mesh(2,2*MAX_PARALLEL)
    mesh.path(result,0,0)
    mesh.boundary = len(mesh.pieces)
    mesh.refine_budget(budget)
    if _validate(_ring(mesh,0,len(mesh.pieces))) != 1:
        raise Error("Unexpected stroke winding")
    return result^


def styled_outline(path: BezierPath, width: Float64, style: StrokeStyle, capacity: Int = 4096,
                   side: StrokeSide = StrokeSide.CENTER, markers: Markers = Markers.plain()) raises -> BezierPath:
    var budget = 4*PAIR_LIMIT
    return expand_uniform(path,width,style,capacity,budget,side,markers)
