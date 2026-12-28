"""Fixed layer boundaries, hit order, history and bounded recovery."""
from moxi_vector.studio import Studio, LayerStyle, MAX_CLIP_KNOTS, CLIP_HISTORY_KNOTS
from moxi_vector.bezier import BezierPath
from moxi_vector.hit_probe import HitProbe
from recovery import Recovery, inside_record, release_record
import base


def box(mut path: BezierPath, a: Float64, b: Float64) raises:
    path.append_line(a,a)
    path.append_line(b,a)
    path.append_line(b,b)
    path.append_line(a,b)


def sample(book: Studio, x: Float64, y: Float64) raises -> Int:
    var probe = HitProbe(book,x,y)
    var loops = 0
    while not probe.advance(book,1,1):
        loops += 1
        assert loops < 20
    return probe.slot


def reject(data: List[UInt8]) raises:
    var cold = Studio()
    var failed = False
    try:
        _ = base.read_manifest(cold,data)
    except:
        failed = True
    assert failed and len(cold.layers) == 1 and not cold.clip_knots


def main() raises:
    var book = Studio()
    var base_path = BezierPath()
    box(base_path,0,500)
    base_path.closed = True
    book.append_curve(base_path^,0x334466FF,1,0,filled=True)
    var ring = BezierPath()
    box(ring,50,250)
    ring.close_loop(0)
    box(ring,100,150)
    ring.close_loop(4)
    ring.closed = True
    ring.even_odd = True
    book.append_curve(ring^,0xEE3344FF,1,0,filled=True)
    var slots: List[Int] = [1]
    assert book.move_marks(slots,20,30)
    assert book.change_layer(1,LayerStyle(True,False,100))
    var journal = Recovery()
    journal.has_header = True
    journal.apply(book,inside_record(1))
    assert book.current_layer == 2 and book.order.at(1) == 2
    assert book.clip_knots == 8 and book.layers[2].boundary.even_odd
    assert book.layers[2].boundary._knots[0].x == 70
    assert book.layers[2].boundary._knots[0].y == 80
    book.undo()
    assert book.current_layer == 0 and len(book.layers) == 2 and book.clip_knots == 0
    book.redo()
    assert book.current_layer == 2 and book.order.at(1) == 2 and book.clip_knots == 8
    var over = BezierPath()
    box(over,10,480)
    over.closed = True
    book.append_curve(over^,0x123456FF,1,2,filled=True)
    assert not book.can_draw_inside(2)
    assert sample(book,95,95) == 2 and sample(book,135,145) == 0 and sample(book,400,400) == 0
    assert book.change_layer(2,LayerStyle(False,False,50))
    assert sample(book,95,95) == 1
    book.undo()
    journal.apply(book,release_record(2))
    assert not book.layers[2].boundary.count() and sample(book,135,145) == 2
    book.undo()
    assert sample(book,135,145) == 0
    book.redo()
    assert sample(book,400,400) == 2
    book.undo()
    book.current_layer = 0
    assert book.move_marks(slots,200,200)
    assert not book.can_redo() and book.layers[2].boundary._knots[0].x == 70
    assert sample(book,95,95) == 2 and sample(book,320,320) == 1
    book.draw_inside(1)
    assert book.clip_knots == 16 and book.layers[3].boundary._knots[0].x == 270
    var data = base.manifest(book)
    var copy = Studio()
    assert base.read_manifest(copy,data) == 3
    assert copy.clip_knots == 16 and copy.layers[3].boundary.even_odd
    assert copy.layers[2].boundary._knots[0].x == 70 and copy.order.at(1) == 3
    var bad = data.copy()
    bad[15] = 4
    reject(bad)
    bad = data.copy()
    bad[len(bad)-1] ^= 1
    reject(bad)
    _ = data.pop()
    reject(data)
    var open = BezierPath()
    open.append_line(1,1)
    open.append_line(2,2)
    book.append_curve(open^,0x111111FF,1,0)
    assert not book.can_draw_inside(3)
    var huge = BezierPath()
    for i in range(MAX_CLIP_KNOTS+1):
        huge.append_line(Float64(i),Float64(i%2))
    huge.closed = True
    book.append_curve(huge^,0x111111FF,1,0)
    assert not book.can_draw_inside(4)
    book.clip_knots = CLIP_HISTORY_KNOTS-7
    assert not book.can_draw_inside(1)
    print("Passed Draw Inside, movement, order, holes, sampling, release, history, two clips, malformed frames and limits")
