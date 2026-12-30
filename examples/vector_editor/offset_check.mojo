"""Perpendicular distance, authored order and edit transaction checks."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.offset import parallel_path
from moxi_vector.studio import Studio, CONTOUR_HISTORY
from recovery import Recovery
import offset_wire


def refuse(p: BezierPath, distance: Int) raises:
    var failed = False
    try:
        _ = parallel_path(p,distance,4096)
    except:
        failed = True
    assert failed


def main() raises:
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(80,0)
    p.append_line(80,40)
    p.append_line(0,40)
    refuse(p,2)
    p.set_closed(True)
    for i in range(2):
        var q = parallel_path(p,8,4096)
        assert q.closed and q.count() == 4
        assert q._knots[0].x == -8 and q._knots[0].y == -8
        assert q._knots[2].x == 88 and q._knots[2].y == 48
        assert q._knots[1].x == Float64(88 if i == 0 else -8)
        var inside = parallel_path(p,-19,4096)
        assert inside._knots[2].x == 61 and inside._knots[2].y == 21
        refuse(p,-20)
        refuse(p,-48)
        refuse(p,129)
        refuse(p,0)
        var a = p._knots[1]
        p._knots[1] = p._knots[3]
        p._knots[3] = a
    var concave = BezierPath()
    concave.append_line(0,0)
    concave.append_line(120,0)
    concave.append_line(120,70)
    concave.append_line(80,70)
    concave.append_line(80,30)
    concave.append_line(40,30)
    concave.append_line(40,70)
    concave.append_line(0,70)
    concave.append_line(0,0)
    concave.set_closed(True)
    var notch = parallel_path(concave,10,4096)
    assert notch.count() == 8 and notch._knots[4].x == 70 and notch._knots[4].y == 40
    refuse(concave,21)
    refuse(concave,-16)
    concave._knots[3].outgoing = BezierKind.CUBIC
    refuse(concave,1)
    var acute = BezierPath()
    acute.append_line(0,0)
    acute.append_line(100,0)
    acute.append_line(1,1)
    acute.set_closed(True)
    refuse(acute,1)
    var tiny = BezierPath()
    tiny.append_line(0,0)
    tiny.append_line(20,0)
    tiny.append_line(20.0000002,0)
    tiny.append_line(40,0)
    tiny.append_line(40,40)
    tiny.append_line(0,40)
    tiny.set_closed(True)
    assert parallel_path(tiny,8,4096).count() == 6
    var remote = Studio()
    remote.append_curve(tiny^,0xAA7744FF,1,0)
    assert remote.move_marks([0],1e10,0)
    var prior = remote.revision
    var refused = False
    try:
        remote.offset_path(0,8,True)
    except:
        refused = True
    assert refused and remote.revision == prior and len(remote.marks) == 1
    var book = Studio()
    book.append_curve(p^,0x113355AA,4.5,0,True,True)
    assert book.move_marks([0],18,22)
    book.offset_path(0,8,False)
    assert book.curves[0]._knots[0].x == -8 and book.offset(0).x == 18
    assert book.layers[0].visibility.cached_bounds(0) == book.bounds(0)
    book.undo()
    assert book.curves[0]._knots[0].x == 0
    var rev = book.revision
    var recovery = Recovery()
    recovery.has_header = True
    var data = offset_wire.encode(0,-8,True)
    assert len(data) == 8
    for i in range(1,11):
        var bad = data.copy()
        if i < 8:
            bad[i] = 255
        elif i == 8:
            _ = bad.pop()
        elif i == 9:
            bad[5] = 0
        else:
            bad[7] = 0
            book.contour_cost = CONTOUR_HISTORY
        var failed = False
        try:
            recovery.apply(book,bad^)
        except:
            failed = True
        assert failed and book.can_redo() and book.revision == rev
    book.contour_cost = 0
    recovery.apply(book,data^)
    assert not book.can_redo() and book.curve_knots_used == 8
    assert book.curves[1]._knots[0].x == 26 and book.curves[1]._knots[0].y == 30
    assert book.path_paint(1) == book.path_paint(0)
    book.undo()
    assert len(book.marks) == 1
    book.redo()
    assert len(book.marks) == 2 and book.layers[0].visibility.cached_bounds(1) == book.bounds(1)
    print("Passed parallel paths, winding, concavity, refusal, translated copy, undo and recovery")
