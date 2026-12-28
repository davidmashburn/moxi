"""One compact history entry for reflected pressure, filled and Pencil gestures."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark
from moxi_vector.symmetry import Mirror, reflect_gesture, MAX_SOURCE
from recovery import Recovery
import symmetry_wire


def spinning() raises:
    var replay = Recovery()
    replay.has_header = True
    var pen = Studio()
    var path = BezierPath()
    path.append_line(10,20)
    path.append_cubic(10,30,40,40,50,60)
    pen.append_curve(path^,0x223344FF,3,0)
    var book = Studio()
    book.append_mark(Mark([InkVertex(1,2,3)],0x123456FF,0))
    for n in range(2,9):
        var mode = Mirror.radial(n)
        var data = symmetry_wire.encode(pen,mode,0,200,300,True,10,10)
        replay.apply(book,data.copy())
        assert len(book.marks) == n+1 and book.marks[n].color == 0x123456FF
        assert book.curve_knots_used == 2*n
        for j in range(n):
            var row = Int(book.marks[j].curve)
            var v = book.curves[row]._knots[0]
            var x = v.x-10
            var y = v.y-10
            assert abs(x*x+y*y-100)<1e-9
            assert abs(v.out_x-10-2*x)<1e-9 and abs(v.out_y-10-2*y)<1e-9
            if n == 4 and j == 1:
                assert v.x == 0 and v.y == 10
            assert book.layers[0].visibility.cached_bounds(j) == book.bounds(j)
        book.undo()
        assert len(book.marks) == 1 and book.marks[0].color == 0x123456FF
        book.redo()
        assert len(book.marks) == n+1 and book.marks[n].color == 0x123456FF
        book.undo()
        var revision = book.revision
        for i in range(3):
            var bad = data.copy()
            if i == 2:
                for j in range(3,11):
                    bad[j] = 255
            else:
                bad[1] = UInt8(1 if i == 0 else 9)
            var refused = False
            try:
                replay.apply(book,bad^)
            except:
                refused = True
            assert refused and book.revision == revision and book.can_redo()
    for n in range(8192,8194):
        var source = Studio()
        var points = List[InkVertex](capacity=n)
        for i in range(n):
            points.append(InkVertex(Float64(i),100,Float64(1+i%5)))
        source.append_mark(Mark(points^,0xFF5533AA,0))
        var data = symmetry_wire.encode(source,Mirror.radial(8),0,200,300,False,0,0)
        assert len(data) == 19+16+24*n
        var failed = False
        try:
            var start = perf_counter_ns()
            replay.apply(book,data^)
            print("8-way, 8192 points incl. decode (ns)",perf_counter_ns()-start)
        except:
            failed = True
        assert failed == (n == 8193)
        if not failed:
            assert len(book.marks) == 9 and book.marks[3].points[12].x == -100
            assert book.marks[3].points[12].y == 12 and book.marks[3].points[12].width == 3
            book.undo()
        assert len(book.marks) == 1 and book.can_redo()


def main() raises:
    spinning()
    var stage = Studio()
    var points = List[InkVertex](capacity=MAX_SOURCE)
    for i in range(MAX_SOURCE):
        points.append(InkVertex(Float64(i%80),Float64(i%120),Float64(i%7+1)))
    stage.append_mark(Mark(points^,0xFF5555AA,0))
    var data = symmetry_wire.encode(stage,Mirror.BOTH,0,200,300)
    assert len(data) == 19+16+MAX_SOURCE*24
    var start = perf_counter_ns()
    reflect_gesture(stage,Mirror.BOTH,200,300)
    print("Four-way expansion, 16384 samples (ns)",perf_counter_ns()-start)
    var book = Studio()
    book.append_group(stage^,0)
    var replay = Recovery()
    replay.has_header = True
    var recovered = Studio()
    replay.apply(recovered,data.copy())
    assert len(book.marks) == 4 and len(recovered.marks) == 4
    for j in range(4):
        ref stroke = book.marks[j]
        assert stroke.color == 0xFF5555AA and len(stroke.points) == MAX_SOURCE
        for i in range(MAX_SOURCE):
            ref v = stroke.points[i]
            ref w = recovered.marks[j].points[i]
            assert v.width == Float64(i%7+1) and v.width == w.width and v.x == w.x and v.y == w.y
            assert v.x == Float64((200-i%80) if j%2 else i%80)
            assert v.y == Float64((300-i%120) if j>=2 else i%120)
    book.undo()
    assert not len(book.marks) and book.can_redo()
    var revision = book.revision
    for i in range(6):
        var bad = data.copy()
        if i == 0:
            bad[1] = 0
        elif i == 1:
            bad[1] = 4
        elif i == 2:
            bad[2] = 99
        elif i == 3:
            for j in range(3,11):
                bad[j] = 255
        elif i == 4:
            _ = bad.pop()
        else:
            book.layers[0].style.locked = True
        var failed = False
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        book.layers[0].style.locked = False
        assert failed and book.can_redo() and book.revision == revision and not len(book.marks)
    book.redo()
    assert len(book.marks) == 4
    var pen = Studio()
    var path = BezierPath()
    path.append_line(10,20)
    path.append_cubic(10,30,40,40,50,60)
    pen.append_curve(path^,0x223344FF,3,0)
    replay.apply(book,symmetry_wire.encode(pen,Mirror.X,0,200,300))
    assert book.curves[1]._knots[0].out_x == 190 and book.curves[1]._knots[1].in_x == 160
    assert book.curves[1]._knots[1].in_y == 40 and book.curve_info[1].width == 3
    book.undo()
    assert book.curve_knots_used == 0 and len(book.marks) == 4
    var fill = Studio()
    fill.append_mark(Mark([InkVertex(1,1,3),InkVertex(10,1,3),InkVertex(1,10,3)],0x223344AA,0,True))
    replay.apply(book,symmetry_wire.encode(fill,Mirror.Y,0,200,300))
    assert book.marks[5].filled and book.marks[5].points[2].y == 290
    assert not book.can_redo()
    print("Passed reflected pressure, Pencil controls, filled gesture, rejection, undo and recovery")
