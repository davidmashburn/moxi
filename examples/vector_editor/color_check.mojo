"""RGB transaction checks against real marks, layers, history and encoded commands."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, COLOR_UNIFORM, COLOR_MIXED, COLOR_RUNS, COLOR_BUDGET_WORDS
from moxi_vector.harmony import Harmony, adjust_rgb
from moxi_vector.palette import Palette, PALETTE_SLICE, MAX_SWATCHES
from color_wire import encode_palette, PALETTE_SLOTS, PALETTE_RANGES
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


def color_math():
    assert adjust_rgb(0xFF000000,120,0,0) == 0x00FF0000
    assert adjust_rgb(0xFF000000,-120,0,0) == 0x0000FF00
    assert adjust_rgb(0xFF000000,180,0,0) == 0x00FFFF00
    assert adjust_rgb(0xFF000000,-180,0,0) == 0x00FFFF00
    assert adjust_rgb(0xFF000000,60,-100,0) == 0x80808000
    assert adjust_rgb(0x11111100,62,100,0) == 0x11111100
    assert adjust_rgb(0x00000000,120,100,50) == 0x80808000
    assert adjust_rgb(0xFFFFFF00,-65,75,-100) == 0
    assert adjust_rgb(0x9A43CB00,19,100,100) == 0xFFFFFF00
    # Independently evaluated with colorsys.rgb_to_hls / hls_to_rgb.
    assert adjust_rgb(0x46671700,173,43,-52) == 0x14063600
    assert adjust_rgb(0x3B44D100,-163,-17,64) == 0xE0EABD00
    assert adjust_rgb(0xEC115A00,110,100,9) == 0x8AFF1500
    assert adjust_rgb(0x03020100,-73,0,72) == 0xDC95C800
    assert adjust_rgb(0xDEDFFC00,121,-63,-77) == 0x47262600


def harmony_test(n: Int) raises:
    var book = fixture(n,True)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
    var start = perf_counter_ns()
    var map = Palette(0,book.revision,n,slots)
    while not map.ready():
        book.scan_palette(slots,map)
    var opened = perf_counter_ns()
    var change = Harmony(map)
    change.saturation = 50
    change.lightness = -25
    var checksum = UInt64(0)
    for i in range(10000):
        change.hue = (i%361)-180
        change.update(map)
        checksum += UInt64(map.rows[0].target)
    var adjusted = perf_counter_ns()
    change.hue = 90
    change.update(map,1)
    assert map.rows[0].target == 0x77334400 and map.rows[1].target == 0x75085500
    change.update(map,0)
    assert map.rows[0].target == 0x566C1300 and map.rows[1].target == 0x142E9200
    map.rows[1].pinned = True
    change.update(map)
    assert map.rows[1].target == 0x142E9200
    map.rows[1].pinned = False
    change.update(map)
    assert map.rows[0].target == 0x566C1300 and map.rows[1].target == 0x75085500
    var encoded = encode_palette(slots,map)
    var t = perf_counter_ns()
    assert book.remap(slots,map)
    var elapsed = perf_counter_ns()-t
    for i in range(n):
        var value = UInt32(0x75085500) if i%2 else UInt32(0x566C1300)
        assert book.marks[i].color == (value | UInt32(i%256))
    book.undo()
    assert book.marks[0].color == 0x77334400 and book.marks[1].color == 0x142E9201
    decode_colors(book,encoded)
    assert book.marks[0].color == 0x566C1300 and book.marks[1].color == 0x75085501
    print("Harmony marks",n,"open us",(opened-start)//1000,"adjust ns",(adjusted-opened)//10000,
          "apply us",elapsed//1000,"bytes",len(encoded),"checksum",checksum)


def remap_test(n: Int) raises:
    var book = fixture(n,True)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
    var map = Palette(0,book.revision,n,slots)
    var worst = UInt64(0)
    var frames = 0
    while not map.ready():
        var t = perf_counter_ns()
        book.scan_palette(slots,map)
        worst = max(worst,UInt64(perf_counter_ns()-t))
        frames += 1
        if not map.ready():
            assert not book.remap(slots,map)
    assert frames == (n+PALETTE_SLICE-1)//PALETTE_SLICE
    assert len(map.rows) == 2 and map.rows[0].count == n//2
    assert not map.changed() and not book.remap(slots,map)
    map.rows[0].pinned = True
    map.rotate()
    assert not map.changed()
    map.reset()
    map.rotate()
    assert map.changed() and map.paint(1,book.marks[1].color) == 0x77334401
    var data = encode_palette(slots,map)
    assert len(data) == 26 and data[0] == PALETTE_RANGES
    var now = perf_counter_ns()
    assert book.remap(slots,map)
    var elapsed = perf_counter_ns()-now
    assert book.color_cost == n+20 and book.colors[0].cost() == book.color_cost
    for i in range(n):
        var target = UInt32(0x77334400) if i%2 else UInt32(0x142E9200)
        assert book.marks[i].color == (target | UInt32(i%256))
    book.undo()
    assert book.marks[1].color == 0x142E9201 and not book.color_cost
    assert not book.remap(slots,map) and book.can_redo()  # stale
    book.redo()
    assert book.marks[1].color == 0x77334401
    book.undo()
    book.current_layer = 1
    for offset in [2,5,14,20]:
        var bad = data.copy()
        bad[offset] ^= 255
        reject(book,bad)
    book.layers[0].style.locked = True
    reject(book,data)
    book.layers[0].style.locked = False
    book.color_cost = COLOR_BUDGET_WORDS
    reject(book,data)
    book.color_cost = 0
    assert book.can_redo()
    decode_colors(book,data)
    assert book.current_layer == 0 and not book.can_redo() and book.marks[1].color == 0x77334401
    print("Palette marks",n,"slices",frames,"worst us",worst//1000,"apply us",elapsed//1000,
          "history bytes",book.color_cost*4,"wire bytes",len(data))
    var subset: List[Int] = [1,4,9,15]
    var sparse = Palette(0,book.revision,n,subset)
    book.scan_palette(subset,sparse)
    sparse.rows[0].target = 0x00991100
    assert sparse.paint(3,book.marks[3].color) == book.marks[3].color
    var small = encode_palette(subset,sparse)
    assert small[0] == PALETTE_SLOTS
    decode_colors(book,small)
    assert book.marks[1].color == 0x00991101 and book.marks[3].color == 0x77334403
    assert book.marks[4].color == 0x142E9204
    book.undo()
    var full = Palette(0,book.revision,n,slots)
    for i in range(MAX_SWATCHES):
        full.add(i,UInt32(i) << 8)
    var refused = False
    try:
        full.add(MAX_SWATCHES,0x123456FF)
    except:
        refused = True
    assert refused and len(full.rows) == MAX_SWATCHES and not full.ready() and book.can_redo()


def main() raises:
    var n = 1000000 if len(argv()) > 1 and argv()[1] == "--million" else 256
    color_math()
    harmony_test(n)
    remap_test(max(n,65536))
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
