"""Original RGB assignments. Preview and history refer to stable source rows."""
from .gradient import Gradient, MAX_INTERIOR
from std.collections import List

comptime MAX_SWATCHES = 32
comptime RGB_BITS = UInt32(0xFFFFFF00)
comptime SWATCH_BITS = 5
comptime MAIN = 0
comptime BORDER = 1
comptime END = 2
comptime INTERIOR = 3
comptime MAX_PARTS = INTERIOR+MAX_INTERIOR
comptime PART_BITS = 3
comptime SLOT_SHIFT = SWATCH_BITS+PART_BITS
comptime SLOT_BITS = 20
comptime SLOT_MASK = UInt32((1 << SLOT_BITS)-1)
comptime GROUP = UInt32(1 << 31)
comptime ROW_BITS = SWATCH_BITS+1
comptime ROW_MASK = UInt64((1 << ROW_BITS)-1)
comptime PALETTE_SLICE = 16384


@always_inline
def row_width(rows: Int) -> Int:
    """Smallest whole number of bits for a zero-based palette index."""
    comptime assert MAX_SWATCHES == 32
    return 1 if rows <= 2 else 2 if rows <= 4 else 3 if rows <= 8 else 4 if rows <= 16 else 5


@fieldwise_init
struct Assignment(ImplicitlyCopyable):
    var source: UInt32
    var target: UInt32
    var count: Int
    var pinned: Bool


@always_inline
def _find(rows: List[Assignment], color: UInt32) -> Int:
    var rgb = color & RGB_BITS
    for i in range(len(rows)):
        if rows[i].source == rgb:
            return i
    return -1


def _register(mut rows: List[Assignment], color: UInt32, count: Int = 1) raises -> Int:
    var i = _find(rows,color)
    if i < 0:
        i = len(rows)
        if i == MAX_SWATCHES:
            raise Error("Too many distinct colors")
        var rgb = color & RGB_BITS
        rows.append(Assignment(rgb,rgb,0,False))
    rows[i].count += count
    return i


struct PaintChanges(ImplicitlyCopyable):
    """One zero-based row for a single change, or seven optional rows in 42 bits."""
    var count: Int
    var single: UInt32
    var rows: UInt64

    def __init__(out self):
        self.count = 0
        self.single = 0
        self.rows = 0

    @always_inline
    def take(mut self, part: Int, index: Int):
        self.count += 1
        self.single = (UInt32(part) << SWATCH_BITS) | UInt32(index)
        self.rows |= UInt64(index+1) << UInt64(ROW_BITS*part)

    @always_inline
    def append_to(self, mut words: List[UInt32], limit: Int, slot: Int) -> Bool:
        comptime assert 1+SLOT_BITS+MAX_PARTS*ROW_BITS <= 64
        comptime assert 1+SLOT_BITS+SLOT_SHIFT <= 32
        comptime assert MAX_SWATCHES == 1 << SWATCH_BITS
        comptime assert MAX_PARTS <= 1 << PART_BITS
        if not self.count:
            return True
        if len(words)+min(self.count,2) > limit:
            return False
        if self.count == 1:
            words.append((UInt32(slot) << SLOT_SHIFT) | self.single)
        else:
            # High bit tags the pair. Low SLOT_BITS identify the mark.
            words.append(GROUP | UInt32(slot) | (UInt32(self.rows >> 32) << SLOT_BITS))
            words.append(UInt32(self.rows))
        return True


