"""Check decorated paths against analytic samples, contour boundaries and recovery."""
from std.math import sqrt, log, sin, cos
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.edge_effect import EdgeEffect, cycle_limit, decorate, pucker_bloat, twist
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


def distance_checks() raises:
    # Same horizontal line, nonuniform cubic speed: x = 720t³.
    var stroke = BezierPath()
    stroke.append_line(0,20)
    stroke.append_cubic(0,20,0,20,720,20)
    stroke.append_cubic(720,20,720,20,720,20)
    stroke.append_line(1440,20)
    for smooth in [False,True]:
        var effect = EdgeEffect(3,8,smooth,False,False,7)
        var ordinary = decorate(stroke,effect)
        assert ordinary._knots[1].x < 1
        var even = decorate(stroke,effect,by_length=True)
        assert even.count() == 22
        for i in range(6):
            var p = even._knots[i+1]
            assert abs(p.x-Float64(60+120*i)) < 1e-7
            assert p.y == Float64(12 if i%2 == 0 else 28)
            assert even._knots[i+8].x == 720 and even._knots[i+8].y == 20
            assert even._knots[i+15] == ordinary._knots[i+15]
        effect.rough = True
        var rough = decorate(stroke,effect,by_length=True)
        var reference = decorate(stroke,effect)
        for i in range(6):
            assert abs(rough._knots[i+1].x-even._knots[i+1].x) < 1e-8
            assert abs(rough._knots[i+1].y-reference._knots[i+1].y) < 1e-8

    # On a true arc, the midpoint of opposing offsets recovers the source.
    # The parabola (120t,120t²) has an analytic arc length.
    var arc = BezierPath()
    arc.append_line(0,0)
    arc.append_cubic(40,0,80,40,120,120)
    var wave = EdgeEffect(32,9,True,False,False,33)
    var a = decorate(arc,wave,by_length=True)
    wave.flip = True
    var b = decorate(arc,wave,by_length=True)
    for i in range(64):
        var p = a._knots[i+1]
        var q = b._knots[i+1]
        var t = (p.x+q.x)/240
        assert abs((p.y+q.y)/2-120*t*t) < 1e-8
        assert abs((p.x-q.x)+2*t*(p.y-q.y)) < 1e-8
        assert abs(parabola_length(t)/parabola_length(1)-(Float64(i)+0.5)/64) < 1e-9


def parabola_length(t: Float64) -> Float64:
    var r = sqrt(1+4*t*t)
    return 60*t*r+30*log(2*t+r)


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


def radial_checks() raises:
    # A quadratic arch has maximum y=30 even though the handles are at 40.
    var arch = BezierPath()
    arch.append_line(0,0)
    arch.append_cubic(40,40,80,40,120,0)
    for percent in [-100,-50,25,50,100]:
        var changed = pucker_bloat(arch,percent,2)
        assert not changed.closed and changed.count() == changed._knots.capacity() == 2
        var t = Float64(percent)/100
        var s = changed.segment(0)
        assert s.kind == BezierKind.CUBIC
        assert s.p0.x == 60*t and s.p0.y == 15*t
        assert s.p3.x == 120-60*t and s.p3.y == 15*t
        assert s.p1.x == 40-20*t and s.p1.y == 40+25*t
        assert s.p2.x == 80+20*t and s.p2.y == 40+25*t
        _ = measure_curve(changed,2,False)
    for percent in [-101,0,101,42]:
        var failed = False
        try:
            _ = pucker_bloat(arch,percent,1 if percent == 42 else 2)
        except:
            failed = True
        assert failed
    var repeated = BezierPath()
    repeated.append_line(0,0)
    repeated.append_line(120,0)
    repeated.append_line(120,80)
    repeated.append_line(0,0)
    repeated.set_closed(True)
    var k = repeated.knot(0)
    k.out_x = 1e11
    repeated.set_knot(0,k)
    var result = pucker_bloat(repeated,-50)
    assert result._knots[0].out_x == 50 and result._knots[0].out_y == 20
    assert result._knots[3].outgoing == BezierKind.LINE
    assert result._knots[0].x == result._knots[3].x
    assert result._knots[0].y == result._knots[3].y
    var huge = BezierPath()
    huge.append_line(-1e12,0)
    huge.append_line(1e12,0)
    var refused = False
    try:
        _ = pucker_bloat(huge,-100)
    except:
        refused = True
    assert refused and huge._knots[0].x == -1e12


