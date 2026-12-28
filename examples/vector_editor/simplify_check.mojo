"""Bounds, work slicing, real contour history and cold simplify frames."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.simplify import Simplifier, NodeBrush
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, CONTOUR_HISTORY
from recovery import Recovery
import simplify_wire


def fixture() raises -> Studio:
    var path = BezierPath()
    path.append_line(100,100)
    for i in range(1,9):
        path.append_line(100+Float64(i)*25,100+Float64(i%2)*0.75)
    path.append_line(300,280)
    path.append_line(100,280)
    path.set_closed(True)
    var book = Studio()
    book.append_curve(path^,0xB9874A88,10,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,14,-32)
    return book^


def reject(mut book: Studio, var data: List[UInt8]) raises:
    var cursor = book.cursor
    var redo = book.can_redo()
    var cold = Recovery()
    cold.has_header = True
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and book.cursor == cursor and book.can_redo() == redo


def main() raises:
    var book = fixture()
    var original = book.curves[0]._knots.copy()
    var mask = NodeBrush(len(original))
    mask.sweep(book.curves[0],InkVertex(100,100,0),InkVertex(175,100,0),8)
    mask.sweep(book.curves[0],InkVertex(275,100,0),InkVertex(275,100,0),8)
    assert mask.count == 4 and not mask.selected[0]
    var part = Simplifier(book.curves[0],1,mask.selected)
    while not part.advance(1):
        pass
    assert part.path.count() == 7 and part.passes > 1
    var indices: List[Int] = [0,4,5,6,8,9,10]
    for i in range(len(indices)):
        assert part.path._knots[i] == original[indices[i]]
    var mismatch = False
    try:
        _ = Simplifier(book.curves[0],1,[True,False])
    except:
        mismatch = True
    assert mismatch
    var fine = Simplifier(book.curves[0],0.25)
    assert not fine.advance(1)
    assert fine.advance() and fine.path.count() == 11
    var worker = Simplifier(book.curves[0],1)
    while not worker.advance(1):
        assert book.curves[0]._knots == original
    assert worker.path.closed and worker.path.count() == 4 and worker.error <= 1
    assert worker.path._knots[0] == original[0] and worker.path._knots[1] == original[8]
    var data = simplify_wire.encode(0,worker.path)
    var after = worker.path._knots.copy()
    var ready = BezierPath()
    swap(ready,worker.path)
    book.simplify_path(0,ready^)
    assert book.curve_knots_used == 4 and book.marks[0].filled
    assert book.offset(0).x == 14 and book.curves[0]._knots == after
    assert abs(book.bounds(0).x0-114) < 1e-8
    book.undo()
    assert book.curve_knots_used == 11 and book.curves[0]._knots == original
    assert book.contour_cost == 0
    book.redo()
    assert book.curves[0]._knots == after
    book.undo()
    var bad = data.copy()
    _ = bad.pop()
    reject(book,bad^)
    bad = data.copy()
    bad.append(0)
    reject(book,bad^)
    bad = data.copy()
    bad[len(bad)-1] ^= 1
    reject(book,bad^)
    book.contour_cost = CONTOUR_HISTORY
    reject(book,data.copy())
    book.contour_cost = 0
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,data.copy())
    assert not book.can_redo() and book.curves[0]._knots == after
    reject(book,data.copy())
    book.undo()
    var other = BezierPath()
    other.append_line(100,100)
    other.append_line(800,200)
    other.append_line(100,280)
    other.set_closed(True)
    reject(book,simplify_wire.encode(0,other))
    assert book.can_redo()
    var path = BezierPath()
    path.append_line(0,0)
    path.append_cubic(80,60,140,-80,200,30)
    var origin = path._segment(0)
    for _ in range(7):
        for i in range(path.segment_count()-1,-1,-1):
            _ = path.split(i,0.5)
    var local = NodeBrush(path.count())
    local.selected[1] = True
    var single = Simplifier(path,1e-6,local.selected)
    while not single.advance(8):
        pass
    assert single.path.count() == path.count()-1
    for j in range(3,path.count()):
        assert single.path._knots[j-1] == path._knots[j]
    var curve = Simplifier(path,1e-6)
    while not curve.advance(8):
        pass
    assert curve.path.count() == 2 and curve.error <= 1e-6
    for i in range(101):
        var t = Float64(i)/100
        var a = origin.at(t)
        var b = curve.path._segment(0).at(t)
        assert abs(a.x-b.x) < 1e-6 and abs(a.y-b.y) < 1e-6
    # A single pass takes out both shoulders (deviation just under 0.6).
    # Removing the peak next would cost another 0.7, exceeding 1.0 in total.
    var hills = BezierPath()
    hills.append_line(0,0)
    hills.append_line(50,0.95)
    hills.append_line(100,0.7)
    hills.append_line(150,0.95)
    hills.append_line(200,0)
    var limited = Simplifier(hills,1)
    while not limited.advance(1):
        pass
    assert limited.path.count() == 3 and 0.59 < limited.error < 0.61
    var loose = Simplifier(hills,1.4)
    assert loose.advance() and loose.path.count() == 2
    assert 1.29 < loose.error < 1.31
    var dense = BezierPath()
    for i in range(4096):
        dense.append_line(Float64(i),0)
    var region = NodeBrush(dense.count())
    var begin = Int(perf_counter_ns())
    for i in range(256):
        var x = Float64(i*16)
        region.sweep(dense,InkVertex(x,0,0),InkVertex(x+16,0,0),2)
    var spent = Int(perf_counter_ns())-begin
    assert region.count == 4094
    print("Simplify selection 256 sweeps over 4096 anchors in ns",spent)
    var scan = Simplifier(dense,0.5)
    var calls = 0
    var longest = Int(0)
    while not scan.done:
        var start = Int(perf_counter_ns())
        _ = scan.advance()
        longest = max(longest,Int(perf_counter_ns())-start)
        calls += 1
    assert scan.path.count() == 2 and scan.passes == 12 and calls <= 34
    print("Passed 4096-anchor simplify, slices",calls,"longest us",Float64(longest)/1000)
    print("Passed preview isolation, curve, corners, fill bounds, replay, history and malformed frames")
