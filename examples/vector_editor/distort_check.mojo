"""Analytic trapezoid and cubic projection checks for four-corner distortion."""
from std.math import sqrt
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind, bezier_geometry_bounds
from moxi_vector.distort import Frame, Corner, Mapping, FourCorners, distort, FIT_ERROR
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, measure_curve
from moxi_vector.gradient import Gradient
from recovery import Recovery
import simplify_wire


def trapezoid(s: Float64 = 0) -> Frame:
    return Frame(Corner(s,s),Corner(s+300,s),Corner(s+250,s+300),Corner(s+50,s+300))


def reject(path: BezierPath, frame: Frame, limit: Int = 4096) raises:
    for mode in [Mapping.PERSPECTIVE,Mapping.ENVELOPE]:
        var refused = False
        try:
            _ = distort(path,frame,mode,limit)
        except:
            refused = True
        assert refused


def diagonal() raises:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(300,300)
    var box = bezier_geometry_bounds(path)
    var frame = trapezoid()
    var perspective = FourCorners(box,frame,Mapping.PERSPECTIVE)
    var center = perspective.map(InkVertex(150,150,0))
    assert center.x == 150 and center.y == 180
    var straight = distort(path,frame,Mapping.PERSPECTIVE)
    assert straight.count() == 2 and straight._knots[0].outgoing == BezierKind.LINE
    assert straight._knots[1].x == 250 and straight._knots[1].y == 300
    var curved = distort(path,frame,Mapping.ENVELOPE)
    assert curved.count() == 2 and curved._knots[0].outgoing == BezierKind.CUBIC
    var middle = curved._segment(0).at(0.5)
    assert abs(middle.x-150) < 1e-10 and abs(middle.y-150) < 1e-10
    reject(path,Frame.rectangle(box))
    frame.c = Corner(40,40)
    reject(path,frame)
    frame.c = frame.a
    reject(path,frame)
    frame.c = Corner(51,1e-10)
    reject(path,frame)
    # A convex frame can still be unsafe for perspective. The same
    # frame has no denominator in Envelope.
    frame = trapezoid()
    frame.d = Corner(149.9995,300)
    frame.c = Corner(150.0005,300)
    assert frame.convex()
    var refused = False
    try:
        _ = distort(path,frame,Mapping.PERSPECTIVE)
    except:
        refused = True
    assert refused
    _ = distort(path,frame,Mapping.ENVELOPE)
    var flat = BezierPath()
    flat.append_line(10,30)
    flat.append_line(400,30)
    reject(flat,trapezoid())


def curved_check(mode: Mapping, shift: Float64, inset: Float64 = 50) raises:
    var path = BezierPath()
    path.append_line(shift,shift)
    path.append_cubic(shift,shift+100,shift+300,shift+200,shift+300,shift+300)
    var frame = trapezoid(shift)
    frame.c.x = shift+300-inset
    frame.d.x = shift+inset
    var ratio = 300/(300-2*inset)
    var result = distort(path,frame,mode)
    assert 2 < result.count() < 128
    reject(path,frame,2)
    var peak = Float64(0)
    var perspective = mode == Mapping.PERSPECTIVE
    # Recover the original split parameters from the monotone y coordinate.
    # The source is x=300t²(3-2t), y=300t. No production mapping in the oracle.
    for i in range(result.segment_count()):
        var s = result._segment(i)
        var y0 = s.p0.y-shift
        var y1 = s.p3.y-shift
        var a = y0/(300*ratio-(ratio-1)*y0) if perspective else y0/300
        var b = y1/(300*ratio-(ratio-1)*y1) if perspective else y1/300
        assert a < b
        for j in range(257):
            var f = Float64(j)/256
            var t = a+f*(b-a)
            var u = t*t*(3-2*t)
            var x = (300*u+inset*ratio*t)/(1+(ratio-1)*t) if perspective else (300-2*inset*t)*u+inset*t
            var y = 300*ratio*t/(1+(ratio-1)*t) if perspective else 300*t
            var p = s.at(f)
            var dx = p.x-shift-x
            var dy = p.y-shift-y
            peak = max(peak,sqrt(dx*dx+dy*dy))
    assert peak < FIT_ERROR
    print("Four corners mode",mode.value,"shift",shift,"knots",result.count(),"sampled error",peak)
    var affine = Frame(Corner(10,20),Corner(310,20),Corner(360,320),Corner(60,320))
    var exact = distort(path,affine,mode)
    assert exact.count() == 2
    assert abs(exact._knots[0].out_x-(10+50.0/3)) < 1e-9
    assert abs(exact._knots[1].in_x-(310+100.0/3)) < 1e-9


def compound() raises:
    var ring = BezierPath()
    for inset in [0,80]:
        var a = Float64(inset)
        var b = 300-a
        var start = ring.count()
        ring.append_line(a,a)
        ring.append_line(b,a)
        ring.append_line(b,b)
        ring.append_line(a,b)
        ring.close_loop(start)
    ring.set_closed(True)
    ring.even_odd = True
    var result = distort(ring,trapezoid(),Mapping.PERSPECTIVE)
    assert result.closed and result.even_odd and result.count() == 8
    result.validate_loops()
    assert result.next_index(3) == 0 and result.next_index(7) == 4
    assert abs(result._knots[4].x-100*15.0/17) < 1e-9
    var old = ring._knots.copy()
    var book = Studio()
    book.append_curve(ring^,0x22334488,6,0,True,True,0x441122FF,Gradient(0xABCDEFFF,0,0,300,0))
    assert book.move_marks([0],10,15)
    var style = book.path_paint(0)
    var recovery = Recovery()
    recovery.has_header = True
    recovery.apply(book,simplify_wire.encode(0,result,simplify_wire.WARP))
    assert book.curves[0]._knots == result._knots and book.path_paint(0) == style
    assert book.offset(0).y == 15
    book.undo()
    assert book.curves[0]._knots == old
    book.redo()
    assert book.curves[0]._knots == result._knots


def main() raises:
    diagonal()
    for mode in [Mapping.PERSPECTIVE,Mapping.ENVELOPE]:
        curved_check(mode,0)
        curved_check(mode,1e10)
    curved_check(Mapping.PERSPECTIVE,0,149)
    compound()
    var path = BezierPath()
    for i in range(4096):
        path.append_line(Float64(i),Float64(i%2)*300)
    var start = perf_counter_ns()
    var result = distort(path,trapezoid(),Mapping.PERSPECTIVE)
    var split = perf_counter_ns()
    _ = measure_curve(result,2,False)
    var end = perf_counter_ns()
    print("Four corners 4096 lines, project us",(split-start)//1000,"validate us",(end-split)//1000)
