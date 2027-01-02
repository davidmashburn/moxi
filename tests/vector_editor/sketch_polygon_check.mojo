"""Closed Pencil polygons should keep their winding and equalize their sides."""
from std.math import cos, sin, sqrt
from std.time import perf_counter_ns
from moxi_vector.arcs import PI
from moxi_vector.bezier import BezierKind
from moxi_vector.ink import InkBrush, InkSample, InkVertex, LiveInk
from moxi_vector.pencil import pencil_path, PencilClosure, PencilMode
from moxi_vector.sketch_shape import recognize, MAX_SAMPLES


def sketch(n: Int, direction: Int, shift: Float64, jitter: Float64, start: Int,
           samples: Int = 12, inner: Float64 = 1) -> List[InkVertex]:
    var p = List[InkVertex](capacity=n*samples+1)
    var step = Float64(direction)*2*PI/Float64(n)
    for i in range(n*samples):
        var k = (i+start)%(n*samples)
        var a = 0.413+step*Float64(k//samples)
        var t = Float64(k%samples)/Float64(samples)
        var r = inner if (k//samples)%2 else Float64(1)
        var s = Float64(1) if (k//samples)%2 else inner
        var x = 105*((1-t)*r*cos(a)+t*s*cos(a+step))
        var y = 105*((1-t)*r*sin(a)+t*s*sin(a+step))
        p.append(InkVertex(shift+x+jitter*sin(Float64(k)),shift+y+jitter*cos(Float64(k)),1))
    p.append(p[0])
    return p^


def check(n: Int, direction: Int, shift: Float64, start: Int) raises:
    var p = sketch(n,direction,shift,1.3,start)
    var loop = PencilClosure(PencilMode.LOOP,12)
    var path = pencil_path(p,1,0,closure=loop,shapes=True)
    assert path.closed and path.count() == n
    var side = Float64(0)
    for i in range(n):
        var a = path._knots[i]
        var b = path._knots[(i+1)%n]
        assert a.outgoing == BezierKind.LINE
        var d = sqrt((b.x-a.x)**2+(b.y-a.y)**2)
        if i == 0:
            side = d
        assert abs(d-side) < 1e-5
        assert abs(sqrt((a.x-shift)**2+(a.y-shift)**2)-105) < 3
        assert ((a.x-shift)*(b.y-shift)-(b.x-shift)*(a.y-shift))*Float64(direction) > 0
    assert pencil_path(p,1,0,closure=loop).count() == len(p)-1
    assert not pencil_path(p,1,0,shapes=True).closed


def stars() raises:
    var loop = PencilClosure(PencilMode.LOOP,12)
    for tips in range(4,9):
        for d in [-1,1]:
            for start in [0,5,12,33]:
                var shift = Float64(1e10) if start == 5 else Float64(0)
                var ratio = Float64(0.38) if d == -1 else Float64(0.53)
                var p = sketch(2*tips,d,shift,1.3,start,inner=ratio)
                var path = pencil_path(p,1,0,closure=loop,shapes=True)
                assert path.closed and path.count() == 2*tips
                var side = Float64(0)
                for i in range(2*tips):
                    var a = path._knots[i]
                    var b = path._knots[(i+1)%(2*tips)]
                    assert a.outgoing == BezierKind.LINE
                    var length = sqrt((b.x-a.x)**2+(b.y-a.y)**2)
                    if i == 0:
                        side = length
                    assert abs(length-side) < 1e-5
                    var radius = sqrt((a.x-shift)**2+(a.y-shift)**2)
                    assert abs(radius-105*(ratio if (i+(start+6)//12)%2 else 1)) < 3
                    assert ((a.x-shift)*(b.y-shift)-(b.x-shift)*(a.y-shift))*Float64(d) > 0
                assert not pencil_path(p,1,0,shapes=True).closed
                assert pencil_path(p,1,0,closure=loop).count() == len(p)-1
        for density in [2,24]:
            var live = LiveInk(InkBrush(smooth=0.85))
            live.begin()
            for q in sketch(2*tips,1,0,1,density//2,density,0.44):
                assert live.append(InkSample(len(live.samples),q.x,q.y))
            var fit = pencil_path(live.points,1,0.85,closure=loop,shapes=True,samples=live.samples)
            assert fit.closed and fit.count() == 2*tips and fit._knots[0].outgoing == BezierKind.LINE
    var corners = sketch(5,1,0,0,0,1)
    var crossed = List[InkVertex]()
    for j in [0,2,4,1,3]:
        var a = corners[j]
        var b = corners[(j+2)%5]
        crossed.append(a)
        crossed.append(InkVertex((a.x+b.x)/2,(a.y+b.y)/2,1))
    crossed.append(crossed[0])
    assert not recognize(crossed,1,True).count()
    assert not recognize(sketch(6,1,0,0,0,inner=0.42),1,True).count()
    assert not recognize(sketch(10,1,0,0,0,inner=0.42),0.04,True).count()
    var back = sketch(10,1,0,0,0,inner=0.42)
    back[8] = back[1]
    assert not recognize(back,1,True).count()
    var odd = sketch(10,-1,0,0,0,inner=0.5)
    odd[12].y += 24
    assert not recognize(odd,1,True).count()
    var too_many = sketch(18,1,0,0,0,inner=0.45)
    assert not recognize(too_many,1,True).count()
    var dense = sketch(16,1,0,0,94,255,0.5)
    while len(dense) < MAX_SAMPLES:
        dense.append(dense[0])
    var t = perf_counter_ns()
    var fit = recognize(dense,1,True)
    var elapsed = perf_counter_ns()-t
    assert fit.closed and fit.count() == 16
    print("Passed 4 to 8 tip star outlines, valleys, retraces and misses. 4096 samples ns",elapsed)


def main() raises:
    stars()
    for n in range(5,9):
        for d in [-1,1]:
            check(n,d,0,0)
            check(n,d,1e10,5)
        var irregular = sketch(n,1,0,0,0)
        irregular[6].x += 50
        assert not recognize(irregular,1,True).count()
        var back = sketch(n,1,0,0,0)
        back[9] = back[1]
        assert not recognize(back,1,True).count()
        var fine = sketch(n,1,0,0,0)
        assert not recognize(fine,0.04,True).count()
    # Sparse input can lose its corners in the preview filter. Keep the
    # actual pen samples available for opt-in recognition on lift only.
    var loop = PencilClosure(PencilMode.SOLID,12)
    for sides in range(5,9):
        var live = LiveInk(InkBrush(smooth=0.85))
        live.begin()
        for q in sketch(sides,1,0,1,1,2):
            assert live.append(InkSample(len(live.samples),q.x,q.y))
        var path = pencil_path(live.points,1,0.85,closure=loop,shapes=True,samples=live.samples)
        assert path.closed and path.count() == sides and path._knots[0].outgoing == BezierKind.LINE
        assert not pencil_path(live.points,1,0.85,shapes=True,samples=live.samples).closed
        var free = pencil_path(live.points,1,0,closure=loop,samples=live.samples)
        assert free.count() == len(live.points)-1
        assert free._knots[1].x == live.points[1].x
    for n in [16,32,64,300]:
        var circle = sketch(n,1,0,0,0,1)
        var oval = recognize(circle,1,True)
        assert oval.count() == 8 and oval._knots[0].outgoing == BezierKind.CUBIC
    # These 44 samples have eight radial peaks. The bowed sides should
    # stay curved even though each lies close to an octagon edge.
    var wavy = List[InkVertex]()
    for i in range(44):
        var angle = 2.85+Float64(i)*PI/22
        var noise = 8.55+Float64(i)
        wavy.append(InkVertex(105*cos(angle)+3*sin(noise),105*sin(angle)+3*cos(noise),1))
    wavy.append(wavy[0])
    var curved = recognize(wavy,1,True)
    assert curved.count() == 8 and curved._knots[0].outgoing == BezierKind.CUBIC
    var large = sketch(8,-1,0,0,170,511)
    while len(large) < MAX_SAMPLES:
        large.append(large[0])
    var start = perf_counter_ns()
    var fitted = recognize(large,1,True)
    var elapsed = perf_counter_ns()-start
    assert fitted.count() == 8 and fitted._knots[0].outgoing == BezierKind.LINE
    print("Passed regular polygons, direction, seam, noise, retraces and circles. 4096 samples ns",elapsed)
