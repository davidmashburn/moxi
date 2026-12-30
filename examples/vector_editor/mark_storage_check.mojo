"""Table growth, hot reads, history and whole-document append costs."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.layer_slots import LayerSlots
from moxi_vector.studio import LayerStyle
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath
from moxi_vector.hit_probe import HitProbe
from moxi_vector.snap import SnapCursor
from moxi_vector.stacking import Depth
from moxi_vector.studio import MAX_DRAWING_MARKS, Mark, MarkTable, Studio
from moxi_vector.visibility import InkBounds, VisibilityCursor


def dot(i: Int) -> Mark:
    var p: List[InkVertex] = [InkVertex(Float64(i%1024),Float64(i//1024),3)]
    return Mark(p^,UInt32(i))


comptime PAGE = MarkTable.PAGE


def page_edges() raises:
    var table = MarkTable()
    assert len(table) == 0 and table.retained_bytes() == 0
    table.reserve(PAGE//2+7)
    for i in range(PAGE):
        table.append(dot(i))
    assert table.capacity() == PAGE
    var identity = table.storage_identity()
    table.reserve(3*PAGE+1)
    for i in range(PAGE,5*PAGE+1):
        table.append(dot(i))
    assert table.storage_identity() == identity
    assert table.capacity() == 6*PAGE
    var carry = dot(0)
    swap(carry,table[PAGE-1])
    swap(carry,table[PAGE])
    assert table[PAGE].color == UInt32(PAGE-1)
    swap(carry,table[PAGE])
    swap(carry,table[PAGE-1])
    for i in range(5*PAGE,0,-1):
        var row = table.pop()
        assert row.color == UInt32(i) and row.points[0].y == Float64(i//1024)
    assert len(table) == 1 and table.capacity() == PAGE
    table[0] = dot(23)
    assert table.pop().color == 23
    assert len(table) == 0
    table.append(dot(0))
    table.clear()
    assert not len(table) and not table.capacity()


def populate(mut book: Studio, first: Int, stop: Int):
    for i in range(first,stop):
        book.append_mark(dot(i))


def groups() raises:
    # Both page-aligned and shifted appends transfer ownership of every dot.
    for first in [0,PAGE-1,PAGE,PAGE+1]:
        var book = Studio()
        populate(book,0,first)
        var batch = Studio()
        var end = first+2*PAGE+3
        populate(batch,first,end)
        book.append_group(batch^,0)
        assert len(book.marks) == end and book.cursor == first+1
        for i in range(end):
            assert book.marks[i].color == UInt32(i) and book.layers[0].slots[i] == i
        book.undo()
        assert len(book.marks) == first and len(book.undone) == end-first
        assert book.marks.capacity() <= first+PAGE
        book.redo()
        assert book.undone.capacity() <= PAGE
        for i in range(end):
            assert book.marks[i].color == UInt32(i)
            assert book.marks[i].points[0].x == Float64(i%1024)
        book.undo()
        book.append_mark(dot(71))
        assert not book.can_redo() and not len(book.undone)
        assert len(book.marks) == first+1 and book.marks[first].color == 71


def edits() raises:
    var book = Studio()
    populate(book,0,PAGE)
    var other = Studio()
    populate(other,0,PAGE)
    var query = HitProbe(book,1023,3)
    var snap = SnapCursor(book,1023,3,1)
    assert snap.is_current(book) and not snap.is_current(other)
    var failed = False
    try:
        _ = query.advance(other)
    except:
        failed = True
    assert failed
    # Import can publish a curve without a history revision. A stable
    # first page must not let a query miss the new frontmost object.
    var stale = HitProbe(other,1023,3)
    var path = BezierPath()
    path.append_line(1023,3)
    path.append_line(1024,4)
    other.append_curve(path^,0x112233ff,2,0,record=False)
    assert other.revision == stale.revision and other.marks.storage_identity() == stale.owner
    failed = False
    try:
        _ = stale.advance(other)
    except:
        failed = True
    assert failed
    while not query.advance(book,1):
        pass
    assert query.slot == PAGE-1
    var storage = book.marks.storage_identity()
    book.append_mark(dot(PAGE))
    assert book.marks.storage_identity() == storage and not snap.is_current(book)
    for _ in range(100):
        book.undo()
        assert len(book.marks) == PAGE and len(book.undone) == 1
        book.redo()
        assert book.marks[PAGE].color == UInt32(PAGE)
    var selected: List[Int] = [PAGE-1]
    assert book.restack(selected,Depth.FRONT)
    assert selected[0] == PAGE and book.marks[PAGE].color == UInt32(PAGE-1)
    book.undo()
    var slots: List[Int] = [PAGE-1,PAGE]
    book.transfer(slots,1)
    assert slots[0] == PAGE+1 and slots[1] == PAGE+2
    assert book.marks[PAGE-1].hidden and book.marks[PAGE+2].layer == 1
    book.undo()
    assert book.marks[PAGE-1].color == UInt32(PAGE-1) and not book.marks[PAGE].hidden
    book.redo()
    book.undo()
    var stage = Studio()
    var all_slots = List[Int]()
    for i in range(PAGE+1):
        var row = dot(i)
        row.points[0].x += 2000
        stage.append_mark(row^)
        all_slots.append(i)
    book.replace_geometry(all_slots,stage^,0)
    ref history = book.geometry_edits[0]
    assert history.charge >= 80*history.marks.capacity()
    assert book.marks[PAGE].points[0].x == 2000
    book.undo()
    assert book.marks[PAGE].points[0].x == 0
    book.redo()
    assert book.marks[PAGE-1].points[0].x == 3023
    ref index = book.layers[0].visibility
    var outside = VisibilityCursor(index,InkBounds(-10,-10,100,100),len(book.marks))
    assert outside.next(index) == -1 and outside.fallback_rows == 0


def check_layers(book: Studio) raises:
    var counts = [0,0,0]
    for slot in range(len(book.marks)):
        var layer = book.marks[slot].layer
        var index = counts[layer]
        assert book.layers[layer].slots[index] == slot
        assert book.layers[layer].slots.position(slot) == index
        assert book.layers[(layer+1)%3].slots.position(slot) == -1
        counts[layer] += 1
    for layer in range(3):
        assert len(book.layers[layer].slots) == counts[layer]


def interleaved() raises:
    var book = Studio()
    for i in [1,2]:
        assert book.change_layer(i,LayerStyle(True,False,100))
    var n = LayerSlots.BLOCK
    for i in range(7*n):
        var mark = dot(i)
        mark.layer = i%3 if i < 3*n else (i*i+i//19)%3
        book.append_mark(mark^)
    check_layers(book)
    for _ in range(5*n):
        book.undo()
    assert len(book.marks) == 2*n
    check_layers(book)
    for _ in range(5*n):
        book.redo()
    check_layers(book)
    for _ in range(4*n+2):
        book.undo()
    var stage = Studio()
    populate(stage,0,2*n+3)
    book.append_group(stage^,1)
    assert not book.can_redo()
    check_layers(book)
    book.undo()
    check_layers(book)
    book.redo()
    check_layers(book)


def mixed() raises:
    var book = Studio()
    populate(book,0,PAGE-1)
    var frame = BezierPath()
    frame.append_line(0,0)
    frame.append_line(200,0)
    frame.append_line(200,200)
    frame.append_line(0,200)
    frame.closed = True
    book.append_curve(frame^,0x112233ff,1,0,filled=True)
    var batch = Studio()
    populate(batch,0,PAGE)
    var path = BezierPath()
    path.append_line(3,1)
    path.append_line(4,8)
    batch.append_curve(path^,0x112233ff,3,0)
    book.draw_inside(PAGE-1,batch^)
    assert book.marks[2*PAGE].curve == 1 and book.marks[2*PAGE].layer == 1
    assert book.layers[1].boundary.count() == 4
    book.undo()
    assert len(book.layers) == 1 and len(book.marks) == PAGE
    book.redo()
    assert book.marks[2*PAGE].curve == 1 and book.layers[1].slots[PAGE] == 2*PAGE
    book.undo()
    book.append_mark(dot(7))
    assert len(book.curves) == 1 and len(book.curve_info) == 1 and not book.can_redo()


def measure(count: Int, indexed: Bool):
    var book = Studio()
    var worst: Int = 0
    var where = 0
    var start = perf_counter_ns()
    for offset in range(0,count,256):
        var begin = perf_counter_ns()
        if indexed:
            for i in range(offset,min(count,offset+256)):
                book.append_mark(dot(i))
        else:
            for i in range(offset,min(count,offset+256)):
                book.marks.append(Mark(List[InkVertex](),UInt32(i)))
        var elapsed = perf_counter_ns()-begin
        if elapsed > worst:
            worst = elapsed
            where = offset
    var build = perf_counter_ns()-start
    start = perf_counter_ns()
    for i in range(count):
        book.marks[i].color ^= 255
    var recolor = perf_counter_ns()-start
    start = perf_counter_ns()
    var sum = 0
    var random = UInt32(1234567)
    for _ in range(count):
        random ^= random << 13
        random ^= random >> 17
        random ^= random << 5
        var index = Int(random % UInt32(count))
        sum += Int(book.marks[index].color ^ 255)
    var scan = perf_counter_ns()-start
    assert len(book.marks) == count and sum > 0
    assert count <= book.marks.capacity() < count+PAGE
    if count == MAX_DRAWING_MARKS:
        assert book.marks.capacity() == MAX_DRAWING_MARKS
        assert book.marks[count-1].color == UInt32((count-1)^255)
    print("rows",count,"indexed",indexed,"bytes",book.marks.retained_bytes(),
          "build",build,"worst",worst,"at",where,"edit",recolor,"reads",scan,"sum",sum)


def main() raises:
    page_edges()
    groups()
    interleaved()
    edits()
    mixed()
    print("Paged artwork, cursor ownership, mixed groups, layer changes and geometry history passed")
    if len(argv()) > 1 and argv()[1] == "--million":
        for indexed in range(2):
            measure(25,Bool(indexed))
            measure(524544,Bool(indexed))
            measure(1_000_000,Bool(indexed))
            measure(MAX_DRAWING_MARKS,Bool(indexed))
