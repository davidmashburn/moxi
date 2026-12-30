"""Sketch recognition from actual contact positions, independent of the document."""
import base
from moxi_vector.studio import Studio
from std.math import cos, sin, sqrt
from std.time import perf_counter_ns
from moxi_vector.sketch_shape import recognize, MAX_SAMPLES
from moxi_vector.bezier import BezierKind
from moxi_vector.ink import InkVertex
from moxi_vector.pencil import pencil_path, PencilClosure, PencilMode

comptime PI = 3.141592653589793


def v(x: Float64, y: Float64) -> InkVertex:
    return InkVertex(x,y,3)


def edges() raises:
    var trace: List[InkVertex] = [v(0,0),v(40,1),v(110,-2),v(200,0)]
    var plain = pencil_path(trace,1,0)
    assert plain.count() == 4
    var path = pencil_path(trace,1,0,shapes=True)
    assert path.count() == 2 and path._knots[1].x == 200 and not path.closed
    assert not recognize(trace,0.05,False).count()
    assert not recognize(trace,5,False).count()
    trace[2].y = 18
    assert not recognize(trace,1,False).count()
    assert pencil_path(trace,1,0,shapes=True)._knots == pencil_path(trace,1,0)._knots
    trace[2] = v(30,1)
    assert not recognize(trace,1,False).count()
    var bent: List[InkVertex] = [v(0,0),v(40,0),v(36,0),v(32,0),v(200,0)]
    assert not recognize(bent,1,False).count()


def polygons() raises:
    # Start halfway along a slanted side. The first corner reached is
    # repeated while the pen turns. The last side crosses the seam.
    var box: List[InkVertex] = [v(80,60),v(160,120),v(160,120),v(131,159),
                                 v(100,200),v(19,141),v(-60,80),v(0,0),v(81,61)]
    var mode = PencilClosure(PencilMode.SOLID,12)
    var path = pencil_path(box,1,0,closure=mode,shapes=True)
    assert path.closed and path.count() == 4
    var area = Float64(0)
    for i in range(4):
        var p = path._knots[i]
        var q = path._knots[(i+1)%4]
        var r = path._knots[(i+2)%4]
        assert abs((q.x-p.x)*(r.x-q.x)+(q.y-p.y)*(r.y-q.y)) < 1e-8
        area += p.x*q.y-p.y*q.x
    assert abs(area-40000) < 1e-8
    assert not pencil_path(box,1,0,shapes=True).closed
    assert not pencil_path(box,10,0,closure=mode,shapes=True).closed
    var skew: List[InkVertex] = [v(0,0),v(160,0),v(240,100),v(80,100),v(0,0)]
    assert not recognize(skew,1,True).count()
    var bow: List[InkVertex] = [v(0,0),v(160,100),v(0,100),v(160,0),v(0,0)]
    assert not recognize(bow,1,True).count()
    var triangle: List[InkVertex] = [v(0,0),v(76,99),v(150,200),v(239,98),v(330,0),v(160,1),v(0,0)]
    var tri = recognize(triangle,1,True)
    assert tri.count() == 3 and tri.closed and tri._knots[1].x == 150 and tri._knots[2].x == 330
    triangle[3].y += 30
    assert not recognize(triangle,1,True).count()


def oval(n: Int, turns: Int, ry: Float64, shift: Float64, wobble: Float64) -> List[InkVertex]:
    var trace = List[InkVertex](capacity=n+1)
    for i in range(n+1):
        var a = 2*PI*Float64(turns*i)/Float64(n)
        var x = (100+wobble*sin(13*a))*cos(a)
        var y = (ry+wobble*cos(15*a))*sin(a)
        trace.append(v(shift+0.8*x-0.6*y,shift+0.6*x+0.8*y))
    return trace^


def ovals() raises:
    for direction in [-1,1]:
        for ry in [45,100]:
            var trace = oval(64,direction,Float64(ry),1e10,0)
            for _ in range(30):
                trace.append(trace[0])
            var fit = recognize(trace,1,True)
            assert fit.closed and fit.count() == 8
            for i in range(8):
                var p = fit._knots[i]
                assert p.outgoing == BezierKind.CUBIC
                assert abs(p.x-trace[8*i].x) < 0.0001 and abs(p.y-trace[8*i].y) < 0.0001
    var coarse = oval(10,1,60,0,0)
    var divided = List[InkVertex]()
    for i in range(10):
        for j in range(16):
            var t = Float64(j)/16
            var q = v(coarse[i].x*(1-t)+coarse[i+1].x*t,coarse[i].y*(1-t)+coarse[i+1].y*t)
            divided.append(q)
            divided.append(q)
    divided.append(coarse[0])
    var a = recognize(coarse,1,True)
    var b = recognize(divided,1,True)
    assert a.count() == 8 and b.count() == 8
    for i in range(8):
        assert abs(a._knots[i].x-b._knots[i].x) < 1e-8
        assert abs(a._knots[i].y-b._knots[i].y) < 1e-8
    var stutter = List[InkVertex]()
    var circle = oval(64,1,100,0,0)
    for i in range(64):
        stutter.append(circle[i])
        stutter.append(circle[i+1])
        stutter.append(circle[i])
    stutter.append(circle[0])
    assert not recognize(stutter,1,True).count()
    var wavy = oval(120,1,50,0,2)
    assert recognize(wavy,1,True).count() == 8
    wavy[22].x += 35
    assert not recognize(wavy,1,True).count()
    assert not recognize(oval(100,2,50,0,0),1,True).count()
    var large = oval(MAX_SAMPLES-1,1,50,0,1)
    var start = perf_counter_ns()
    var result = recognize(large,1,True)
    var elapsed = perf_counter_ns()-start
    assert result.count() == 8
    var studio = Studio()
    var publish = perf_counter_ns()
    studio.append_curve(result^,0x224466FF,3,0)
    var record = base.pen_record(studio,0)
    var placed = perf_counter_ns()-publish
    assert len(record) == base.pen_payload_bytes(studio.curves[0])
    print("4096-sample oval recognition / append and encode us",elapsed//1000,placed//1000,"bytes",len(record))
    large.append(large[0])
    assert not recognize(large,1,True).count()


def main() raises:
    edges()
    polygons()
    ovals()
    print("Pencil straightening, rotated box, triangle, ovals, winding, closure and freehand fallback passed")
