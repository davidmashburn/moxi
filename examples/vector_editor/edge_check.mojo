"""Check decorated paths against analytic samples, contour boundaries and recovery."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.edge_effect import EdgeEffect, cycle_limit, decorate
from moxi_vector.gradient import Gradient
from moxi_vector.studio import Studio, MAX_PATH_KNOTS, measure_curve
from recovery import Recovery
import simplify_wire


def reject(path: BezierPath, effect: EdgeEffect, limit: Int = MAX_PATH_KNOTS) raises:
    var refused = False
    try:
        _ = decorate(path,effect,limit)
    except:
        refused = True
    assert refused


def line_checks() raises:
    var line = BezierPath()
    line.append_line(10,20)
    line.append_line(90,20)
    var effect = EdgeEffect(2,8,False,False,False,17351)
    var sharp = decorate(line,effect,6)
    assert sharp.count() == 6 and not sharp.closed and sharp._knots.capacity() == 6
    for i in range(6):
        var p = sharp._knots[i]
        assert abs(p.x-Float64([10,20,40,60,80,90][i])) < 1e-10
        assert p.y == Float64([20,12,28,12,28,20][i])
        assert p.outgoing == BezierKind.LINE
    var reverse = BezierPath()
    reverse.append_line(90,20)
    reverse.append_line(10,20)
    var back = decorate(reverse,effect)
    for i in range(6):
        assert abs(back._knots[i].x-sharp._knots[5-i].x) < 1e-10
        assert back._knots[i].y == sharp._knots[5-i].y
    reject(line,effect,5)
    reject(line,EdgeEffect(33,8,False,False,False,1))
    reject(line,EdgeEffect(0,8,False,False,False,1))
    reject(line,EdgeEffect(1,0,False,False,False,1))
    reject(line,EdgeEffect(1,129,False,False,False,1))
    reject(line,EdgeEffect(1,1,False,False,True,0))
    effect.smooth = True
    effect.flip = True
    var wave = decorate(line,effect)
    for i in range(6):
        var p = wave._knots[i]
        assert p.y == 40-sharp._knots[i].y
        assert p.in_y == p.y and p.out_y == p.y
        if i < 5:
            assert p.outgoing == BezierKind.CUBIC
    effect.rough = True
    var first = decorate(line,effect)
    assert first._knots == decorate(line,effect)._knots
    effect.size = 4
    var half = decorate(line,effect)
    for i in range(1,5):
        assert 0.0 < abs(half._knots[i].y-20) < 4.0
        assert abs(first._knots[i].y-2*half._knots[i].y+20) < 1e-10
    effect.seed += 1
    assert half._knots != decorate(line,effect)._knots
    var point = BezierPath()
    point.append_line(20,20)
    point.append_line(20,20)
    reject(point,effect)


def cubic_checks() raises:
    # x=120t, y=120t(1-t). The tangent at t=1/4 is (120,60).
    var arch = BezierPath()
    arch.append_line(0,0)
    arch.append_cubic(40,40,80,40,120,0)
    for smooth in [False,True]:
        var effect = EdgeEffect(1,10,smooth,False,False,7)
        var path = decorate(arch,effect)
        var d = Float64(4.47213595499958)
        assert abs(path._knots[1].x-30-d) < 1e-10
        assert abs(path._knots[1].y-22.5+2*d) < 1e-10
        assert abs(path._knots[2].x-90-d) < 1e-10
        assert abs(path._knots[2].y-22.5-2*d) < 1e-10
        for i in range(3):
            var segment = path._segment(i)
            for j in range(11):
                var f = Float64(j)/10
                var t = [0.0,0.25,0.75][i]+f*(0.5 if i == 1 else 0.25)
                var s = f*f*(3-2*f) if smooth else f
                var dx = d*(s if i == 0 else 1.0 if i == 1 else 1.0-s)
                var dy = 2*d*(-s if i == 0 else 2*s-1 if i == 1 else 1.0-s)
                var p = segment.at(f)
                assert abs(p.x-120*t-dx) < 1e-10 and abs(p.y-120*t*(1-t)-dy) < 1e-10
    # x=3(4t-1)^2 has a stationary point at the first peak.
    var cusp = BezierPath()
    cusp.append_line(3,0)
    cusp.append_cubic(-5,0,3,0,27,0)
    var bent = decorate(cusp,EdgeEffect(1,6,True,False,False,5))
    assert abs(bent._knots[1].x) < 1e-10 and bent._knots[1].y == -6


def compound_checks() raises:
    var ring = BezierPath()
    for inset in [0,50]:
        var a = Float64(inset)
        var b = 200-a
        var start = ring.count()
        ring.append_line(a,a)
        ring.append_line(b,a)
        ring.append_line(b,b)
        ring.append_line(a,b)
        ring.close_loop(start)
    ring.set_closed(True)
    ring.even_odd = True
    var result = decorate(ring,EdgeEffect(2,7,True,False,True,123456))
    assert result.count() == 40 and result.closed and result.even_odd
    result.validate_loops()
    for first in [0,20]:
        assert result.next_index(first+19) == first
        assert result._knots[first].in_y > result._knots[first].y
        assert result._knots[first].out_x > result._knots[first].x
    for i in range(8):
        assert result._knots[5*i].x == ring._knots[i].x
        assert result._knots[5*i].y == ring._knots[i].y
    var book = Studio()
    var before = ring._knots.copy()
    book.append_curve(ring^,0x22334488,6,0,True,True,0x441122FF,Gradient(0xABCDEFFF,0,0,200,0))
    assert book.move_marks([0],22,11)
    var style = book.path_paint(0)
    var record = simplify_wire.encode(0,result,simplify_wire.WARP)
    var recovery = Recovery()
    recovery.has_header = True
    recovery.apply(book,record.copy())
    assert book.curves[0]._knots == result._knots and book.curves[0].even_odd
    assert book.path_paint(0) == style and book.offset(0).x == 22
    book.undo()
    assert book.curves[0]._knots == before
    _ = record.pop()
    var refused = False
    try:
        recovery.apply(book,record^)
    except:
        refused = True
    assert refused and book.can_redo() and book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == result._knots and book.path_paint(0) == style


def main() raises:
    line_checks()
    cubic_checks()
    compound_checks()
    var dense = BezierPath()
    for i in range(1366):
        dense.append_line(Float64(i)*2,20)
    assert cycle_limit(dense,MAX_PATH_KNOTS) == 1
    var effect = EdgeEffect(1,4,True,False,True,1234567)
    var start = perf_counter_ns()
    var full = decorate(dense,effect)
    var split = perf_counter_ns()
    assert full.count() == MAX_PATH_KNOTS
    _ = measure_curve(full,2,False)
    var checked = perf_counter_ns()
    dense.append_line(2732,20)
    assert cycle_limit(dense,MAX_PATH_KNOTS) == 0
    reject(dense,effect)
    print("Edge checks passed. 4096 knots, create us",(split-start)//1000,"validate us",(checked-split)//1000)
