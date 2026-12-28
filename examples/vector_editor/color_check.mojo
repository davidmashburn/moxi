"""RGB transaction checks against real marks, layers, history and encoded commands."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, COLOR_UNIFORM, COLOR_MIXED, COLOR_RUNS, COLOR_BUDGET_WORDS
from color_wire import encode_colors, decode_colors, COLOR_RANGES_RECORD, COLOR_SLOTS_RECORD

comptime NEW = UInt32(0xFE8748FF)


def fixture(n: Int, mixed: Bool) -> Studio:
    var book = Studio()
    for i in range(n):
        var points = List[InkVertex]()
        points.append(InkVertex(Float64(i), 30, 4))
        var rgb = UInt32(0x142E9200) if not mixed or i % 2 else UInt32(0x77334400)
        book.append_mark(Mark(points^, rgb | UInt32(i%256)))
    return book^


def reject(mut book: Studio, record: List[UInt8]) raises:
    var revision = book.revision
    var current = book.current_layer
    var first = book.marks[0].color
    var last = book.marks[len(book.marks)-1].color
    var invalid = False
    try:
        decode_colors(book, record)
    except:
        invalid = True
    assert invalid and book.revision == revision and current == book.current_layer
    assert first == book.marks[0].color and last == book.marks[len(book.marks)-1].color


def test(n: Int, mixed: Bool, step: Int, expected: Int) raises:
    var book = fixture(n, mixed)
    var slots = List[Int]()
    for i in range(0,n,step):
        slots.append(i)
    var encoded = encode_colors(slots, NEW, 0)
    if step == 1:
        assert len(encoded) == 14 and encoded[0] == COLOR_RANGES_RECORD
    else:
        assert len(encoded) == 6+len(slots)*4 and encoded[0] == COLOR_SLOTS_RECORD
    var start = perf_counter_ns()
    decode_colors(book, encoded)
    var elapsed = perf_counter_ns()-start
    assert book.color_cursor == 1 and book.colors[0].stride == expected
    for i in range(n):
        assert (book.marks[i].color & 255) == UInt32(i%256)
        assert (book.marks[i].color >> 8 == NEW >> 8) == (i%step == 0)
    print("recolor targets",len(slots),"wire bytes",len(encoded),"old color bytes",len(book.colors[0].words)*4,"replay us",elapsed//1000)
    book.undo()
    for i in range(n):
        var rgb = UInt32(0x142E9200) if not mixed or i % 2 else UInt32(0x77334400)
        assert book.marks[i].color == (rgb | UInt32(i%256))
    assert book.can_redo() and not book.color_cost
    var invalid = slots.copy()
    invalid.append(slots[0])
    assert not book.recolor(invalid, NEW) and book.can_redo()
    book.redo()
    assert not book.recolor(slots, NEW)
    book.undo()
    book.color_cost = COLOR_BUDGET_WORDS
    assert not book.recolor(slots, NEW) and book.can_redo()
    book.color_cost = 0
    slots.clear()
    slots.append(0)
    assert book.recolor(slots, UInt32(0xFF00AAFF))
    assert not book.can_redo() and len(book.colors) == 1 and len(book.colors[0].words) == 1


def main() raises:
    var n = 1000000 if len(argv()) > 1 and argv()[1] == "--million" else 256
    test(n, False, 1, COLOR_RUNS)
    test(n, True, 1, COLOR_MIXED)
    test(n, False, 3, COLOR_UNIFORM)
    test(n, True, 3, COLOR_MIXED)
    var book = fixture(6, True)
    var all_slots: List[Int] = [0,1,2,3,4,5]
    var record = encode_colors(all_slots, NEW, 0)
    for index in [0,1,6,10,13]:
        var broken = record.copy()
        broken[index] = 255
        reject(book, broken)
    var empty = record.copy()
    empty[10] = 0
    reject(book, empty)
    book.marks[5].hidden = True
    reject(book, record)
    book.marks[5].hidden = False
    book.layers[0].style.locked = True
    reject(book, record)
    print("Selection color, alpha, no-op, branch, bounds, replay and undo checks passed")
