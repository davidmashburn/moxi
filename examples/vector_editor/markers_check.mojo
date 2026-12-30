"""Both ends of one open stroke share the same editable outline."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, bezier_bounds
from moxi_vector.contours import reverse_direction
from moxi_vector.boolean import curved
from moxi_vector.markers import MarkerKind, Marker, Markers
from moxi_vector.stroke_style import CapStyle, StrokeStyle, styled_outline, expand_uniform
from moxi_vector.parallel import JoinStyle
from moxi_vector.studio import Studio, Mark
from recovery import Recovery
import simplify_wire


def refused(p: BezierPath, ends: Markers, capacity: Int = 4096) raises:
    var failed = False
    try:
        _ = styled_outline(p,10,StrokeStyle.round(),capacity,markers=ends)
    except:
        failed = True
    assert failed


def straight() raises:
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(300,0)
    var butt = StrokeStyle(CapStyle.BUTT,JoinStyle.MITER,4)
    for i in range(1,6):
        for scale in range(50,301,125):
            for extend in range(2):
                var m = Marker(MarkerKind(i),scale,Bool(extend))
                var ends = Markers(Marker.plain(),m)
                var q = styled_outline(p,10,butt,markers=ends)
                assert q.closed and not q.compound() and curved(q) == (m.kind == MarkerKind.CIRCLE)
                var bounds = bezier_bounds(q)
                var x = 300+(m.depth(10) if extend else 0.0)
                assert abs(bounds.x0) < 1e-8 and abs(bounds.x1-x) < 1e-8
                reverse_direction(p)
                var back = styled_outline(p,10,butt,markers=Markers(m,Marker.plain()))
                assert abs(bezier_bounds(back).x1-x) < 1e-8
                reverse_direction(p)
    var arrow = Marker(MarkerKind.ARROW,100,False)
    var pair = Markers(arrow,arrow)
    var sampled = BezierPath()
    for x in range(0,301,5):
        sampled.append_line(Float64(x),0)
    var single = styled_outline(p,10,butt,markers=pair)
    assert styled_outline(sampled,10,butt,markers=pair)._knots == single._knots
    sampled.append_line(295,0)
    refused(sampled,pair)
    var corner = BezierPath()
    corner.append_line(0,0)
    corner.append_line(295,0)
    corner.append_line(300,1e-10)
    refused(corner,pair)
    refused(p,pair,6)
    refused(p,Markers(arrow,Marker(MarkerKind(-1),100,False)))
    refused(p,Markers(arrow,Marker(MarkerKind.CIRCLE,49,True)))
    var budget = 0
    var failed = False
    try:
        _ = expand_uniform(p,10,butt,4096,budget,markers=pair)
    except:
        failed = True
    assert failed
    p.append_line(300,24)
    refused(p,pair)
    p.set_closed(True)
    refused(p,pair)
    var short = BezierPath()
    short.append_line(0,0)
    short.append_line(80,0)
    refused(short,pair)
    var turn = BezierPath()
    turn.append_line(0,0)
    turn.append_cubic(0,100,0,-100,300,0)
    refused(turn,pair)


def selected(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    var p = BezierPath()
    p.append_line(20,40)
    p.append_cubic(80,40,210,140,300,140)
    var before = p._knots.copy()
    book.append_curve(p^,0x3066CC80,8,0)
    var ends = Markers(Marker(MarkerKind.DIAMOND,125,False),Marker(MarkerKind.ARROW,150,False))
    var failed = False
    try:
        _ = book.outline_stroke(0,markers=ends)
    except:
        failed = True
    assert failed
    var t = perf_counter_ns()
    var path = book.outline_stroke(n,markers=ends)
    var t1 = perf_counter_ns()
    var frame = simplify_wire.encode(n,path,simplify_wire.EXPAND)
    var size = len(frame)
    var t2 = perf_counter_ns()
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,frame^)
    var t3 = perf_counter_ns()
    assert path.closed and not path.compound() and curved(path)
    var first = False
    var last = False
    for k in path._knots:
        first |= k.x == 20 and k.y == 40
        last |= k.x == 300 and k.y == 140
    assert first and last
    assert book.marks[n].filled and book.marks[n].color == 0x3066CC80
    assert book.curves[0]._knots == path._knots
    book.undo()
    assert not book.marks[n].filled and book.curves[0]._knots == before
    book.redo()
    assert book.marks[n].filled and book.curves[0]._knots == path._knots
    print(n,"older marks. Arrow preview / encode / replay ns",t1-t,t2-t1,t3-t2,"record bytes",size)


def main() raises:
    straight()
    selected(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200)
