"""Measure, place and replay a mixed motif, including translated source marks."""
from std.time import perf_counter_ns
from moxi_vector.arrange import Alignment
from moxi_vector.bezier import BezierPath
from moxi_vector.gradient import Gradient
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, MAX_DOCUMENT_KNOTS
from along import Along, candidates, MAX_GEOMETRY
import replica


def main() raises:
    var book = Studio()
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(5,0)
    path.append_line(100,0)
    path.append_line(100,100)
    book.append_curve(path^,0x122334FF,1,0)
    var dot: List[InkVertex] = [InkVertex(0,0,4)]
    book.append_mark(Mark(dot^,0xEF7F2299,0))
    var tile = BezierPath()
    tile.append_line(-10,-10)
    tile.append_line(10,-10)
    tile.append_line(10,10)
    tile.append_line(-10,10)
    tile.set_closed(True)
    book.append_curve(tile^,0x225522FF,2,0,filled=True,outline=0x443322FF,
                      ramp=Gradient(0xFF0000FF,-10,0,10,0))
    var slots: List[Int] = [0,1,2]
    assert book.move_marks(slots,25,45)
    var guides = candidates(book,slots)
    assert len(guides) == 2 and guides[0] == 0 and guides[1] == 2
    var line = Along(book,slots,0)
    var batch = line.stage(book,5)
    assert len(batch.marks) == 10 and len(book.marks) == 3
    for i in range(5):
        var p = batch.marks[2*i].points[0]
        assert p.x == Float64(25+min(i,2)*50) and p.y == Float64(45+max(i-2,0)*50) and p.width == 4
    assert batch.path_paint(1).ramp == book.path_paint(2).ramp.shifted(25,45)
    assert batch.path_paint(9).ramp == Gradient(0xFF0000FF,125,135,125,155)
    assert batch.path_paint(9).outline == 0x443322FF
    var upright = line.stage(book,2,False,0,0.5)
    assert upright.path_paint(3).ramp == Gradient(0xFF0000FF,120,145,130,145)
    assert upright.path_paint(3).width == 1 and upright.marks[2].points[0].width == 2
    var group = replica.encode(batch,0)
    var cold = Studio()
    replica.decode(cold,group)
    assert len(cold.marks) == 10 and cold.path_paint(9).ramp == batch.path_paint(9).ramp
    cold.undo()
    assert cold.visible_count() == 0
    cold.redo()
    assert cold.visible_count() == 10
    # Nine anchors belong to the translated, width-expanded motif as a
    # unit. The anchor stays on the guide under both scaling and rotation.
    var box = book.bounds(2)
    for h in [Alignment.START,Alignment.CENTER,Alignment.END]:
        for v in [Alignment.START,Alignment.CENTER,Alignment.END]:
            line.attach(h,v)
            var x = box.x0 if h == Alignment.START else box.x1 if h == Alignment.END else Float64(25)
            var y = box.y0 if v == Alignment.START else box.y1 if v == Alignment.END else Float64(45)
            var t = line.placement(4,5,True,30,0.5)
            var anchor = t.point(x,y)
            assert abs(anchor.x-125)+abs(anchor.y-145) < 1e-8
    var corner = line.stage(book,2,False)
    assert corner.marks[0].points[0].x == 25+(25-box.x1)
    assert corner.marks[0].points[0].y == 45+(45-box.y1)
    var invalid = False
    try:
        line.attach(Alignment.START,Alignment.GAPS)
    except:
        invalid = True
    assert invalid and line.x == box.x1 and line.y == box.y1
    line.attach(Alignment.CENTER,Alignment.CENTER)
    assert line.x == 25 and line.y == 45
    line.distribute(50,25)
    var short = line.stage(book,5,False)
    for i in range(5):
        var p = short.marks[2*i].points[0]
        assert p.x == Float64(75+min(i,2)*25) and p.y == Float64(45+max(i-2,0)*25)
    for test in range(4):
        var failed = False
        try:
            if test == 0:
                line.distribute(60,41)
            elif test == 1:
                line.distribute(9,0)
            elif test == 2:
                line.distribute(101,0)
            else:
                line.distribute(10,-1)
        except:
            failed = True
        assert failed and line.spacing == 50 and line.shift == 25
    line.distribute(10,90)
    var end = line.placement(4,5,True,0,1).point(line.x,line.y)
    assert end.x == 125 and end.y == 145
    var ring = Along(book,slots,2)
    var first = ring.placement(0,4,True,0,1)
    var last = ring.placement(3,4,True,0,1)
    assert abs(first.angle-315) < 1e-8 and abs(last.angle-225) < 1e-8
    var point = last.point(ring.x,ring.y)
    assert abs(point.x-15)+abs(point.y-55) < 1e-9
    ring.distribute(100,75)
    for i in range(4):
        var t = ring.placement(i,4,True,0,1)
        var p = t.point(ring.x,ring.y)
        assert p.x == Float64(15 if i < 2 else 35) and p.y == Float64(55 if i == 0 or i == 3 else 35)
        if i == 1:
            assert abs(t.angle-first.angle) < 1e-8
    ring.distribute(50,100)
    var half = ring.placement(1,4,False,0,1).point(ring.x,ring.y)
    assert half.x == 25 and half.y == 35
    for test in range(4):
        var rejected = False
        try:
            if test == 0:
                _ = ring.stage(book,65)
            elif test == 1:
                _ = Along(book,slots,1)
            elif test == 2:
                var bad: List[Int] = [0,1,1]
                _ = Along(book,bad,0)
            else:
                book.curve_knots_used = MAX_DOCUMENT_KNOTS-7
                _ = Along(book,slots,0)
        except:
            rejected = True
        assert rejected
    var dense = Studio()
    var curve = BezierPath()
    curve.append_line(0,0)
    curve.append_cubic(0,300,400,300,400,0)
    dense.append_curve(curve^,0x123456FF,1,0)
    var points = List[InkVertex]()
    for i in range(MAX_GEOMETRY//64):
        points.append(InkVertex(Float64(i),0,2))
    dense.append_mark(Mark(points^,0x995566FF,0))
    var pair: List[Int] = [0,1]
    var arch = Along(dense,pair,0)
    var mid = arch.placement(1,3,True,0,1)
    var peak = mid.point(arch.x,arch.y)
    assert abs(peak.x-200)+abs(peak.y-225) < 0.01
    var start = perf_counter_ns()
    var repeats = arch.stage(dense,64)
    var elapsed = perf_counter_ns()-start
    assert len(repeats.marks) == 64 and len(repeats.marks[63].points) == 512
    print("Passed Along guide, mixed artwork, limits and replay. 32768 pressure points, staging ns",elapsed)
