"""Expanded blend geometry, color rounding, direction, grouping and recovery."""
from moxi_vector.blend import blend, compatible, MAX_STEPS
from moxi_vector.bezier import BezierKind, BezierKnot, BezierPath
from moxi_vector.studio import Studio
import replica


def inputs() raises -> Studio:
    var book = Studio()
    var p = BezierPath()
    p.append_knot(BezierKnot(0,10,0,10,999,999))
    p.append_line(60,10)
    book.append_curve(p^,0x102040FF,2,0)
    var q = BezierPath()
    q.append_knot(BezierKnot(20,100,20,100,20,60,BezierKind.CUBIC))
    q.append_knot(BezierKnot(80,100,80,60,80,100))
    book.append_curve(q^,0xF0608080,8,0)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,10,10)
    return book^


def square(mut book: Studio, x: Float64) raises:
    var p = BezierPath()
    p.append_line(x,0)
    p.append_line(x+20,0)
    p.append_line(x+20,20)
    p.append_line(x,20)
    p.set_closed(True)
    book.append_curve(p^,0x112233FF,1,0,filled=True)


def rejected(book: Studio, steps: Int, phase: Int = 0) -> Bool:
    try:
        _ = blend(book,0,1,steps,False,phase)
    except:
        return True
    return False


def main() raises:
    var book = inputs()
    assert compatible(book,0,1) and not compatible(book,1,0)
    assert rejected(book,0) and rejected(book,MAX_STEPS+1) and rejected(book,1,1)
    var batch = blend(book,0,1,3)
    assert len(batch.marks) == 3
    assert batch.marks[1].color == 0x804060C0 and batch.curve_info[1].width == 5
    var s = batch.curves[1].segment(0)
    assert s.kind == BezierKind.CUBIC
    assert s.p0.x == 15 and s.p3.x == 75 and s.p1.y == 40 and s.p2.y == 40
    for i in range(11):
        var t = Float64(i)/10
        var a = book.curves[0].segment(0).at(t)
        var b = book.curves[1].segment(0).at(t)
        assert abs(s.at(t).x-(a.x+10+b.x)*0.5) < 1e-10
        assert abs(s.at(t).y-(a.y+10+b.y)*0.5) < 1e-10
    var rev = blend(book,0,1,1,True)
    assert rev.curves[0]._knots[0].x == 45 and rev.curves[0]._knots[1].x == 45
    var data = replica.encode(batch,0)
    book.append_group(batch^,0)
    assert book.visible_count() == 5
    book.undo()
    assert book.visible_count() == 2
    book.redo()
    assert book.visible_count() == 5
    var replay = inputs()
    replica.decode(replay,data)
    for i in range(2,5):
        assert replay.curves[i]._knots == book.curves[i]._knots
        assert replay.path_paint(i) == book.path_paint(i)
    var shapes = Studio()
    square(shapes,0)
    square(shapes,100)
    assert rejected(shapes,1,2) and shapes.visible_count() == 2
    var diamond = blend(shapes,0,1,1,False,1)
    assert diamond.curves[0].closed and diamond.marks[0].filled
    assert diamond.curves[0]._knots[0].x == 60 and diamond.curves[0]._knots[1].y == 10
    assert diamond.curves[0]._knots[0].outgoing == BezierKind.LINE
    square(book,0)
    assert not compatible(book,0,5)
    print("Blend open, closed, line/cubic, colors, phase, collapse, offset, undo and recovery passed")
