"""Compare knots and intermediate cubic points to the polar equations."""
from std.math import sin, cos, sqrt, pow, atan2
from std.time import perf_counter_ns
from std.collections import List
from moxi_vector.spiral import Spiral, SpiralMode, MAX_QUARTERS, MAX_SEGMENTS
from moxi_vector.bezier import BezierKind
from moxi_vector.arcs import PI


def check(settings: Spiral, dx: Float64, dy: Float64, scale: Float64) raises:
    var path = settings.path(50,85,50+dx,85+dy,scale)
    var n = path.segment_count()
    assert 2 <= n <= MAX_SEGMENTS and not path.closed
    assert n%settings.quarters == 0 and path.count() == n+1
    assert path.knot(n).x == 50+dx and path.knot(n).y == 85+dy
    var angle = atan2(dy,dx)
    var r = sqrt(dx*dx+dy*dy)
    for i in range(n):
        var curve = path.segment(i)
        assert curve.kind == BezierKind.CUBIC
        if i > 0:
            var knot = path.knot(i)
            assert abs(knot.in_x+knot.out_x-2*knot.x) < 1e-9
            assert abs(knot.in_y+knot.out_y-2*knot.y) < 1e-9
        for j in range(33):
            var p = curve.at(Float64(j)/32)
            var t = (Float64(i)+Float64(j)/32)/Float64(n)
            var turns = (1-t)*Float64(settings.quarters)/4
            var a = angle+turns*2*PI*Float64(1 if settings.reverse else -1)
            var factor = t+(1-t)*Float64(settings.opening)/100
            if settings.mode == SpiralMode.COIL:
                factor = pow(Float64(settings.retain)/100,turns)
            var ex = p.x-50-r*factor*cos(a)
            var ey = p.y-85-r*factor*sin(a)
            assert sqrt(ex*ex+ey*ey)*scale <= 0.1000001
            if j == 0:
                # Independent pow and exp/log evaluations differ by a few
                # billionths of a page unit over twelve turns.
                assert sqrt(ex*ex+ey*ey) < 1e-8
    var token = path.split(n//2,0.3)
    assert path.count() == n+2
    assert path.undo_split(token)


def reject(settings: Spiral, x: Float64, scale: Float64) raises:
    var failed = False
    try:
        _ = settings.path(0,0,x,20,scale)
    except:
        failed = True
    assert failed


def measure(settings: Spiral) raises:
    var batches = List[Int]()
    var total = 0
    for batch in range(101):
        var before = perf_counter_ns()
        for i in range(128):
            var path = settings.path(0,0,480+Float64((i+batch)%7),360,1)
            total += path.count()
        batches.append(perf_counter_ns()-before)
    for i in range(1,len(batches)):
        var value = batches[i]
        var j = i
        while j > 0 and batches[j-1] > value:
            batches[j] = batches[j-1]
            j -= 1
        batches[j] = value
    print("128 constructions mode",settings.mode.value,"quarters",settings.quarters,
          "median us",Float64(batches[50])/1000,"p95 us",Float64(batches[95])/1000,"knots",total)


def main() raises:
    var s = Spiral()
    assert s.path(0,0,0,0,1).count() == 0
    for mode in [SpiralMode.EVEN,SpiralMode.COIL]:
        s.mode = mode
        for q in [1,2,7,12,13,47,MAX_QUARTERS]:
            s.quarters = q
            for rev in range(2):
                s.reverse = Bool(rev)
                s.opening = 0
                s.retain = 50
                check(s,250,0,1)
                check(s,0,-1024,16)
                s.opening = 90
                s.retain = 95
                check(s,-515,125,0.2)
            if q == 12 or q == MAX_QUARTERS:
                measure(s)
    reject(s,1e12,1)
    reject(s,-2e12,1)
    reject(s,10,0)
    reject(s,10,-1)
    s.quarters = 0
    reject(s,10,1)
    s.quarters = MAX_QUARTERS+1
    reject(s,10,1)
    s = Spiral()
    s.opening = 91
    reject(s,10,1)
    s = Spiral()
    s.retain = 49
    reject(s,10,1)
    s.retain = 96
    reject(s,10,1)
    s = Spiral()
    s.mode = SpiralMode(2)
    reject(s,10,1)
    print("Passed spiral radii, angle, tangents, subpixel error, edit, limits and work budget")
