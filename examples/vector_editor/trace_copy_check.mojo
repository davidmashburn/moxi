"""Pressure, placement, exact anchors, aborts and Pen replay for fitted copies."""
from moxi_vector.studio import Studio, Mark
from moxi_vector.ink import InkVertex
from trace_copy import TraceCopy
import base


def main() raises:
    var s = Studio()
    var points = List[InkVertex]()
    for i in range(91):
        points.append(InkVertex(Float64(i), Float64(4 + i * 2), Float64(1 + i % 5)))
    s.append_mark(Mark(points^, 0xFAC33177, 0))
    var slots: List[Int] = [0]
    var stale = TraceCopy(s, 0, 43, 2)
    while not stale.advance(s):
        pass
    assert s.move_marks(slots, 13, -4)
    var rev = s.revision
    var rejected = False
    try:
        _ = stale.prepare(s)
    except:
        rejected = True
    assert rejected and s.revision == rev and len(s.marks) == 1
    var fit = TraceCopy(s, 0, 43, 2)
    while not fit.advance(s):
        assert s.revision == rev
    var fitted = fit.prepare(s)
    assert len(s.marks) == 1 and s.revision == rev
    var expected = base.pen_payload_bytes(fitted.path)
    var anchor = fitted^.publish(s)
    assert len(base.pen_record(s,1)) == expected
    assert len(s.marks) == 2 and s.marks[1].color == 0xFAC33177
    assert s.curve_info[0].width == 4 and s.marks[0].points[0].width == 1
    assert s.marks[0].points[44].width == 5 and s.offset(0).x == 13
    var path_count = s.curves[0].count()
    var k = s.curves[0].knot(anchor)
    assert k.x == 64 and k.y == 94 and 0 < anchor < path_count-1
    assert s.curves[0].knot(0).x == 21 and s.curves[0].knot(path_count-1).y == 188
    var replay = Studio()
    base.read_pen(replay, base.pen_record(s, 1), True)
    assert replay.curves[0].knot(anchor) == k and replay.curve_info[0].width == 4
    s.undo()
    assert len(s.marks) == 1 and s.curve_knots_used == 0 and s.curve_samples_used == 0
    assert len(s.curves) == 1 and s.can_redo() and s.undone[0].curve == 0
    s.redo()
    assert s.curves[0].knot(anchor) == k and s.offset(0).y == -4
    print("Trace copy placement, pressure, revision, undo and replay passed")