def twist_checks() raises:
    var line = BezierPath()
    line.append_line(0,20)
    line.append_line(200,20)
    # The endpoints stay on the rim. Along a diameter the distance
    # to the center recovers the input line parameter independently.
    for angle in [1,90,-90,180,-180]:
        var bent = twist(line,angle)
        assert not bent.closed and bent.count() > 2
        assert bent._knots[0].x == 0 and bent._knots[bent.count()-1].x == 200
        for i in range(bent.segment_count()):
            for j in range(17):
                var q = bent.segment(i).at(Float64(j)/16)
                var x = q.x-100
                var y = q.y-20
                var u = 1-(x*x+y*y)/10000
                var turn = Float64(angle)*3.141592653589793/180*u*u*u
                assert abs(-x*sin(turn)+y*cos(turn)) < 0.16
    var small = twist(line,180,25)
    assert small._knots[0].outgoing == BezierKind.LINE
    var wide = twist(line,180,200)
    var theta = 3.141592653589793*27/64
    assert abs(wide._knots[0].x-(100-100*cos(theta))) < 1e-8
    assert abs(wide._knots[0].y-(20-100*sin(theta))) < 1e-8
    for i in range(6):
        var refused = False
        try:
            _ = twist(line,[0,-181,181,30,30,30][i],[100,100,100,24,201,100][i],2 if i == 5 else 4096)
        except:
            refused = True
        assert refused and line.count() == 2
    print("Twist angle, reach, adaptive fit, endpoints and refusal passed")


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
    var turned = twist(ring,90)
    turned.validate_loops()
    assert turned.closed and turned.even_odd and turned.compound()
    var inner = turned.next_index(turned.count()-1)
    assert inner > 0 and turned.next_index(inner-1) == 0
    var angle = 3.141592653589793/2*27/64
    assert abs(turned._knots[inner].x-(100-50*cos(angle)+50*sin(angle))) < 1e-8
    assert abs(turned._knots[inner].y-(100-50*cos(angle)-50*sin(angle))) < 1e-8
    var flower = pucker_bloat(ring,50)
    flower.validate_loops()
    assert flower.closed and flower.even_odd and flower.count() == 8
    for first in [0,4]:
        var r = Float64(100 if not first else 50)
        assert flower.next_index(first+3) == first
        assert flower._knots[first].x == 100-r/2
        var top = flower.segment(first).at(0.5)
        assert abs(top.x-100) < 1e-9 and abs(top.y-(100-1.25*r)) < 1e-9
        assert abs(flower.segment(first+3).at(0.5).x-top.y) < 1e-9
    var curved = decorate(flower,EdgeEffect(2,7,True,False,True,123456),by_length=True)
    curved.validate_loops()
    assert curved.count() == 40 and curved.closed and curved.even_odd
    for i in range(8):
        assert curved._knots[5*i].x == flower._knots[i].x
        assert curved._knots[5*i].y == flower._knots[i].y
        assert curved.next_index(5*i+4) == 5*flower.next_index(i)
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
    distance_checks()
    cubic_checks()
    radial_checks()
    twist_checks()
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
    assert pucker_bloat(full,25).count() == MAX_PATH_KNOTS
    var bends = BezierPath()
    bends.append_line(0,20)
    for i in range(1365):
        var x = Float64(i)*20
        bends.append_cubic(x+3,45,x+13,3,x+20,20)
    var tick = perf_counter_ns()
    var waves = decorate(bends,effect,by_length=True)
    assert waves.count() == MAX_PATH_KNOTS
    print("4096 knots, even cubic creation us",(perf_counter_ns()-tick)//1000)
    dense.append_line(2732,20)
    assert cycle_limit(dense,MAX_PATH_KNOTS) == 0
    reject(dense,effect)
    print("Edge checks passed. 4096 knots, create us",(split-start)//1000,"validate us",(checked-split)//1000)
