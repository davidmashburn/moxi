"""Canonical mixed drawing frames. One tile of scratch data per cursor.

Keep projection and source separate. Hidden layers, out-of-page samples and
RGB behind zero alpha belong to the model, never the visible PNGs.
"""
from std.collections import Optional
from .saved_selections import SELECTION_SLOTS
from moxi.pixel_mask import LayerMask
from .mask_runs import MaskWriter, MAX_FRAME, TILE_PREFIX, UNIT
from moxi.pixel_tiles import MAX_SIDE, TILE_SIDE, TILE_BYTES
from .pixel_runs import write_tile, read_tiles, TILE_HEADER, RUN_HEADER, SAMPLES
from .pixel_table import append_table, install_table, WITH_ORIGINS, MaskQueue
from .studio import Studio, PIXEL_BUDGET
from .wire import read_unsigned as _unsigned

comptime _MIN_TILE = TILE_HEADER+RUN_HEADER+4
comptime _MAX_TILE = TILE_HEADER+SAMPLES*(RUN_HEADER+4)


struct PlaneWriter(Movable):
    var table_index: Int
    var table: List[UInt8]
    var keys: List[Int]
    var ends: List[Int]
    var plane: Int
    var mask: Optional[MaskWriter]
    var raw: Int
    var frames: Int
    var tile: Int
    var data: List[UInt8]
    var colors: List[UInt32]
    var index: Int
    var measured: Bool

    def __init__(out self, studio: Studio) raises:
        self.table_index = 0
        self.table = List[UInt8]()
        self.keys = List[Int]()
        self.ends = List[Int]()
        self.plane = 0
        self.mask = None
        self.raw = 0
        self.frames = 0
        self.tile = 0
        self.index = 0
        self.data = List[UInt8]()
        self.colors = List[UInt32]()
        self.measured = not studio.has_pixels()
        if studio.has_pixels():
            append_table(self.table,studio)
            self.colors = List[UInt32](length=TILE_SIDE,fill=0)
            var free = PIXEL_BUDGET
            for i in range(studio.pixel_count):
                ref plane = studio.planes[i]
                free -= plane.tile_count()*TILE_BYTES+plane.mask.payload_bytes()+plane.effects.payload_bytes()
                if free < 0:
                    raise Error("Editable pixel budget exceeded")
                var keys = plane.stored_keys()
                sort(keys)
                self.keys.extend(keys^)
                self.frames += plane.tile_count()+plane.mask.channel.tiles()
                self.ends.append(self.frames)
            if studio.selections.count:
                for slot in range(SELECTION_SLOTS):
                    var channel = studio.selections.get(slot)
                    free -= channel.storage_units()*UNIT
                    if free < 0:
                        raise Error("Editable selection budget exceeded")
                    self.frames += channel.tiles()
                    self.ends.append(self.frames)

    def pending(self) -> Bool:
        return self.tile < self.frames

    def pack(mut self, studio: Studio) raises:
        while self.tile >= self.ends[self.plane]:
            self.plane += 1
        self.data.clear()
        var first = self.ends[self.plane-1] if self.plane else 0
        if self.plane >= studio.pixel_count:
            if self.tile == first:
                var channel = studio.selections.get(self.plane-studio.pixel_count)
                self.mask = Optional(MaskWriter(LayerMask(channel)))
            self.mask.value().write(self.data,MAX_FRAME)
            return
        ref source = studio.planes[self.plane]
        if self.tile-first < source.mask.channel.tiles():
            if self.tile == first:
                self.mask = Optional(MaskWriter(source.mask))
            self.mask.value().write(self.data,MAX_FRAME)
            return
        if not write_tile(source,self.keys[self.raw],self.data,self.colors,_MAX_TILE,True):
            raise Error("Empty editable tile")
        self.raw += 1

    def measure(mut self, studio: Studio) raises -> Int:
        """Bound preflight work independently of the number of strokes."""
        var size = 0
        for _ in range(4):
            if not self.pending():
                self.measured = True
                self.plane = 0
                self.raw = 0
                self.mask = None
                self.tile = 0
                self.data.clear()
                break
            self.pack(studio)
            size += 4+len(self.data)
            self.tile += 1
        return size


struct PlaneReader(Movable):
    var masks: MaskQueue
    var counts: List[Int]
    var layer: Int
    var previous: Int
    var remaining: Int
    var size: Int
    var data: List[UInt8]
    var canonical: List[UInt8]
    var colors: List[UInt32]

    def __init__(out self):
        self.masks = MaskQueue()
        self.counts = List[Int]()
        self.layer = 0
        self.previous = -1
        self.remaining = 0
        self.size = 0
        self.data = List[UInt8]()
        self.canonical = List[UInt8]()
        self.colors = List[UInt32]()

    def begin(mut self, mut studio: Studio, table: List[UInt8], clips: List[Int], payload: Int) raises:
        self.counts = install_table(studio,table,0,self.masks)
        self.colors = List[UInt32](length=TILE_SIDE,fill=0)
        var tiles = 0
        var moved = False
        for i in range(len(studio.layers)):
            var origin = studio.layers[i].origin
            moved = moved or origin.x != 0 or origin.y != 0
            if clips[i] and studio.is_pixel(i):
                raise Error("Clipped pixel layer")
            tiles += self.counts[i]
        if not moved and table[0] == WITH_ORIGINS:
            raise Error("Redundant pixel origins")
        var low = tiles*(4+_MIN_TILE)+self.masks.frames*(4+TILE_PREFIX+1)
        var high = tiles*(4+_MAX_TILE)+self.masks.frames*(4+MAX_FRAME)
        if not low <= payload <= high:
            raise Error("Invalid editable tile count or size")
        self.remaining = payload
        self._skip()

    def pending(self) -> Bool:
        return self.layer < len(self.counts)

    def _skip(mut self) raises:
        while self.pending() and not self.counts[self.layer] and not self.masks.pending(self.layer):
            self.layer += 1
            self.previous = -1
        if not self.pending() and self.remaining:
            raise Error("Unexpected trailing pixel data")

    def start(mut self, size: Int) raises:
        var mask = self.masks.pending(self.layer)
        var low = TILE_PREFIX+1 if mask else _MIN_TILE
        var high = MAX_FRAME if mask else _MAX_TILE
        if not low <= size <= high or size+4 > self.remaining:
            raise Error("Invalid editable tile length")
        self.size = size
        self.remaining -= size+4
        self.data.clear()

    def install(mut self, mut studio: Studio) raises:
        if self.masks.pending(self.layer):
            self.masks.read(studio,self.layer,self.data,0,1)
            self.size = 0
            self._skip()
            return
        var address = Int(_unsigned(self.data,0,2))+Int(_unsigned(self.data,2,2))*(MAX_SIDE//TILE_SIDE)
        if address <= self.previous:
            raise Error("Unordered editable tiles")
        self.previous = address
        ref plane = studio.planes[studio.layers[self.layer].plane]
        plane.begin()
        if read_tiles(plane,self.data,1,0) != self.size:
            raise Error("Trailing editable tile data")
        # Recovery accepts equivalent spans for backward compatibility.
        # Editable files use a single encoding for a given set of samples.
        self.canonical.clear()
        if (not write_tile(plane,0,self.canonical,self.colors,_MAX_TILE)
                or self.canonical != self.data):
            raise Error("Noncanonical editable tile")
        plane.install_initial()
        self.counts[self.layer] -= 1
        self.size = 0
        self._skip()
