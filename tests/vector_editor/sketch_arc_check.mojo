"""Pencil arcs retain their endpoints, sweep and winding. Misses stay freehand."""
from std.math import cos, sin, sqrt
from std.time import perf_counter_ns
from moxi_vector.arcs import PI
from moxi_vector.bezier import BezierKind
from moxi_vector.ink import InkVertex
from moxi_vector.pencil import pencil_path
from moxi_vector.sketch_shape import recognize, MAX_SAMPLES


def trace(n: Int, degrees: Int, offset: Float64 = 0, noise: Float64 = 0) -> List[InkVertex]:
    var points = List[InkVertex](capacity=n)
    for i in range(n):
        var t = Float64(i)/Float64(n-1)
        var angle = 0.3+Float64(degrees)*PI/180*t
        var r = 120+noise*sin(12*PI*t)
        points.append(InkVertex(offset+r*cos(angle),offset+r*sin(angle),2))
    return points^


def check_arc(degrees: Int, offset: Float64) raises:
    var points = trace(41,degrees,offset)
    var path = pencil_path(points,1,0,shapes=True)
    assert not path.closed and 2 <= path.count() <= 8
    assert path._knots[0].x == points[0].x and path._knots[0].y == points[0].y
    var last = path._knots[path.count()-1]
    assert last.x == points[40].x and last.y == points[40].y
    for i in range(path.segment_count()):
        var arc = path.segment(i)
        assert arc.kind == BezierKind.CUBIC
        for j in range(17):
            var t = Float64(j)/16
            var q = arc.at(t)
            var x = q.x-offset
            var y = q.y-offset
            assert abs(sqrt(x*x+y*y)-120) < 0.001
            var a = 0.3+Float64(degrees)*PI/180*(Float64(i)+t)/Float64(path.segment_count())
            assert abs(x-120*cos(a)) < 0.16 and abs(y-120*sin(a)) < 0.16
    assert pencil_path(points,1,0).count() == len(points)


def main() raises:
    for sweep in [-282,-180,-57,60,177,273]:
        check_arc(sweep,0)
        check_arc(sweep,1e10)
    var noisy = trace(121,210,0,2)
    var paused = List[InkVertex]()
    for i in range(len(noisy)):
        for _ in range(100 if i == 27 else 1):
            paused.append(noisy[i])
    var fit = recognize(noisy,1,False)
    assert fit.count() == 6 and fit._knots == recognize(paused,1,False)._knots
    assert not recognize(noisy,0.01,False).count()
    noisy[21].x += 40
    assert not recognize(noisy,1,False).count()
    assert pencil_path(noisy,1,0,shapes=True)._knots == pencil_path(noisy,1,0)._knots
    assert not recognize(trace(81,347),1,False).count()
    assert not recognize(trace(81,32),1,False).count()
    assert not recognize(trace(81,-540),1,False).count()
    var retrace = trace(61,180)
    for i in range(4):
        retrace[29+i] = retrace[27-i]
    assert not recognize(retrace,1,False).count()
    # A sparse polyline stays a polyline even when the host subdivides every side.
    var corners = trace(6,120)
    var divided = List[InkVertex]()
    for i in range(5):
        for j in range(32):
            var t = Float64(j)/32
            var a = corners[i]
            var b = corners[i+1]
            divided.append(InkVertex(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),2))
    divided.append(corners[5])
    assert not recognize(divided,1,False).count()
    for jitter in [0.00001,0.02,0.1]:
        var samples = divided.copy()
        for i in range(1,len(samples)-1):
            samples[i].x += jitter if i%2 else -jitter
        assert not recognize(samples,1,False).count()
        for i in range(len(samples)):
            samples[i].x += 1e10
            samples[i].y += 1e10
        assert not recognize(samples,1,False).count()
    for n in [7,12,35,120,MAX_SAMPLES]:
        assert recognize(trace(n,46),1,False).count() == 3
    # Exact samples alone do not justify bowing across a wide screen gap.
    assert not recognize(trace(7,120),10,False).count()
    assert recognize(trace(81,120),10,False).count() == 4
    assert recognize(trace(MAX_SAMPLES,120,0,0.2),1,False).count() == 4
    var large = trace(MAX_SAMPLES,203)
    var start = perf_counter_ns()
    var result = recognize(large,1,False)
    var elapsed = perf_counter_ns()-start
    assert result.count() == 6
    print("Pencil arc checks passed. 4096 positions, recognition us",elapsed//1000)
