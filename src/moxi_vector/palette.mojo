"""Original RGB assignments. Preview and history refer to stable source rows."""
from std.collections import List

comptime MAX_SWATCHES = 32
comptime RGB_BITS = UInt32(0xFFFFFF00)
comptime SWATCH_BITS = 5
comptime PALETTE_SLICE = 16384


@fieldwise_init
struct Assignment(ImplicitlyCopyable):
    var source: UInt32
    var target: UInt32
    var count: Int
    var pinned: Bool


struct Palette(Movable):
    var rows: List[Assignment]
    var ids: List[UInt8]  # Zero outside the selection. Otherwise one-based.
    var layer: Int
    var revision: UInt64
    var total: Int
    var next: Int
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
        self.previous = -1

    def ready(self) -> Bool:
        return self.next == self.total

    def add(mut self, slot: Int, color: UInt32) raises:
        if self.ready() or not self.previous < slot < len(self.ids):
            raise Error("Invalid palette slot order")
        var rgb = color & RGB_BITS
        var i = 0
        while i < len(self.rows) and self.rows[i].source != rgb:
            i += 1
        if i == len(self.rows):
            if i == MAX_SWATCHES:
                raise Error("Too many distinct colors")
            self.rows.append(Assignment(rgb,rgb,0,False))
        self.rows[i].count += 1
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

    def reset(mut self):
        for i in range(len(self.rows)):
            self.rows[i].target = self.rows[i].source
            self.rows[i].pinned = False
