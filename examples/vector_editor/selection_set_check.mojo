"""Incremental set algebra with retained prior selection and stale-state rejection."""
from moxi_vector.lasso import LassoSelection
from moxi_vector.same_paint import SamePaintScan
from moxi_vector.selection_set import Combine, SetMerge
from moxi_vector.studio import Studio, Mark
from moxi_vector.ink import InkVertex


def subset(book: Studio, first: Int, end: Int) -> LassoSelection:
    var out_set = LassoSelection()
    for i in range(first,end):
        out_set.slots.append(i)
        out_set.bounds = out_set.bounds.union(book.bounds(i))
    return out_set^


def main() raises:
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
