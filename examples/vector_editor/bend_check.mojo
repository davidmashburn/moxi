"""An edge drag moves its touched point and preserves both endpoints."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.reshape import PathPatch, PathChange, bend_segment
from moxi_vector.studio import Studio
from moxi_vector.ink import InkSample
from nodes import Nodes, EDGE, BODY, ANCHOR, OUT_HANDLE
import path_wire


def fixture() raises -> Studio:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(300,0)
    path.append_cubic(300,120,120,300,0,300)
    path.set_closed(True)
    path._knots[0].out_y = -500
    path._knots[1].in_x = -500
    var book = Studio()
    book.append_curve(path^,0x3265B4FF,8,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,25,32)
    return book^


def near(book: Studio, edge: Int, t: Float64, x: Float64, y: Float64) raises:
    var p = book.curves[0]._segment(edge).at(t)
    assert abs(p.x-x) < 1e-6 and abs(p.y-y) < 1e-6


def main() raises:
    var book = fixture()
    var before = book.curves[0]._knots.copy()
    var n = Nodes()
    # A visible grip wins over a segment. Hit slop and threshold are screen units.
    n.slot = 0
    n.vertex = 1
    n.begin(book,InkSample(1,325,152),1)
    assert n.grip == OUT_HANDLE
    n.cancel(book)
    n.deselect()
    var cached = book.layers[0].visibility.cached_bounds(0)
    n.begin(book,InkSample(1,100,32),4)
    assert not n.drag(book,InkSample(1,100.25,32))
    assert n.drag(book,InkSample(1,100.5,32))
    assert book.layers[0].visibility.cached_bounds(0) != cached
    book.active = True
    assert not n.finish(book)
    book.active = False
    assert book.curves[0]._knots == before and book.patch_cursor == 0
    assert book.layers[0].visibility.cached_bounds(0) == cached
    n.begin(book,InkSample(1,100,32),1)
    assert n.grip == EDGE and n.insertion.segment == 0
    assert not n.drag(book,InkSample(1,101,32))
    assert n.drag(book,InkSample(1,120,62))
    near(book,0,0.25,95,30)
    assert n.drag(book,InkSample(1,130,72))
    near(book,0,0.25,105,40)
    n.cancel(book)
    assert book.curves[0]._knots == before
    n.begin(book,InkSample(1,100,32),1)
    assert n.drag(book,InkSample(1,120,62))
    assert n.finish(book)
    var after = book.curves[0]._knots.copy()
    near(book,0,0.25,95,30)
    assert after[0].outgoing == BezierKind.CUBIC
    for i in range(3):
        assert before[i].x == after[i].x and before[i].y == after[i].y
    var data = path_wire.encode(0,book.patches[0].after)
    assert len(data) == path_wire.PAIR_BYTES
    var cold = fixture()
    path_wire.decode(cold,data)
    assert cold.curves[0]._knots == after
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == after
    book.undo()
    n.deselect()
    n.begin(book,InkSample(1,25,182),1)
    assert n.grip == EDGE and n.insertion.segment == 2
    assert n.drag(book,InkSample(1,65,182))
    near(book,2,0.5,40,150)
    assert n.drag(book,InkSample(1,25,182))
    assert not n.finish(book) and book.curves[0]._knots == before
    assert book.can_redo()
    n.begin(book,InkSample(1,28,34),1)
    assert n.grip == ANCHOR
    n.cancel(book)
    n.begin(book,InkSample(1,125,132),1)
    assert n.grip == BODY
    assert not n.drag(book,InkSample(1,165,122)) and not n.finish(book)
    var edge = PathPatch.at(book.curves[0],0,PathChange.PAIR)
    assert not bend_segment(edge,0.001,40,200).valid(book.curves[0])
    var p = book.curves[0]._segment(1).at(0.5)
    n.begin(book,InkSample(1,p.x+25,p.y+32),1)
    assert n.grip == EDGE
    assert n.drag(book,InkSample(1,p.x+29,p.y+64))
    assert n.finish(book)
    near(book,1,0.5,p.x+4,p.y+32)
    assert not book.can_redo()
    print("Passed translated edge drag, cubic, seam, cancel, body, dormant handles, undo and replay")
