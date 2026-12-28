"""Numeric oracles, atomic replay, bounds and large-selection scratch checks."""
from std.time import perf_counter_ns
from moxi_vector.arrange import Alignment, arrange, MAX_ARRANGE, pick_key
from moxi_vector.pick import InkSweep
from moxi_vector.visibility import InkBounds
from moxi_vector.studio import Studio, Mark, AxisPlacement
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath
import arrange_wire


def dot(mut book: Studio, x: Float64, y: Float64, size: Float64):
    var points = List[InkVertex]()
    points.append(InkVertex(x,y,size))
    book.append_mark(Mark(points^,0xDEAC00FF))


def fixture() raises -> Studio:
    var book = Studio()
    dot(book,95,60,10)
    dot(book,-20,10,20)
    var path = BezierPath()
    path.append_line(10,50)
    path.append_line(36,50)
    book.append_curve(path^,0xFF2233FF,4,0)
    var slots = List[Int]()
    slots.append(2)
    assert book.move_marks(slots,2,-3)
    return book^


def reject(mut book: Studio, data: List[UInt8]) raises:
    var revision = book.revision
    var failed = False
    try:
        arrange_wire.decode(book,data)
    except:
        failed = True
    assert failed and book.revision == revision


def main() raises:
    var slots = List[Int]()
    for i in range(3):
        slots.append(i)
    var page = InkBounds(0,0,600,400)
    for vertical in range(2):
        for kind in range(3):
            var book = fixture()
            var targets = arrange(book,slots,Alignment(kind),vertical == 1,page)
            assert book.place_axis(targets,vertical == 1)
            for i in range(3):
                var box = book.bounds(i)
                var lo = box.x0 if vertical == 0 else box.y0
                var hi = box.x1 if vertical == 0 else box.y1
                var end = Float64(600 if vertical == 0 else 400)
                var diff = lo if kind == 0 else (hi-end if kind == 2 else lo+hi-end)
                assert abs(diff) < 1e-8
            assert len(arrange(book,slots,Alignment(kind),vertical == 1,page)) == 0
            book.undo()
            assert book.offset(2).x == 2 and book.offset(2).y == -3
            book.redo()
            assert book.curves[0]._knots[0].x == 10
    var keyed = fixture()
    assert pick_key(keyed,slots,InkSweep(25,47,25,47,1)) == 2
    assert pick_key(keyed,slots,InkSweep(25,0,25,0,1)) == -1
    var key_offset = keyed.offset(2)
    var exact = arrange(keyed,slots,Alignment.GAPS,False,key=2,gap_units=13)
    assert len(exact) == 2 and keyed.place_axis(exact,False)
    assert keyed.offset(2).x == key_offset.x
    assert abs(keyed.bounds(1).x1+3) < 1e-8 and abs(keyed.bounds(0).x0-53) < 1e-8
    assert not len(arrange(keyed,slots,Alignment.GAPS,False,key=2,gap_units=13))
    keyed.undo()
    var pair: List[Int] = [0,2]
    var flush = arrange(keyed,pair,Alignment.GAPS,False,key=0)
    assert len(flush) == 1 and keyed.place_axis(flush,False)
    assert abs(keyed.bounds(2).x1-90) < 1e-8
    keyed.undo()
    var top = arrange(keyed,slots,Alignment.START,True,key=2)
    assert keyed.place_axis(top,True)
    for slot in slots:
        assert abs(keyed.bounds(slot).y0-45) < 1e-8
    assert keyed.offset(2).y == -3
    var missing = False
    try:
        _ = arrange(keyed,pair,Alignment.END,True,key=1)
    except:
        missing = True
    assert missing
    var book = fixture()
    var replay = fixture()
    var gaps = arrange(book,slots,Alignment.GAPS,False)
    # [-30,-10], [10,40], [90,100] -> [-30,-10], [25,55], [90,100]
    assert len(gaps) == 1 and gaps[0].slot == 2 and abs(gaps[0].value-17) < 1e-8
    var data = arrange_wire.encode(gaps,False)
    arrange_wire.decode(replay,data)
    assert book.place_axis(gaps,False)
    assert book.bounds(2) == replay.bounds(2)
    assert book.layers[0].visibility.cached_bounds(2) == book.bounds(2)
    assert len(arrange(book,slots,Alignment.GAPS,False)) == 0
    book.undo()
    _ = data.pop()
    reject(book,data)
    var bad = List[AxisPlacement]()
    bad.append(AxisPlacement(0,1))
    bad.append(AxisPlacement(0,2))
    reject(book,arrange_wire.encode(bad,True))
    bad[1] = AxisPlacement(1,1e11)
    reject(book,arrange_wire.encode(bad,True))
    book.layers[0].style.locked = True
    reject(book,arrange_wire.encode(gaps,False))
    book.layers[0].style.locked = False
    assert book.can_redo() and book.offset(0).x == 0
    var centers = arrange(book,slots,Alignment.CENTERS,True)
    assert len(centers) == 1 and centers[0].slot == 2 and abs(centers[0].value+15) < 1e-8
    for method in [Alignment.GAPS, Alignment.CENTERS]:
        var across = fixture()
        var plan = arrange(across,slots,method,False,page)
        assert across.place_axis(plan,False)
        assert abs(across.bounds(1).x0) < 1e-8 and abs(across.bounds(0).x1-600) < 1e-8
        var middle = across.bounds(2)
        if method == Alignment.GAPS:
            assert abs(middle.x0-290) < 1e-8 and abs(middle.x1-320) < 1e-8
        else:
            assert abs((middle.x0+middle.x1)/2-302.5) < 1e-8
        assert not len(arrange(across,slots,method,False,page))
    var overlap = Studio()
    dot(overlap,0,0,2)
    dot(overlap,4,0,1000)
    dot(overlap,6,0,1)
    dot(overlap,10,0,2)
    var four: List[Int] = [0,1,2,3]
    var refused = False
    try:
        _ = arrange(overlap,four,Alignment.GAPS,False)
    except:
        refused = True
    assert refused and overlap.cursor == 4 and overlap.offset(1).x == 0
    # A negative gap is valid when the centers remain in order.
    var close = Studio()
    dot(close,0,0,10)
    dot(close,3,0,10)
    dot(close,10,0,10)
    assert close.place_axis(arrange(close,slots,Alignment.GAPS,False),False)
    assert abs(close.offset(1).x-2) < 1e-8
    assert len(arrange(close,slots,Alignment.GAPS,False)) == 0
    var large = Studio()
    var all_slots = List[Int]()
    for i in range(MAX_ARRANGE):
        dot(large,Float64((i*73)%1003),0,4)
        all_slots.append(i)
    var start = perf_counter_ns()
    var positions = arrange(large,all_slots,Alignment.CENTERS,False)
    var planned = perf_counter_ns()
    assert large.place_axis(positions,False)
    var stop = perf_counter_ns()
    assert large.cursor == MAX_ARRANGE+1 and len(positions) > MAX_ARRANGE-8
    assert large.offset(0).x == 0 and large.offset(1003).x > 0
    print("placements",len(positions),"plan_us",(planned-start)//1000,"commit_us",(stop-planned)//1000)
    print("Passed page, gap, center, translated curve, rejection, undo and replay")
