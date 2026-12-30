"""Check author-visible reduction separately from the derived cache."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.simplify import NodeBrush
from moxi_vector.reduce import simplify_ink, selected_ink, _selected
from moxi_vector.studio import Studio, Mark, GEOMETRY_HISTORY_BYTES
from moxi_vector.widths import WIDTH_LIMIT
from recovery import Recovery
import width_wire


def rejected(mut book: Studio, var record: List[UInt8]) raises:
    var version = book.revision
    var undo = book.can_redo()
    var cursor = book.cursor
    var failed = False
    var reader = Recovery()
    reader.has_header = True
    try:
        reader.apply(book,record^)
    except:
        failed = True
    assert failed and version == book.revision and cursor == book.cursor and undo == book.can_redo()


def main() raises:
    var points = List[InkVertex]()
    for i in range(33):
        points.append(InkVertex(Float64(i)*8,4,4+Float64(i)/4))
    var mask = simplify_ink(points,0.25)
    var small = selected_ink(points,mask)
    assert len(small) == 3 and small[0].width == 4 and small[2].width == 12
    assert small[1].width == 8 and small[1].x == 128
    var brush = NodeBrush(33)
    assert len(selected_ink(points,simplify_ink(points,1,brush.selected))) == 33
    brush.sweep(points,points[0],points[6],1)
    brush.sweep(points,points[12],points[18],1)
    brush.sweep(points,points[31],points[32],1)
    assert brush.count == 14
    var partial = simplify_ink(points,0.25,brush.selected)
    for i in range(33):
        assert _selected(partial,i) == (not brush.selected[i] or i == 16)
    var failed = False
    try:
        _ = simplify_ink(points,1,List[Bool](length=32,fill=False))
    except:
        failed = True
    assert failed
    points[4].width = -1
    failed = False
    try:
        _ = simplify_ink(points,1)
    except:
        failed = True
    assert failed
    points[4].width = 5
    points[3].width = 22
    points[5].y = 13
    points[9].x = 61
    points[12].x = points[11].x
    mask = simplify_ink(points,1)
    for i in [3,5,8,9,11,12]:
        assert _selected(mask,i)
    for i in range(33):
        points[i] = InkVertex(Float64(i),0,1)
    points[6].width = 0.1
    mask = simplify_ink(points,3)
    assert _selected(mask,6)
    points[6].width = 1
    points[3].y = 0.7
    assert _selected(simplify_ink(points,0.25),3)
    mask = simplify_ink(points,1)
    assert not _selected(mask,3)
    # Straight with linear radius variation. The actual cap can extend
    # past the tapered strip by more than the fine tolerance.
    for i in range(33):
        points[i] = InkVertex(Float64(i)*5,0,20+Float64(i)*4)
    assert len(selected_ink(points,simplify_ink(points,0.25))) == 33
    for i in range(33):
        points[i] = InkVertex(Float64(i),0,1)
    var book = Studio()
    book.append_mark(Mark(points^,0x11223388))
    var slots: List[Int] = [0]
    assert book.move_marks(slots,100,200)
    var original = Int(book.marks[0].points.unsafe_ptr())
    var record = width_wire.reduction(0,33,mask)
    assert len(record) == 14
    var bad = record.copy()
    bad[9] = 0
    rejected(book,bad^)
    bad = record.copy()
    bad[13] |= 128
    rejected(book,bad^)
    bad = record.copy()
    bad[13] = 0
    rejected(book,bad^)
    rejected(book,width_wire.reduction(0,34,mask))
    rejected(book,width_wire.reduction(5,33,mask))
    bad = record.copy()
    _ = bad.pop()
    rejected(book,bad^)
    var all: List[UInt8] = [255,255,255,255,1]
    rejected(book,width_wire.reduction(0,33,all))
    var few: List[UInt8] = [1,0,0,0,1]
    rejected(book,width_wire.reduction(0,33,few))
    book.layers[0].style.locked = True
    rejected(book,record.copy())
    book.layers[0].style.locked = False
    book.geometry_bytes = GEOMETRY_HISTORY_BYTES
    rejected(book,record.copy())
    book.geometry_bytes = 0
    var reader = Recovery()
    reader.has_header = True
    reader.apply(book,record.copy())
    assert len(book.marks[0].points) == 3 and book.marks[0].points.capacity() == 3
    assert book.offset(0).y == 200 and book.marks[0].color == 0x11223388
    assert book.layers[0].visibility.cached_bounds(0).y1 == book.bounds(0).y1
    book.undo()
    assert Int(book.marks[0].points.unsafe_ptr()) == original
    rejected(book,width_wire.reduction(0,33,all))
    book.redo()
    assert len(book.marks[0].points) == 3
    var full = Studio()
    var source = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT):
        source.append(InkVertex(Float64(i),5,1))
    full.append_mark(Mark(source^,0xC0FFEEFF))
    var start = perf_counter_ns()
    var plan = simplify_ink(full.marks[0].points,0.25)
    var delta = width_wire.reduction(0,WIDTH_LIMIT,plan)
    full.simplify_stroke(0,plan)
    var elapsed = perf_counter_ns()-start
    assert full.marks[0].points.capacity() == 3 and len(delta) == 4105
    print("32768 to 3 samples, plan, record and publish ns",elapsed,"journal bytes",len(delta))
    full.undo()
    brush = NodeBrush(WIDTH_LIMIT)
    start = perf_counter_ns()
    for i in range(256):
        var x = Float64(i)*128
        brush.sweep(full.marks[0].points,InkVertex(x,5,0),InkVertex(x+60,5,0),8)
    plan = simplify_ink(full.marks[0].points,0.25,brush.selected)
    elapsed = perf_counter_ns()-start
    assert len(selected_ink(full.marks[0].points,plan)) == WIDTH_LIMIT-brush.count+1
    print("256 pressure sweeps and local mask ns",elapsed,"touched",brush.count)
    for i in range(WIDTH_LIMIT):
        full.marks[0].points[i].y = Float64(i%2)*30
    start = perf_counter_ns()
    plan = simplify_ink(full.marks[0].points,3)
    elapsed = perf_counter_ns()-start
    assert len(selected_ink(full.marks[0].points,plan)) == WIDTH_LIMIT
    print("32768 alternating peaks, mask ns",elapsed)
