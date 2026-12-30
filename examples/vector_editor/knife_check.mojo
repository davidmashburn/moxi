"""Check Knife crossings, cubic controls, bounded publication and recovery."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind, encode_bezier, bezier_hit, BezierHitState
from moxi_vector.contours import reverse_direction
from moxi_vector.ink import InkVertex
from moxi_vector.gradient import Gradient
from moxi_vector.knife import slice_path
from moxi_vector.shapes import ShapeKind, shape_path
from moxi_vector.studio import Studio, Mark
from bucket import Bucket
import knife_wire


def p(x: Float64, y: Float64) -> InkVertex:
    return InkVertex(x,y,1)


def refused(path: BezierPath, blade: List[InkVertex]) -> Bool:
    try:
        _ = slice_path(path,blade,1)
    except:
        return True
    return False


def main() raises:
    var square = BezierPath()
    square.append_line(0,0)
    square.append_line(100,0)
    square.append_line(100,100)
    square.append_line(0,100)
    square.set_closed(True)
    var swipe: List[InkVertex] = [p(-20,30),p(120,30)]
    var pieces = slice_path(square,swipe,1)
    assert len(pieces) == 2 and pieces[0].count() == 4 and pieces[1].count() == 4
    assert bezier_hit(pieces[0],20,20,0,True) != bezier_hit(pieces[1],20,20,0,True)
    assert refused(square,[p(-1,45),p(50,45)])
    assert refused(square,[p(-10,0),p(200,0)])
    assert refused(square,[p(-8,-8),p(108,108),p(108,0),p(0,100)])
    var bend: List[InkVertex] = [p(-20,20),p(0,40),p(100,70),p(120,80)]
    for _ in range(2):
        var clean = slice_path(square,bend,1)
        assert len(clean) == 2 and clean[0].count() == 4 and clean[1].count() == 4
        reverse_direction(square)
    assert len(slice_path(square,[p(-20,20),p(0,40),p(120,80)],1)) == 2
    assert refused(square,[p(-20,20),p(0,40),p(-20,80),p(120,90)])
    assert refused(square,[p(-10,10),p(100,40)])
    assert refused(square,[p(0,10),p(110,40)])
    var diagonal = slice_path(square,[p(-10,-10),p(110,110)],1)
    assert len(diagonal) == 2 and diagonal[0].count() == 3 and diagonal[1].count() == 3

    var fork = BezierPath()
    fork.append_line(0,0)
    fork.append_line(100,0)
    fork.append_line(100,100)
    fork.append_line(70,100)
    fork.append_line(70,20)
    fork.append_line(30,20)
    fork.append_line(30,100)
    fork.append_line(0,100)
    fork.set_closed(True)
    for _ in range(2):
        var three = slice_path(fork,swipe,1)
        assert len(three) == 3
        assert len(slice_path(fork,[p(5,30),p(150,30)],1)) == 2
        reverse_direction(fork)
    var zig: List[InkVertex] = [p(-20,20),p(130,20),p(130,70),p(-20,70)]
    assert len(slice_path(square,zig,1)) == 3
    print("Knife anchors, reversed concavity, multiple passes and refusals passed")

    # Two crossings inside one cubic produce a cap with two editable knots.
    var arch = BezierPath()
    arch.append_line(0,0)
    arch.append_cubic(0,100,100,100,100,0)
    arch.append_line(100,-50)
    arch.append_line(0,-50)
    arch.set_closed(True)
    var pair = slice_path(arch,swipe,1)
    assert len(pair) == 2
    var top = 0 if pair[0].count() == 2 else 1
    assert pair[top].count() == 2
    var cap = pair[top].segment(0)
    assert cap.kind == BezierKind.CUBIC and abs(cap.at(0.5).y-75) < 1e-9
    assert refused(arch,[p(-20,75),p(120,75)])

    var disk = shape_path(ShapeKind.ELLIPSE,0,0,100,100,ellipse_segments=4)
    disk.even_odd = True
    assert len(slice_path(disk,[p(50,-20),p(50,120)],1)) == 2
    var ink: List[InkVertex] = [p(-20,40),p(20,65),p(55,20),p(120,63)]
    var parts = slice_path(disk,ink,1)
    assert len(parts) == 2 and parts[0].even_odd and parts[1].even_odd
    var cubics = 0
    for index in range(len(parts)):
        ref part = parts[index]
        for k in part._knots:
            cubics += Int(k.outgoing == BezierKind.CUBIC)
    assert cubics == 6
    print("Two crossings on a cubic, tangent refusal and freehand disk controls passed")

    var n = 1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [p(Float64(i%1000),Float64(i//1000))]
        book.append_mark(Mark(dot^,0x111111FF))
    var ramp = Gradient(0x335577FF,0,0,100,0)
    var original = encode_bezier(disk)
    book.append_curve(disk^,0x669911AA,3,0,True,True,0x112233FF,ramp)
    assert book.move_marks([n],100,200)
    var foreground: List[InkVertex] = [p(5,5),p(10,10)]
    book.append_mark(Mark(foreground^,0xEE55AAFF))
    var payload = knife_wire.encode(n,parts)
    var bad = payload.copy()
    _ = bad.pop()
    var failed = False
    try:
        knife_wire.decode(book,bad)
    except:
        failed = True
    assert failed and len(book.marks) == n+2 and encode_bezier(book.curves[0]) == original
    var start = perf_counter_ns()
    var stage = slice_path(book.curves[0],ink,1)
    var split = perf_counter_ns()
    book.knife(n,stage^)
    var applied = perf_counter_ns()
    assert book.marks[n+2].color == 0xEE55AAFF
    for slot in range(n,n+2):
        assert book.offset(slot).x == 100 and book.offset(slot).y == 200
        var paint = book.path_paint(slot)
        assert paint.ramp == ramp and paint.outline == 0x112233FF and paint.color == 0x669911AA
        assert encode_bezier(book.curves[Int(book.marks[slot].curve)]) == encode_bezier(parts[slot-n])
    book.undo()
    assert len(book.marks) == n+2 and encode_bezier(book.curves[0]) == original
    book.redo()
    assert book.marks[n+2].color == 0xEE55AAFF and book.offset(n+1).x == 100
    book.undo()
    knife_wire.decode(book,payload)
    assert book.marks[n+2].color == 0xEE55AAFF and not book.can_redo() and book.path_paint(n+1).ramp == ramp
    assert book.move_marks([n+1],20,0)
    assert book.offset(n+1).x == 120 and book.offset(n).x == 100
    print(n,"older marks. Knife compute / publish ns",split-start,applied-split,"journal bytes",len(payload))

    var pos = len(book.marks)
    book.append_curve(square^,0x111111FF,1,0)
    start = perf_counter_ns()
    var bucket = Bucket(book,[pos],1)
    assert bucket.paint(25,30,0xFF5522FF)
    split = perf_counter_ns()
    var batch = Studio()
    swap(batch,bucket.batch)
    book.append_group(batch^,0,True,bucket.first)
    applied = perf_counter_ns()
    assert book.marks[pos].filled and not book.marks[pos+1].filled
    book.undo()
    assert not book.marks[pos].filled
    print(n,"older marks. Bucket compute / publish ns",split-start,applied-split)
