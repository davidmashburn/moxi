"""Compare the correspondence grid with samples of the original curves."""
from moxi_vector.bezier import BezierKind, BezierKnot, BezierPath
from moxi_vector.blend import matched_count, matched_controls, MAX_BLEND_KNOTS


def shape(n: Int, closed: Bool) raises -> BezierPath:
    var path = BezierPath()
    for i in range(n+(0 if closed else 1)):
        var x = Float64(i*10)
        var y = Float64(i%3)*23
        var kind = BezierKind.LINE if i%2 else BezierKind.CUBIC
        path.append_knot(BezierKnot(x,y,x-4,y+8,x+7,y-25,kind))
    path.set_closed(closed)
    return path^


def check(p: BezierPath, q: BezierPath, reverse: Bool, phase: Int) raises:
    var knots = matched_controls(p,q,reverse,phase)
    var out_path = BezierPath()
    for k in knots:
        out_path.append_knot(k)
    out_path.set_closed(p.closed)
    assert out_path.count() == matched_count(q,p)
    var n = p.segment_count()
    var m = q.segment_count()
    var first = 0
    var index = 0
    for tick in range(1,n*m+1):
        if tick%m and tick%n:
            continue
        var i = (phase+first//m)%p.count()
        if reverse:
            i = (2*p.count()-2-i)%p.count()
        var source = p.segment(i)
        var piece = out_path.segment(index)
        assert piece.kind == source.kind
        for j in range(9):
            var t = Float64(j)/8
            var u = (Float64(first%m)+t*Float64(tick-first))/Float64(m)
            var control = source.at(1-u if reverse else u)
            var result = piece.at(t)
            assert abs(result.x-control.x) < 1e-9
            assert abs(result.y-control.y) < 1e-9
        index += 1
        first = tick
    assert index == out_path.segment_count()


def main() raises:
    for mode in range(2):
        var closed = mode == 1
        for n in range(1+mode,12):
            var p = shape(n,closed)
            for m in range(1+mode,13):
                var q = shape(m,closed)
                check(p,q,False,0)
                check(p,q,True,0)
                if closed:
                    check(p,q,False,n-1)
                    check(p,q,True,n//2)
    var a = shape(1,False)
    var b = shape(MAX_BLEND_KNOTS-1,False)
    var full = matched_controls(a,b)
    assert len(full) == MAX_BLEND_KNOTS
    var c = shape(2,False)
    assert matched_count(c,b) == MAX_BLEND_KNOTS+1
    var refused = False
    try:
        _ = matched_controls(c,b)
    except:
        refused = True
    assert refused
    print("Blend segment grids, exact lines and cubics, reversal, closing seam and limits passed")
