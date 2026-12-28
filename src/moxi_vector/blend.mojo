"""Expanded blends between two paths with corresponding author knots."""
from .bezier import BezierKind, BezierKnot, BezierPath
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
    return not p.compound() and not q.compound() and p.closed == q.closed and p.even_odd == q.even_odd and p.count() == q.count()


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


def blend(book: Studio, a: Int, b: Int, steps: Int, reverse: Bool = False,
          phase: Int = 0) raises -> Studio:
    """Stage ordinary paths in back-to-front order. No references survive."""
    if book.active or not compatible(book,a,b) or not 1 <= steps <= MAX_STEPS:
        raise Error("Choose two paths with matching nodes and paint modes")
    ref p = book.curves[Int(book.marks[a].curve)]
    ref q = book.curves[Int(book.marks[b].curve)]
    if not 0 <= phase < q.count() or (phase and not q.closed) or steps*p.count() > MAX_BLEND_KNOTS:
        raise Error("Invalid blend phase or too many nodes")
    var d = book.offset(a)
    var e = book.offset(b)
    var left = book.path_paint(a)
    var right = book.path_paint(b)
    var batch = Studio()
    for step in range(1,steps+1):
        var t = Float64(step)/Float64(steps+1)
        var path = BezierPath(MAX_PATH_KNOTS)
        for i in range(p.count()):
            var x = shifted(_controls(p,i,False,0),d.x,d.y)
            var y = shifted(_controls(q,i,reverse,phase),e.x,e.y)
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
