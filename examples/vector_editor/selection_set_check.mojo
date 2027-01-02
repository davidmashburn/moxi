"""Incremental set algebra with retained prior selection and stale-state rejection."""
from moxi_vector.lasso import LassoSelection
from moxi_vector.same_paint import SamePaintScan
from moxi_vector.selection_set import collect_boxes, SelectionBoxes, MAX_INDICATORS, INDICATOR_POINTS
from moxi_vector.bezier import BezierPath
from moxi_vector.selection_set import Combine, SetMerge
from moxi_vector.studio import Studio, Mark
from moxi_vector.ink import InkVertex


def subset(book: Studio, first: Int, end: Int) -> LassoSelection:
    var out_set = LassoSelection()
    for i in range(first,end):
        out_set.slots.append(i)
        out_set.bounds = out_set.bounds.union(book.bounds(i))
    return out_set^


def indicators() raises:
    var book = Studio()
    var boxes = SelectionBoxes()
    for i in range(MAX_INDICATORS + 1):
        book.append_mark(Mark([InkVertex(Float64(i),1,2)],0x142434FF))
    assert not collect_boxes(book, [0], boxes)
    assert not collect_boxes(book, subset(book,0,MAX_INDICATORS+1).slots, boxes)
    var slots = subset(book,1,MAX_INDICATORS+1)
    assert book.move_marks(slots.slots, -12.25, 89.125)
    assert collect_boxes(book, slots.slots, boxes)
    for i in range(MAX_INDICATORS):
        assert boxes[i] == book.bounds(i+1)
    var points = List[InkVertex]()
    for i in range(INDICATOR_POINTS):
        points.append(InkVertex(Float64(i),-10,1))
    var long_slot = len(book.marks)
    book.append_mark(Mark(points^,0x142434FF))
    var line = BezierPath()
    line.append_line(10,10)
    line.append_cubic(12,70,25,2,100,70)
    book.append_curve(line^,0x142434FF,2,0)
    assert collect_boxes(book, [0,long_slot], boxes)
    assert boxes[1] == book.bounds(long_slot)
    book.release_visibility()
    assert not collect_boxes(book, [0,long_slot], boxes)
    assert collect_boxes(book, [long_slot,long_slot+1], boxes)
    assert boxes[1] == book.bounds(long_slot+1)
    assert collect_boxes(book, slots.slots, boxes)
    for i in range(MAX_INDICATORS):
        assert boxes[i] == book.bounds(i+1)
    book.marks[1].hidden = True
    assert not collect_boxes(book, [0,1], boxes)
    print("Passed complete indicator sets, exact translations, object and vertex budgets")


def main() raises:
    indicators()
    var book = Studio()
    for i in range(10000):
        var points = List[InkVertex]()
        points.append(InkVertex(Float64(i),Float64(i),12))
        book.append_mark(Mark(points^,UInt32(i*256+255)))
    var old = subset(book,0,5000)
    var add = SetMerge(book,old,subset(book,2500,10000),Combine.ADD)
    assert not add.advance(book,old,1) and len(old.slots) == 5000
    while not add.advance(book,old,37):
        pass
    var combined = add.take_result()
    assert len(combined.slots) == 10000 and combined.bounds == subset(book,0,10000).bounds
    for i in range(10000):
        assert combined.slots[i] == i
    for i in range(2):
        if i:
            book.release_visibility()
        var remove = SetMerge(book,combined,subset(book,5000,10000),Combine.SUBTRACT)
        while not remove.advance(book,combined,31):
            pass
        var remaining = remove.take_result()
        assert remaining.slots == old.slots and remaining.bounds == old.bounds
    var empty = SetMerge(book,old,subset(book,0,5000),Combine.SUBTRACT)
    assert empty.advance(book,old)
    var none = empty.take_result()
    assert not len(none.slots) and none.bounds.is_empty()
    var stale = SetMerge(book,old,subset(book,2,90),Combine.SUBTRACT)
    assert not stale.advance(book,old,1)
    assert book.move_marks(old.slots,3,4)
    var refused = False
    try:
        _ = stale.advance(book,old)
    except:
        refused = True
    assert refused and len(old.slots) == 5000
    book.marks[13].hidden = True
    var all_marks = SamePaintScan(book,0,1,whole_layer=True)
    while not all_marks.advance(book,1,513,250):
        pass
    var result = all_marks.take_result(book,1)
    assert len(result.slots) == 9999 and result.slots[13] == 14
    assert result.bounds == book.bounds(0).union(book.bounds(9999))
    print("Passed 10,000-mark add, subtract, clear, stale selection and layer-wide selection")
