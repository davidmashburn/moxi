"""A mixed group is staged, replayed atomically and undone as a unit."""
from moxi_vector.studio import Studio, Mark, LayerStyle
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath
import replica


def fixture() raises -> Studio:
    var s = Studio()
    assert s.change_layer(1, LayerStyle(True, False, 50))
    var points = List[InkVertex]()
    points.append(InkVertex(8, 11, 3))
    points.append(InkVertex(22, 13, 7))
    s.append_mark(Mark(points^, 0xFAC33177, 1))
    var path = BezierPath()
    path.append_line(5, 7)
    path.append_cubic(20, 27, 25, 30, 48, 9)
    s.append_curve(path^, 0xABCDEF99, 2, 1)
    var triangle = List[InkVertex]()
    triangle.append(InkVertex(5, 6, 0))
    triangle.append(InkVertex(20, 8, 0))
    triangle.append(InkVertex(10, 12, 0))
    s.append_mark(Mark(triangle^, 0xFEAA33FF, 1, True))
    var all: List[Int] = [0, 1, 2]
    assert s.move_marks(all, 13, -4)
    return s^


def reject(mut s: Studio, data: List[UInt8]) raises:
    var rev = s.revision
    var caught = False
    try:
        replica.decode(s, data)
    except:
        caught = True
    # The undone group retains its curve for redo until a new edit branches.
    assert caught and s.revision == rev and len(s.marks) == 3 and len(s.curves) == 2
    assert s.curve_knots_used == 2 and len(s.undone) == 3
    assert len(s.layers[1].slots) == 3 and s.can_redo()


def main() raises:
    var all: List[Int] = [0, 1, 2]
    for kind in range(3):
        var document = fixture()
        var batch = replica.stage_copies(document, all, replica.Repeat(kind), 400, 500, 16)
        var wire = replica.encode(batch, 1)
        var cursor = document.cursor
        document.append_group(batch^, 1)
        assert document.cursor == cursor+1 and len(document.marks) == 6
        assert document.marks[3].points[1].width == 7 and document.marks[3].color == 0xFAC33177
        assert document.marks[4].curve == 1 and document.marks[5].filled
        var first = document.marks[3].points[0]
        var knot = document.curves[1].knot(0)
        if kind == 0:
            assert first.x == 37 and first.y == 23 and knot.out_x == 49 and knot.out_y == 39
        elif kind == 1:
            assert first.x == 379 and first.y == 7 and knot.out_x == 367 and knot.out_y == 23
        else:
            assert first.x == 21 and first.y == 493 and knot.out_x == 33 and knot.out_y == 477
        assert document.offset(3).x == 0 and document.offset(3).y == 0
        for i in range(6):
            assert document.layers[1].slots[i] == i
        document.undo()
        assert len(document.marks) == 3 and document.cursor == cursor
        for i in range(len(wire)):
            var truncated = List[UInt8](capacity=i)
            for j in range(i):
                truncated.append(wire[j])
            reject(document, truncated)
        var invalid = wire.copy()
        invalid[1] = 99
        reject(document, invalid)
        invalid = wire.copy()
        invalid.append(0)
        reject(document, invalid)
        document.redo()
        assert len(document.marks) == 6 and document.curves[1].knot(0) == knot
        document.undo()
        replica.decode(document, wire)
        assert not document.can_redo() and len(document.curves) == 2
        assert document.marks[4].curve == 1 and document.curves[1].knot(0) == knot
        var copies: List[Int] = [3, 4, 5]
        assert document.move_marks(copies, 6, -3)
        assert document.offset(3).x == 6 and document.offset(0).x == 13
        document.undo()
        document.undo()
        assert document.visible_count() == 3
        assert document.recolor(all, 0x773355FF)
        assert len(document.curves) == 1 and not document.can_redo()
    print("Mixed duplicates, both mirror axes, translated controls, replay, truncation and undo passed")
