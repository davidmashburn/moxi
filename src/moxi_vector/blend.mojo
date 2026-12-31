"""Expanded blends between two paths with matched Bézier segments."""
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, _subdivide
from .ink import InkVertex
from .contours import oriented, shifted
from .studio import Studio, MAX_PATH_KNOTS

comptime MAX_STEPS = 32
comptime MAX_BLEND_KNOTS = 4096
comptime MAX_BLEND_POINTS = 32768


def compatible(book: Studio, a: Int, b: Int) -> Bool:
    if not (a < b and book.can_touch(a) and book.can_touch(b)):
        return False
    ref left = book.marks[a]
    ref right = book.marks[b]
    if left.curve < 0 or right.curve < 0 or left.filled != right.filled:
        return False
    if book.path_paint(a).ramp.end or book.path_paint(b).ramp.end:
        return False
    if Bool(book.path_paint(a).outline) != Bool(book.path_paint(b).outline):
        return False
    ref p = book.curves[Int(left.curve)]
    ref q = book.curves[Int(right.curve)]
    return p.even_odd == q.even_odd and step_limit(p,q) > 0


def _mix(a: Float64, b: Float64, t: Float64) -> Float64:
    return (1-t)*a+t*b


def _color(a: UInt32, b: UInt32, step: Int, span: Int) -> UInt32:
    var result = UInt32(0)
    for i in range(4):
        var x = Int((a >> UInt32(8*i)) & 255)
        var y = Int((b >> UInt32(8*i)) & 255)
        result |= UInt32(((span-step)*x+step*y+span//2)//span) << UInt32(8*i)
    return result


def _controls(path: BezierPath, i: Int, reverse: Bool, phase: Int) -> BezierKnot:
    var n = path.count()
    var j = (phase+i)%n
    var k = oriented(path,j,reverse)
    # Ignore dormant handles. Lines need an affine cubic parameterization
    # when the corresponding segment in the other shape is curved.
    if not i and not path.closed:
        k.in_x = k.x
        k.in_y = k.y
    else:
        var prev = oriented(path,(j+n-1)%n,reverse)
        if prev.outgoing == BezierKind.LINE:
            k.in_x = _mix(k.x,prev.x,1.0/3)
            k.in_y = _mix(k.y,prev.y,1.0/3)
    if i == n-1 and not path.closed:
        k.out_x = k.x
        k.out_y = k.y
        k.outgoing = BezierKind.LINE
    elif k.outgoing == BezierKind.LINE:
        var after = oriented(path,(j+1)%n,reverse)
        k.out_x = _mix(k.x,after.x,1.0/3)
        k.out_y = _mix(k.y,after.y,1.0/3)
    return k


def matched_count(p: BezierPath, q: BezierPath) -> Int:
    """Size of the union of the two grids of authored segment boundaries."""
    var a = p.segment_count()
    var b = q.segment_count()
    if a < 1 or b < 1 or p.closed != q.closed or p.compound() or q.compound():
        return 0
    # Boundaries i/a and j/b coincide gcd(a,b) times after the start.
    var x = a
    var y = b
    while y:
        var r = x%y
        x = y
        y = r
    return a+b-x+(0 if p.closed else 1)


def step_limit(p: BezierPath, q: BezierPath) -> Int:
    var size = matched_count(p,q)
    return min(MAX_STEPS,MAX_BLEND_KNOTS//size) if size >= 2 else 0


def matched_controls(path: BezierPath, other: BezierPath, reverse: Bool = False,
                     phase: Int = 0) raises -> List[BezierKnot]:
    """Split at both sets of author breaks without flattening either path.

    A path with n segments gets m ticks per segment, and its partner gets
    n ticks per segment. Merge the grids using integers so coincident breaks
    never spawn a sliver. Work and storage scale with the *sum* of the counts.
    """
    var count = matched_count(path,other)
    if (not 2 <= count <= MAX_BLEND_KNOTS or not 0 <= phase < path.count()
            or (phase and not path.closed)):
        raise Error("Invalid blend correspondence")
    var n = path.segment_count()
    var m = other.segment_count()
    var knots = List[BezierKnot](capacity=count)
    var first = _controls(path,0,reverse,phase)
    knots.append(first)
    var cut = n
    for i in range(n):
        var a = knots[len(knots)-1]
        var b = first if i+1 == path.count() else _controls(path,i+1,reverse,phase)
        var start = i*m
        var end = start+m
        if cut < end:
            var remainder = BezierSegment(InkVertex(a.x,a.y,0),InkVertex(a.out_x,a.out_y,0),
                InkVertex(b.in_x,b.in_y,0),InkVertex(b.x,b.y,0),a.outgoing)
            while cut < end:
                var halves = _subdivide(remainder,Float64(cut-start)/Float64(end-start))
                var left = halves[0]
                remainder = halves[1]
                knots[len(knots)-1].out_x = left.p1.x
                knots[len(knots)-1].out_y = left.p1.y
                knots.append(BezierKnot(left.p3.x,left.p3.y,left.p2.x,left.p2.y,
                                        remainder.p1.x,remainder.p1.y,a.outgoing))
                b.in_x = remainder.p2.x
                b.in_y = remainder.p2.y
                start = cut
                cut += n
        if cut == end:
            cut += n
        if i+1 == path.count():
            knots[0].in_x = b.in_x
            knots[0].in_y = b.in_y
        else:
            knots.append(b)
    return knots^


def blend(book: Studio, a: Int, b: Int, steps: Int, reverse: Bool = False,
          phase: Int = 0) raises -> Studio:
    """Stage ordinary paths in back-to-front order. No references survive."""
    if book.active or not compatible(book,a,b) or not 1 <= steps <= MAX_STEPS:
        raise Error("Choose two compatible paths and a valid step count")
    ref p = book.curves[Int(book.marks[a].curve)]
    ref q = book.curves[Int(book.marks[b].curve)]
    if steps > step_limit(p,q):
        raise Error("Too many blend nodes")
    var back = matched_controls(p,q)
    var front = matched_controls(q,p,reverse,phase)
    var d = book.offset(a)
    var e = book.offset(b)
    var left = book.path_paint(a)
    var right = book.path_paint(b)
    var batch = Studio()
    for step in range(1,steps+1):
        var t = Float64(step)/Float64(steps+1)
        var path = BezierPath(MAX_PATH_KNOTS)
        for i in range(len(back)):
            var x = shifted(back[i],d.x,d.y)
            var y = shifted(front[i],e.x,e.y)
            var kind = BezierKind.LINE
            if x.outgoing == BezierKind.CUBIC or y.outgoing == BezierKind.CUBIC:
                kind = BezierKind.CUBIC
            path.append_knot(BezierKnot(_mix(x.x,y.x,t),_mix(x.y,y.y,t),
                _mix(x.in_x,y.in_x,t),_mix(x.in_y,y.in_y,t),
                _mix(x.out_x,y.out_x,t),_mix(x.out_y,y.out_y,t),kind))
        path.set_closed(p.closed)
        path.even_odd = p.even_odd
        batch.append_curve(path^,_color(left.color,right.color,step,steps+1),
                           _mix(left.width,right.width,t),0,record=False,filled=left.filled,
                           outline=_color(left.outline,right.outline,step,steps+1))
        if batch.curve_samples_used > MAX_BLEND_POINTS:
            raise Error("Blend exceeds preview budget")
    return batch^