struct Palette(Movable):
    var rows: List[Assignment]
    var ids: List[UInt8]  # Zero outside the selection. Otherwise one-based.
    var layer: Int
    var revision: UInt64
    var total: Int
    var next: Int
    var include_paints: Bool
    var available: Bool
    var overflow: Bool
    var alternate: List[Assignment]
    var previous: Int

    def __init__(out self, layer: Int, revision: UInt64, count: Int, slots: List[Int]) raises:
        if not len(slots) or len(slots) > count or not 0 <= slots[len(slots)-1] < count:
            raise Error("Invalid palette selection")
        self.rows = List[Assignment]()
        self.ids = List[UInt8](length=slots[len(slots)-1]+1,fill=0)
        self.layer = layer
        self.revision = revision
        self.total = len(slots)
        self.next = 0
        self.include_paints = False
        self.available = False
        self.overflow = False
        self.alternate = List[Assignment]()
        self.previous = -1

    def ready(self) -> Bool:
        return self.next == self.total

    def extended(self) -> Bool:
        return self.include_paints

    def switch_paints(mut self):
        if not self.ready() or not self.available or self.overflow:
            return
        # Shared rows keep the same edits even if the number of uses differs.
        for i in range(min(len(self.rows),len(self.alternate))):
            self.alternate[i].target = self.rows[i].target
            self.alternate[i].pinned = self.rows[i].pinned
        swap(self.rows,self.alternate)
        self.include_paints = not self.include_paints

    @always_inline
    def find(self, color: UInt32) -> Int:
        return _find(self.rows,color)

    def add_extras(mut self, outline: UInt32, ramp: Gradient):
        self.available = True
        try:
            if outline:
                _ = _register(self.alternate,outline)
            if ramp.end:
                for i in range(ramp.stops.count()):
                    _ = _register(self.alternate,ramp.stops.colors[i])
                _ = _register(self.alternate,ramp.end)
        except:
            self.overflow = True
            self.alternate.clear()

    def finish_paints(mut self):
        # Gather extras separately so a late primary still sorts before a
        # border. Combining at most 32 rows avoids a second scan of the art.
        if not self.available or self.overflow:
            return
        var combined = self.rows.copy()
        try:
            for row in self.alternate:
                _ = _register(combined,row.source,row.count)
            self.alternate = combined^
        except:
            self.overflow = True
            self.alternate.clear()

    def replace(self, color: UInt32) -> UInt32:
        if color:
            var i = self.find(color)
            if i >= 0:
                return self.rows[i].target | (color & 255)
        return color

    def preview(self, slot: Int, mut outline: UInt32, mut ramp: Gradient):
        if not self.extended() or not self.ready() or not 0 <= slot < len(self.ids) or not self.ids[slot]:
            return
        outline = self.replace(outline)
        if ramp.end:
            ramp.end = self.replace(ramp.end)
            for i in range(ramp.stops.count()):
                ramp.stops.colors[i] = self.replace(ramp.stops.colors[i])

    def add(mut self, slot: Int, color: UInt32) raises:
        if self.ready() or not self.previous < slot < len(self.ids):
            raise Error("Invalid palette slot order")
        var i = _register(self.rows,color)
        self.ids[slot] = UInt8(i+1)
        self.next += 1
        self.previous = slot

    def paint(self, slot: Int, color: UInt32) -> UInt32:
        if not self.ready() or not 0 <= slot < len(self.ids) or not self.ids[slot]:
            return color
        return self.rows[Int(self.ids[slot])-1].target | (color & 255)

    def changed(self) -> Bool:
        for row in self.rows:
            if row.source != row.target:
                return True
        return False

    def unlocked(self) -> Int:
        var n = 0
        for row in self.rows:
            if not row.pinned:
                n += 1
        return n

    def rotate(mut self):
        # Each unlocked row gets the next unlocked assignment, wrapping once.
        var first = -1
        var last = -1
        var saved = UInt32(0)
        for i in range(len(self.rows)):
            if self.rows[i].pinned:
                continue
            if first < 0:
                first = i
                saved = self.rows[i].target
            else:
                self.rows[last].target = self.rows[i].target
            last = i
        if last >= 0:
            self.rows[last].target = saved

    @always_inline
    def collect(self, mut parts: PaintChanges, mut counts: List[Int], part: Int, color: UInt32) -> Bool:
        var i = self.find(color)
        if i < 0:
            return False
        counts[i] += 1
        if self.rows[i].target != self.rows[i].source:
            parts.take(part,i)
        return True

    def counts_match(self, counts: List[Int]) -> Bool:
        for i in range(len(self.rows)):
            if counts[i] != self.rows[i].count:
                return False
        return True

    def reset(mut self):
        for i in range(len(self.alternate)):
            self.alternate[i].target = self.alternate[i].source
            self.alternate[i].pinned = False
        for i in range(len(self.rows)):
            self.rows[i].target = self.rows[i].source
            self.rows[i].pinned = False
