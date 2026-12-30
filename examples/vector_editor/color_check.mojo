"""RGB transaction checks against real marks, layers, history and encoded commands."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.gradient import Gradient
from moxi_vector.svg_import import import_svg_path
from recovery import Recovery
from color_wire import ALL_PAINT_SLOTS, ALL_PAINT_RANGES
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, COLOR_UNIFORM, COLOR_MIXED, COLOR_RUNS, COLOR_BUDGET_WORDS
from moxi_vector.studio import COLOR_DENSE, COLOR_PALETTE
from moxi_vector.palette import PaintChanges, SLOT_MASK, SLOT_SHIFT, GROUP, MAX_PARTS
from moxi_vector.color_limit import ColorLimit, can_limit, Lab, match_colors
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
    assert book.color_cost == (n+31)//32+21 and book.colors[0].cost() == book.color_cost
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


def shaded(mut book: Studio) raises:
    var path = import_svg_path("M20 20H70V80H20Z")
    var ramp = Gradient(0x112233FF,0,0,60,40)
    ramp.stops.insert(0,0.25,0x0000FFFF,0)
    ramp.stops.insert(1,0.4,0x11AA77FF,127)
    ramp.stops.insert(2,0.65,0x0000FFFF,96)
    ramp.stops.insert(3,0.9,0x112233FF)
    book.append_curve(path^,0x112233AA,3,0,True,True,0x11AA77FF,ramp)


def paint_test(n: Int) raises:
    var book = fixture(n-1,True)
    shaded(book)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
    var before = book.path_paint(n-1)
    var start = perf_counter_ns()
    var map = Palette(0,book.revision,n,slots)
    while not map.ready():
        book.scan_palette(slots,map)
    var main = perf_counter_ns()
    assert map.available and len(map.rows) == 3 and not map.extended()
    map.rows[2].target = 0xFF221100
    map.rows[2].pinned = True
    var legacy = encode_palette(slots,map)
    assert legacy[0] == PALETTE_RANGES
    var opened = perf_counter_ns()
    var uses = 0
    for i in range(10000):
        map.switch_paints()
        uses += map.rows[2].count
    var stopped = perf_counter_ns()
    assert uses == 20000
    map.switch_paints()
    assert map.ready() and map.extended()
    assert len(map.rows) == 5 and map.rows[2].count == 3 and map.rows[2].pinned
    assert map.rows[3].count == 2 and map.rows[3].source == 0x11AA7700
    assert map.rows[4].count == 2 and map.rows[4].source == 0x0000FF00
    map.rows[3].target = 0x99991100
    map.rows[3].pinned = True
    map.switch_paints()
    assert map.ready() and not map.extended() and map.rows[2].count == 1
    map.rows[2].target = map.rows[2].source
    map.switch_paints()
    assert map.rows[3].pinned and map.rows[3].target == 0x99991100
    map.rows[4].target = 0x99991100
    var data = encode_palette(slots,map)
    assert data[0] == ALL_PAINT_RANGES and len(data) == 44
    var want = before.ramp
    want.stops.colors[0] = 0x999911FF
    want.stops.colors[1] = 0x999911FF
    want.stops.colors[2] = 0x999911FF
    var preview = before
    map.preview(n-1,preview.outline,preview.ramp)
    assert preview.outline == 0x999911FF and preview.ramp == want
    var t = perf_counter_ns()
    assert book.remap(slots,map)
    var elapsed = perf_counter_ns()-t
    var after = book.path_paint(n-1)
    assert after.ramp == want and after.outline == preview.outline and after.color == before.color
    assert after.width == before.width and book.color_cost == 16+10+2
    print("All paints",n,"scan us",(main-start)//1000,"mean switch ns",(stopped-opened)//10000,
          "apply us",elapsed//1000,"history bytes",book.color_cost*4,"wire bytes",len(data))
    shaded(book)
    book.undo()
    book.undo()
    assert book.path_paint(n-1).ramp == before.ramp and book.path_paint(n-1).outline == before.outline
    book.redo()
    assert book.path_paint(n-1).ramp == want
    book.undo()
    decode_colors(book,legacy)
    assert book.path_paint(n-1).ramp == before.ramp and book.marks[n-1].color == 0xFF2211AA
    book.undo()
    map.switch_paints()
    map.reset()
    map.switch_paints()
    assert not map.changed() and map.unlocked() == 5


def sparse_paints() raises:
    var book = Studio()
    for i in range(3):
        shaded(book)
    var slots: List[Int] = [0,2]
    var map = Palette(0,book.revision,3,slots)
    book.scan_palette(slots,map)
    map.rows[0].target = 0x55117700
    var legacy = encode_palette(slots,map)
    assert legacy[0] == PALETTE_SLOTS
    map.switch_paints()
    map.rows[1].target = 0x55117700
    map.rows[2].target = 0x55117700
    var data = encode_palette(slots,map)
    assert data[0] == ALL_PAINT_SLOTS
    var before = book.path_paint(0)
    for i in range(len(data)):
        var cut = List[UInt8]()
        for j in range(i):
            cut.append(data[j])
        reject(book,cut)
    var stale = data.copy()
    stale[14] ^= 1
    reject(book,stale)
    book.layers[0].style.visible = False
    reject(book,data)
    book.layers[0].style.visible = True
    book.layers[0].style.locked = True
    reject(book,data)
    book.layers[0].style.locked = False
    book.color_cost = COLOR_BUDGET_WORDS-(16+6+4)+1
    reject(book,data)
    book.color_cost = 0
    map.rows[2].count -= 1
    assert not book.remap(slots,map) and book.path_paint(0).ramp == before.ramp
    map.rows[1].count += 1  # Same total number of changes, wrong source distribution.
    assert not book.remap(slots,map) and not book.can_redo()
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,legacy^)
    assert book.marks[0].color == 0x551177AA and book.path_paint(0).ramp == before.ramp
    book.undo()
    replay.apply(book,data^)
    assert book.path_paint(1).ramp == before.ramp and book.path_paint(1).outline == before.outline
    for i in slots:
        var p = book.path_paint(i)
        assert p.color == 0x551177AA and p.outline == 0x551177FF and p.ramp.end == 0x551177FF
        for j in range(4):
            assert p.ramp.stops.colors[j] == 0x551177FF
        assert p.ramp.stops.fades == before.ramp.stops.fades
    book.undo()
    for i in slots:
        assert book.path_paint(i).ramp == before.ramp and book.path_paint(i).outline == before.outline
    var many = fixture(MAX_SWATCHES-1,True)
    slots.clear()
    for i in range(MAX_SWATCHES-1):
        many.marks[i].color = (UInt32(i) << 8) | 255
        slots.append(i)
    shaded(many)
    slots.append(MAX_SWATCHES-1)
    var full = Palette(0,many.revision,MAX_SWATCHES,slots)
    many.scan_palette(slots,full)
    full.rows[0].target = 0x99550000
    full.rows[0].pinned = True
    full.switch_paints()
    assert full.ready() and full.overflow and not full.extended() and len(full.rows) == MAX_SWATCHES
    assert full.rows[0].pinned and many.remap(slots,full) and many.marks[0].color == 0x995500FF


def dense_paints(n: Int) raises:
    var book = Studio()
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
        shaded(book)
    var before = book.path_paint(0)
    var start = perf_counter_ns()
    var map = Palette(0,book.revision,n,slots)
    var slices = 0
    while not map.ready():
        book.scan_palette(slots,map)
        slices += 1
    map.switch_paints()
    var scanned = perf_counter_ns()
    assert map.rows[0].count == 3*n and map.rows[1].count == 2*n and map.rows[2].count == 2*n
    map.rotate()
    var data = encode_palette(slots,map)
    var t = perf_counter_ns()
    assert book.remap(slots,map)
    var applied = perf_counter_ns()
    assert book.color_cost == 22+2*n and len(data) == 32
    for i in range(n):
        var p = book.path_paint(i)
        assert p.color == 0x11AA77AA and p.outline == 0x0000FFFF and p.ramp.end == 0x11AA77FF
        assert p.ramp.stops.colors[0] == 0x112233FF and p.ramp.stops.colors[3] == 0x11AA77FF
        assert p.ramp.stops.fades == before.ramp.stops.fades
    print("Dense paints",n,"scan us",(scanned-start)//1000,"slices",slices,
          "apply us",(applied-t)//1000,"history bytes",book.color_cost*4,"wire bytes",len(data))
    book.undo()
    for i in range(n):
        assert book.path_paint(i).ramp == before.ramp and book.path_paint(i).outline == before.outline
    var replay = Recovery()
    replay.has_header = True
    var revision = book.revision
    for i in range(2,6):
        var bad = data.copy()
        bad[i] = 0 if i == 2 else 1
        var failed = False
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        assert failed and book.revision == revision and book.can_redo()
    assert data[0] == ALL_PAINT_RANGES
    replay.apply(book,data^)
    assert book.path_paint(n-1).ramp.end == 0x11AA77FF


def match_test(mut mapping: Palette):
    var choices = List[UInt32]()
    assert not match_colors(mapping,choices)
    assert not match_colors(mapping,List[UInt32](length=MAX_SWATCHES+1,fill=0))
    assert not mapping.changed()
    # Oklab puts this gray closer to white than black, despite its RGB midpoint.
    choices.append(0x000000FF)
    choices.append(0xFFFFFFFF)
    choices.append(0x000000FF)
    mapping.rows[0].target = 0x77777700
    mapping.rows[1].pinned = True
    mapping.rows[2].target = 0x00000000
    assert match_colors(mapping,choices)
    assert mapping.rows[0].target == 0xFFFFFF00 and mapping.rows[1].target == 0x08000000
    assert mapping.rows[2].target == 0 and not match_colors(mapping,choices)
    mapping.reset()
    for i in range(9):
        choices.append(UInt32(i)*0x1E071100)
    var start = perf_counter_ns()
    var checksum = UInt64(0)
    for i in range(1000):
        mapping.reset()
        _ = match_colors(mapping,choices)
        checksum += UInt64(mapping.rows[i%MAX_SWATCHES].target)
    var elapsed = perf_counter_ns()-start
    print("Match",mapping.total,"marks",len(mapping.rows),"rows",len(choices),"swatches, reset and match ns",elapsed//1000,"checksum",checksum)
    mapping.reset()


def limit_test(n: Int) raises:
    # CSS Color reference values for sRGB primaries and neutral endpoints.
    var red = Lab(0xFF000000)
    assert abs(red.light-0.62795536) < 1e-6 and abs(red.a-0.22486306) < 1e-6
    assert abs(red.b-0.12584630) < 1e-6 and abs(Lab(0).distance2(Lab(0xFFFFFF00))-1) < 1e-6
    var book = fixture(n,True)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
        book.marks[i].color = (UInt32(i%MAX_SWATCHES)*0x08000000) | UInt32(i%256)
    var map = Palette(0,book.revision,n,slots)
    while not map.ready():
        book.scan_palette(slots,map)
    match_test(map)
    assert can_limit(map)
    var start = perf_counter_ns()
    var limit = ColorLimit(map)
    var ready = perf_counter_ns()
    assert limit.count == MAX_SWATCHES and limit.minimum == 1
    var checksum = UInt64(0)
    for i in range(10000):
        limit.update(map,1+(i*17)%MAX_SWATCHES)
        checksum += UInt64(map.rows[0].target)
    var adjusted = perf_counter_ns()
    for count in range(1,MAX_SWATCHES+1):
        limit.update(map,count)
        var used = UInt32(0)
        for row in map.rows:
            used |= UInt32(1) << (row.target >> 27)
        var distinct = 0
        for i in range(MAX_SWATCHES):
            distinct += Int((used >> UInt32(i)) & 1)
        assert distinct == count
    assert not map.changed()
    limit.update(map,2)
    var data = encode_palette(slots,map)
    var t = perf_counter_ns()
    assert book.remap(slots,map)
    var elapsed = perf_counter_ns()-t
    print("Limit",n,"prepare us",(ready-start)//1000,"adjust ns",(adjusted-ready)//10000,
          "apply us",elapsed//1000,"history bytes",book.color_cost*4,"wire bytes",len(data),"checksum",checksum)
    for i in range(n):
        assert book.marks[i].color == (map.rows[i%MAX_SWATCHES].target | UInt32(i%256))
    book.undo()
    decode_colors(book,data)
    assert book.marks[n-1].color == (map.rows[(n-1)%MAX_SWATCHES].target | UInt32((n-1)%256))
    for i in range(MAX_SWATCHES):
        map.rows[i].pinned = True
    assert not can_limit(map)
    map.rows[0].pinned = False
    assert not can_limit(map)  # another pinned row already holds this replacement
    map.rows[0].target = 0xFE000000
    assert can_limit(map)
    var fixed = ColorLimit(map)
    assert fixed.minimum == 2 and len(fixed.colors) == 3
    fixed.update(map,0)
    assert fixed.count == 2 and not can_limit(map)
    fixed.update(map,40)
    assert fixed.count == 3 and map.rows[0].target == 0xFE000000
    # Equally weighted pair breaks ties in row order. One extra use reverses it.
    for i in range(MAX_SWATCHES):
        map.rows[i].target = 0xFF000000 if i%2 else 0x0000FF00
        map.rows[i].pinned = False
    var tie = ColorLimit(map)
    assert tie.colors[0] == 0x0000FF00
    map.rows[1].count += 1
    var weighted = ColorLimit(map)
    assert weighted.colors[0] == 0xFF000000


def mixed_words() raises:
    var book = Studio()
    for i in range(9):
        if i % 4 == 2:
            shaded(book)
        else:
            var dot: List[InkVertex] = [InkVertex(Float64(i),0,3)]
            book.append_mark(Mark(dot^,UInt32(0x55779966 if i % 2 else 0x11223355)))
    var slots: List[Int] = [0,1,2,3,4,5,6,7,8]
    var map = Palette(0,book.revision,9,slots)
    book.scan_palette(slots,map)
    map.switch_paints()
    for i in range(len(map.rows)):
        if map.rows[i].source != 0x55779900:
            map.rows[i].target = 0x44112200
    var data = encode_palette(slots,map)
    var before = book.path_paint(2)
    decode_colors(book,data)
    for replay in range(2):
        assert book.color_cost == 16+8+7
        for i in range(9):
            if i % 4 == 2:
                var p = book.path_paint(i)
                assert p.color == 0x441122AA and p.ramp.end == 0x441122FF
                assert p.ramp.stops.colors[3] == 0x441122FF and p.outline == 0x441122FF
            elif i % 2:
                assert book.marks[i].color == 0x55779966
            else:
                assert book.marks[i].color == 0x44112255
        book.undo()
        for i in range(9):
            if i % 4 == 2:
                assert book.path_paint(i).ramp == before.ramp
                assert book.path_paint(i).outline == before.outline and book.marks[i].color == before.color
            elif i % 2:
                assert book.marks[i].color == 0x55779966
            else:
                assert book.marks[i].color == 0x11223355
        book.redo()


def paint_subsets() raises:
    # 25 unrelated rows put the path's endpoint in the last swatch (row 32).
    var book = fixture(25,False)
    var slots = List[Int]()
    for i in range(25):
        book.marks[i].color = (UInt32(i) << 8) | 255
        slots.append(i)
    slots.append(25)
    var path = import_svg_path("M10 10H50V50H10Z")
    var ramp = Gradient(0x770000FF,0,0,50,0)
    for j in range(4):
        ramp.stops.insert(j,0.2*Float64(j+1),0x330000FF+0x11000000*UInt32(j),UInt32(63*j))
    book.append_curve(path^,0x11000099,4,0,True,True,0x220000FF,ramp)
    var before = book.path_paint(25)
    for mask in range(1 << MAX_PARTS):
        var map = Palette(0,book.revision,26,slots)
        book.scan_palette(slots,map)
        map.switch_paints()
        assert len(map.rows) == MAX_SWATCHES
        var count = 0
        var want = before
        for i in range(MAX_PARTS):
            if not (mask & (1 << i)):
                continue
            count += 1
            var color = (UInt32(i)+1) << 16
            map.rows[25+i].target = color
            if not i:
                want.color = color | 0x99
            elif i == 1:
                want.outline = color | 255
            elif i == 6:
                want.ramp.end = color | 255
            else:
                want.ramp.stops.colors[i-2] = color | 255
        if not count:
            assert not book.remap(slots,map)
            continue
        var data = encode_palette(slots,map)
        var cost = 16+2*MAX_SWATCHES+min(count,2)
        book.color_cost = COLOR_BUDGET_WORDS-cost+1
        assert not book.remap(slots,map)
        book.color_cost -= 1
        assert book.remap(slots,map) and book.color_cost == COLOR_BUDGET_WORDS
        assert book.colors[0].words.capacity() == cost-16
        book.undo()
        assert book.can_redo() and book.path_paint(25).ramp == before.ramp
        book.color_cost = 0
        book.redo()
        for replay in range(2):
            if replay:
                decode_colors(book,data)
            var actual = book.path_paint(25)
            assert actual.color == want.color and actual.outline == want.outline and actual.ramp == want.ramp
            book.undo()
            var restored = book.path_paint(25)
            assert restored.color == before.color and restored.outline == before.outline and restored.ramp == before.ramp
            assert book.color_cost == 0
    var packed = PaintChanges()
    var words = List[UInt32]()
    packed.take(MAX_PARTS-1,MAX_SWATCHES-1)
    assert packed.append_to(words,1,Int(SLOT_MASK))
    assert (words[0] >> SLOT_SHIFT) == SLOT_MASK and not (words[0] & GROUP)
    packed.take(0,MAX_SWATCHES-1)
    assert packed.append_to(words,3,Int(SLOT_MASK))
    assert (words[1] & SLOT_MASK) == SLOT_MASK and (words[1] & GROUP) != 0


def packed_palette() raises:
    # Offset the first selected slot, leave a partial word and include transparent marks.
    for rows in [1,2,3,4,5,8,9,16,17,32]:
        var group = 32 if rows <= 2 else 16 if rows <= 4 else 10 if rows <= 8 else 8 if rows <= 16 else 6
        for count in [480,481,479]:
            var book = fixture(count+6,False)
            var slots = List[Int](capacity=count)
            var original = List[UInt32]()
            var expected = List[UInt32]()
            for i in range(count+6):
                var value = book.marks[i].color
                var result = value
                if 3 <= i < count+3:
                    slots.append(i)
                    var row = (i-3)%rows
                    value = (UInt32(row+1) << 16) | UInt32(i%256)
                    result = value if row%3 == 1 else (0xFE000000 | UInt32(i%256))
                    book.marks[i].color = value
                original.append(value)
                expected.append(result)
            var map = Palette(0,book.revision,len(book.marks),slots)
            book.scan_palette(slots,map)
            for i in range(rows):
                if i%3 != 1:
                    map.rows[i].target = 0xFE000000
            var data = encode_palette(slots,map)
            var cost = 16+2*rows+1+(count+group-1)//group
            var rev = book.revision
            book.color_cost = COLOR_BUDGET_WORDS-cost+1
            assert not book.remap(slots,map)
            book.color_cost -= 1
            slots[7] = slots[6]
            assert not book.remap(slots,map)
            slots[7] += 1
            map.rows[0].count -= 1
            assert not book.remap(slots,map)
            map.rows[0].count += 1
            book.marks[37].hidden = True
            assert not book.remap(slots,map)
            book.marks[37].hidden = False
            map.ids[64] = 0
            assert not book.remap(slots,map)
            map.ids[64] = UInt8(1+61%rows)
            assert book.revision == rev and not len(book.colors)
            for i in range(count+6):
                assert book.marks[i].color == original[i]
            assert book.remap(slots,map) and book.color_cost == COLOR_BUDGET_WORDS
            assert book.colors[0].stride == COLOR_DENSE
            assert book.colors[0].words.capacity() == cost-16
            book.undo()
            assert book.color_cost == COLOR_BUDGET_WORDS-cost
            book.color_cost = 0
            for i in range(count+6):
                assert book.marks[i].color == original[i]
            book.redo()
            assert book.color_cost == cost
            for i in range(count+6):
                assert book.marks[i].color == expected[i]
            book.undo()
            decode_colors(book,data)
            assert not book.can_redo() and book.color_cost == cost
            for i in range(count+6):
                assert book.marks[i].color == expected[i]
            assert book.recolor(slots,NEW)
            book.undo()
            book.undo()
            for i in range(count+6):
                assert book.marks[i].color == original[i]
    # One changed slot in a long contiguous range should still cost one word.
    var book = fixture(300,False)
    book.marks[277].color = NEW
    var slots = List[Int]()
    for i in range(300):
        slots.append(i)
    var map = Palette(0,book.revision,300,slots)
    book.scan_palette(slots,map)
    map.rows[1].target = 0x12345600
    assert book.remap(slots,map)
    assert book.colors[0].stride == COLOR_PALETTE and book.color_cost == 21
    assert book.marks[277].color == 0x123456FF
    book.undo()
    assert book.marks[277].color == NEW

    # A saving of one word should not require rewriting 1,024 marks for 34 edits.
    # Preserve the packed fallback when that one word would block the edit.
    for changed in [34,511,512]:
        var sample = fixture(1024,False)
        var all_slots = List[Int]()
        for i in range(1024):
            all_slots.append(i)
            if i < changed:
                sample.marks[i].color = NEW
        for tight in range(2):
            var colors = Palette(0,sample.revision,1024,all_slots)
            sample.scan_palette(all_slots,colors)
            colors.rows[0].target = 0x11223300
            sample.color_cost = COLOR_BUDGET_WORDS-53 if tight else 0
            assert sample.remap(all_slots,colors)
            var dense = tight != 0 or changed == 512
            assert sample.colors[0].stride == (COLOR_DENSE if dense else COLOR_PALETTE)
            assert sample.color_cost == (COLOR_BUDGET_WORDS if tight else 53 if dense else 20+changed)
            assert sample.marks[changed-1].color == 0x112233FF
            assert sample.marks[changed].color == (0x142E9200 | UInt32(changed%256))
            assert not sample.can_redo()
            sample.undo()
            assert sample.marks[changed-1].color == NEW


def repeated_swaps(n: Int) raises:
    var book = fixture(n,True)
    var slots = List[Int](capacity=n)
    for i in range(n):
        slots.append(i)
    for turn in range(16):
        var map = Palette(0,book.revision,n,slots)
        while not map.ready():
            book.scan_palette(slots,map)
        map.rotate()
        assert book.remap(slots,map)
        assert book.color_cost == (turn+1)*(21+(n+31)//32)
    for turn in range(16):
        book.undo()
        assert book.marks[0].color == UInt32(0x142E9200 if turn%2 == 0 else 0x77334400)
    assert not book.color_cost
    for turn in range(16):
        book.redo()
        assert book.marks[0].color == UInt32(0x142E9200 if turn%2 == 0 else 0x77334400)
    print("16 palette swaps",n,"marks, history bytes",4*book.color_cost)


def history_trial(n: Int) raises:
    var book = fixture(n,False)
    for rows in [2,4,16,32,1]:
        var stride = 3 if rows == 1 else 1
        var slots = List[Int](capacity=n)
        for i in range(0,n,stride):
            slots.append(i)
            book.marks[i].color = (UInt32(i%rows+1) << 16) | UInt32(i%256)
        var map = Palette(0,book.revision,n,slots)
        while not map.ready():
            book.scan_palette(slots,map)
        for i in range(rows):
            map.rows[i].target = UInt32(rows+1+i) << 16
        var data = encode_palette(slots,map)
        var t = perf_counter_ns()
        assert book.remap(slots,map)
        var applied = perf_counter_ns()
        var charge = book.color_cost
        book.undo()
        var undone = perf_counter_ns()
        book.redo()
        var redone = perf_counter_ns()
        for i in slots:
            assert book.marks[i].color == ((UInt32(rows+1+i%rows) << 16) | UInt32(i%256))
        book.undo()
        for i in slots:
            assert book.marks[i].color == ((UInt32(i%rows+1) << 16) | UInt32(i%256))
        print("Rows",rows,"stride",stride,"apply us",(applied-t)//1000,"undo us",(undone-applied)//1000,
              "redo us",(redone-undone)//1000,"history bytes",charge*4,"wire bytes",len(data))


def main() raises:
    var n = 1000000 if len(argv()) > 1 and argv()[1] == "--million" else 256
    packed_palette()
    history_trial(n)
    repeated_swaps(n)
    mixed_words()
    paint_subsets()
    limit_test(n)
    dense_paints(65536 if n > 256 else 256)
    sparse_paints()
    paint_test(n)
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
