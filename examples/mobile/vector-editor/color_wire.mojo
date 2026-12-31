"""History stores the target set once. Replay recovers prior colors in paint order."""
from std.collections import List
from moxi_vector.wire import read_unsigned as _unsigned, append_unsigned as _put
from moxi_vector.palette import Palette, MAX_SWATCHES
from moxi_vector.studio import Studio, MAX_DRAWING_MARKS, MAX_LAYERS

comptime COLOR_SLOTS_RECORD = UInt8(13)
comptime COLOR_RANGES_RECORD = UInt8(14)
comptime PALETTE_SLOTS = UInt8(37)
comptime PALETTE_RANGES = UInt8(38)
comptime ALL_PAINT_SLOTS = UInt8(79)
comptime ALL_PAINT_RANGES = UInt8(80)
comptime PAIR_BYTES = 6
comptime COLOR_HEADER = 6
comptime MAX_RECORD = 16*1024*1024

def encode_colors(slots: List[Int], after: UInt32, layer: Int) raises -> List[UInt8]:
    if not len(slots) or len(slots)>MAX_DRAWING_MARKS or not 0 <= layer < MAX_LAYERS:
        raise Error("Invalid color selection")
    var previous = -1
    var ranges = 0
    for slot in slots:
        if slot <= previous or slot >= MAX_DRAWING_MARKS:
            raise Error("Color slots must be sorted, unique and in range")
        if slot != previous+1 or not ranges:
            ranges += 1
        previous = slot
    var packed = 8*ranges < 4*len(slots)
    var size = COLOR_HEADER + (8*ranges if packed else 4*len(slots))
    var data = List[UInt8](capacity=size)
    data.append(COLOR_RANGES_RECORD if packed else COLOR_SLOTS_RECORD)
    data.append(UInt8(layer))
    _put(data, UInt64(after), 4)
    if packed:
        var first = slots[0]
        var count = 1
        for i in range(1, len(slots)):
            if slots[i] == first+count:
                count += 1
            else:
                _put(data, UInt64(first), 4)
                _put(data, UInt64(count), 4)
                first = slots[i]
                count = 1
        _put(data, UInt64(first), 4)
        _put(data, UInt64(count), 4)
    else:
        for slot in slots:
            _put(data, UInt64(slot), 4)
    assert len(data) == size
    return data^


def encode_palette(slots: List[Int], palette: Palette) raises -> List[UInt8]:
    if not palette.ready() or not palette.changed() or len(slots) != palette.total:
        raise Error("Incomplete palette")
    # Same selection encoding as a single recolor. The header now gives
    # the number of 24-bit source/target pairs appended after the slots.
    var data = encode_colors(slots,UInt32(len(palette.rows)),palette.layer)
    if palette.extended():
        data[0] = ALL_PAINT_SLOTS if data[0] == COLOR_SLOTS_RECORD else ALL_PAINT_RANGES
    else:
        data[0] = PALETTE_SLOTS if data[0] == COLOR_SLOTS_RECORD else PALETTE_RANGES
    for row in palette.rows:
        _put(data,UInt64(row.source >> 8),3)
        _put(data,UInt64(row.target >> 8),3)
    return data^


def decode_colors(mut book: Studio, data: List[UInt8]) raises:
    if len(data) <= COLOR_HEADER or len(data)>MAX_RECORD:
        raise Error("Invalid color record length")
    var tag = data[0]
    var stride = 4
    var extra = tag == ALL_PAINT_SLOTS or tag == ALL_PAINT_RANGES
    var multi = extra or tag == PALETTE_SLOTS or tag == PALETTE_RANGES
    if tag == COLOR_RANGES_RECORD or tag == PALETTE_RANGES or tag == ALL_PAINT_RANGES:
        stride = 8
    elif tag != COLOR_SLOTS_RECORD and tag != PALETTE_SLOTS and tag != ALL_PAINT_SLOTS:
        raise Error("Unknown color record")
    var pairs = Int(_unsigned(data,2,4)) if multi else 0
    if multi and not 1 <= pairs <= MAX_SWATCHES:
        raise Error("Invalid palette length")
    var end = len(data)-pairs*PAIR_BYTES
    if end <= COLOR_HEADER or (end-COLOR_HEADER)%stride:
        raise Error("Invalid color record alignment")
    var layer = Int(data[1])
    if not book.editable(layer):
        raise Error("Color layer is hidden, locked or missing")
    var entries = (end-COLOR_HEADER)//stride
    if entries > MAX_DRAWING_MARKS:
        raise Error("Too many color entries")
    # First preflight bounds, ordering, expansion and ownership before allocating
    # the expanded slot list. No mutation on semantic or wire-format failure.
    var total = 0
    var previous_stop = -1
    for i in range(entries):
        var offset = COLOR_HEADER+i*stride
        var first = Int(_unsigned(data, offset, 4))
        var count = Int(_unsigned(data, offset+4, 4)) if stride == 8 else 1
        var stop = first+count
        if (count <= 0 or first < previous_stop or (stride == 8 and first == previous_stop)
                or stop>len(book.marks) or stop>MAX_DRAWING_MARKS
                or total+count>MAX_DRAWING_MARKS):
            raise Error("Invalid color range")
        for slot in range(first, stop):
            if book.marks[slot].hidden or book.marks[slot].layer != layer:
                raise Error("Color target is erased or belongs to another layer")
        previous_stop = stop
        total += count
    var slots = List[Int](capacity=total)
    for i in range(entries):
        var offset = COLOR_HEADER+i*stride
        var first = Int(_unsigned(data, offset, 4))
        var count = Int(_unsigned(data, offset+4, 4)) if stride == 8 else 1
        for slot in range(first, first+count):
            slots.append(slot)
    var after = UInt32(_unsigned(data, 2, 4))
    var previous = book.current_layer
    book.current_layer = layer
    try:
        if multi:
            var palette = Palette(layer,book.revision,len(book.marks),slots)
            while not palette.ready():
                book.scan_palette(slots,palette)
            if extra:
                palette.switch_paints()
                if not palette.extended():
                    raise Error("Cannot recover border and stop colors")
            if len(palette.rows) != pairs:
                raise Error("Palette count changed")
            for i in range(pairs):
                var offset = end+i*PAIR_BYTES
                if palette.rows[i].source != UInt32(_unsigned(data,offset,3)) << 8:
                    raise Error("Palette source changed")
                palette.rows[i].target = UInt32(_unsigned(data,offset+3,3)) << 8
            if not book.remap(slots,palette):
                raise Error("Cannot apply palette")
        elif not book.recolor(slots,after):
            raise Error("Cannot apply color")
    except:
        book.current_layer = previous
        raise Error("Invalid or unaffordable color edit")
