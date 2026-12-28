"""Seams, orientation, stacks and recovery of outline edits."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.studio import Studio, CONTOUR_HISTORY, MAX_DOCUMENT_KNOTS, MAX_PATH_KNOTS
from moxi_vector.reshape import PathPatch, PathChange
from moxi_vector.contours import oriented
from moxi_vector.visibility import InkBounds
from recovery import Recovery
import contour_wire
import path_wire


def same_bounds(a: InkBounds, b: InkBounds):
    # Conservative extrema padding depends on the local coordinate magnitude.
    # A translated cut bakes the offset into the second path.
    assert abs(a.x0-b.x0) < 1e-12 and abs(a.y0-b.y0) < 1e-12
    assert abs(a.x1-b.x1) < 1e-12 and abs(a.y1-b.y1) < 1e-12


def fixture(closed: Bool = False) raises -> Studio:
    var path = BezierPath()
    path.append_line(0,10)
    path.append_cubic(10,60,70,30,100,10)
    path.append_line(150,40)
    path.append_cubic(210,70,250,80,300,10)
    path._knots[3].outgoing = BezierKind.CUBIC
    path._knots[3].out_y = 175
    path._knots[0].in_y = 210
    path.set_closed(closed)
    var book = Studio()
    book.append_curve(path^,0x4F87BBFF,5,0)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,25,-5)
    return book^


def rejected(mut book: Studio, var bytes: List[UInt8]) raises:
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var journal = Recovery()
    journal.has_header = True
    var failed = False
    try:
        journal.apply(book,bytes^)
    except:
        failed = True
    assert failed and book.revision == revision and book.cursor == cursor and book.can_redo() == redo


def direction(closed: Bool) raises:
    var book = fixture(closed)
    var before = book.curves[0]._knots.copy()
    var expected = fixture(closed)
    var patch = PathPatch.at(book.curves[0],2,PathChange.REVERSE)
    path_wire.decode(book,path_wire.encode(0,patch))
    for i in range(4):
        assert book.curves[0]._knots[i] == oriented(expected.curves[0],i,True)
    for i in range(book.curves[0].segment_count()):
        var a = book.curves[0]._segment(i)
        var b = expected.curves[0]._segment((6-i)%4)
        assert a.kind == b.kind
        for t in [0.0,0.25,0.75,1.0]:
            assert a.at(t).x == b.at(1-t).x and a.at(t).y == b.at(1-t).y
    assert book.patch_path(0,patch)
    assert book.curves[0]._knots == before
    book.undo()
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    book.redo()
    assert book.curves[0]._knots == before


def main() raises:
    direction(False)
    direction(True)
    var book = fixture()
    var before = book.curves[0]._knots.copy()
    var bounds = book.bounds(0)
    var samples = book.curve_samples_used
    var journal = Recovery()
    journal.has_header = True
    journal.apply(book,contour_wire.encode(0,1))
    assert book.visible_count() == 2 and book.curve_knots_used == 5
    assert book.curves[0].count() == 2 and book.curves[1].count() == 3
    assert book.curves[1]._knots[0].x == 125 and book.curves[1]._knots[0].y == 5
    assert book.curves[1]._knots[1].out_x == 235 and book.curves[1]._knots[2].in_y == 75
    same_bounds(book.bounds(0).union(book.bounds(1)),bounds)
    var cut = book.curves[1]._knots.copy()
    var ends = book.join_ends(1,0)
    assert ends == 3
    journal.apply(book,contour_wire.encode(1,0,ends))
    assert book.visible_count() == 1 and book.hidden_count == 1 and book.layers[0].erased == 1
    assert book.curves[1].count() == 4 and book.curve_knots_used == 6
    same_bounds(book.bounds(1),bounds)
    assert book.curves[1]._knots[2].out_x == 95
    assert book.curves[1]._knots[2].out_y == 25
    var joined = book.curves[1]._knots.copy()
    book.undo()
    assert book.hidden_count == 0 and book.curves[1]._knots == cut and book.visible_count() == 2
    book.undo()
    assert book.visible_count() == 1 and book.curves[0]._knots == before
    assert book.curve_samples_used == samples and book.curve_knots_used == 4
    assert book.contour_cost == 0 and book.can_redo()
    rejected(book,contour_wire.encode(0,0))
    rejected(book,contour_wire.encode(0,3))
    rejected(book,contour_wire.encode(0,1,5))
    rejected(book,contour_wire.encode(1,0,0))
    book.contour_cost = CONTOUR_HISTORY
    rejected(book,contour_wire.encode(0,2))
    book.contour_cost = 0
    book.curve_knots_used = MAX_DOCUMENT_KNOTS
    rejected(book,contour_wire.encode(0,1))
    book.curve_knots_used = 4
    book.redo()
    book.redo()
    assert book.curves[1]._knots == joined and book.hidden_count == 1
    var hits: List[Int] = [1]
    book.marks[1].hidden = True
    book.finish_erase(hits)
    assert book.visible_count() == 0
    book.undo()
    book.undo()
    assert book.visible_count() == 2 and book.hidden_count == 0
    assert book.move_marks(hits,10,0)
    assert not book.can_redo() and len(book.slots) == 0
    book.join_outlines(1,0,book.join_ends(1,0))
    assert book.curves[1].count() == 5 and book.curves[1]._knots[2].outgoing == BezierKind.LINE
    book.undo()
    book.undo()
    book.undo()
    book.cut_outline(0,2)
    assert len(book.curves) == 2 and len(book.undone) == 0 and len(book.contours) == 1
    assert book.curves[1].count() == 2 and not book.can_redo()
    var loop = fixture(True)
    var original = loop.curves[0]._knots.copy()
    loop.cut_outline(0,2)
    assert loop.visible_count() == 1 and not loop.curves[0].closed
    assert loop.curves[0].count() == 5
    for i in range(5):
        assert loop.curves[0]._knots[i] == original[(i+2)%4]
    loop.undo()
    assert loop.curves[0].closed and loop.curves[0]._knots == original
    loop.redo()
    assert not loop.curves[0].closed
    var full = Studio()
    var long = BezierPath()
    for i in range(MAX_PATH_KNOTS):
        long.append_line(Float64(i),Float64(i%2))
    long.set_closed(True)
    full.append_curve(long^,0xCCAABBFF,2,0)
    rejected(full,contour_wire.encode(0,0))
    print("Passed contour orientation, translated cuts, preserved seam, join, branches, replay and quotas")
