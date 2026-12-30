"""Canonical mixed drawing frames. One tile of scratch data per cursor.

Keep projection and source separate. Hidden layers, out-of-page samples and
RGB behind zero alpha belong to the model, never the visible PNGs.
"""
from moxi.pixel_tiles import MAX_SIDE, TILE_SIDE, TILE_BYTES
from .pixel_runs import write_tile, read_tiles, TILE_HEADER, RUN_HEADER, SAMPLES
from .pixel_table import append_table, install_table, WITH_ORIGINS
from .studio import Studio, PIXEL_BUDGET
from .archive import _unsigned

comptime _MIN_TILE = TILE_HEADER+RUN_HEADER+4
comptime _MAX_TILE = TILE_HEADER+SAMPLES*(RUN_HEADER+4)


struct PlaneWriter(Movable):
    var table: List[UInt8]
    var keys: List[Int]
    var ends: List[Int]
    var plane: Int
    var tile: Int
    var data: List[UInt8]
    var colors: List[UInt32]
    var index: Int
    var measured: Bool

    def __init__(out self, studio: Studio) raises:
        self.table = List[UInt8]()
        self.keys = List[Int]()
        self.ends = List[Int]()
        self.plane = 0
        self.tile = 0
        self.index = 0
        self.data = List[UInt8]()
        self.colors = List[UInt32]()
        self.measured = not studio.has_pixels()
        if studio.has_pixels():
            append_table(self.table,studio)
            self.colors = List[UInt32](length=TILE_SIDE,fill=0)
            for i in range(studio.pixel_count):
                ref plane = studio.planes[i]
                if plane.tile_count() > PIXEL_BUDGET//TILE_BYTES-len(self.keys):
                    raise Error("Editable pixel budget exceeded")
                var keys = plane.stored_keys()
                sort(keys)
                self.keys.extend(keys^)
                self.ends.append(len(self.keys))

    def pending(self) -> Bool:
        return self.tile < len(self.keys)

    def pack(mut self, studio: Studio) raises:
        while self.tile >= self.ends[self.plane]:
            self.plane += 1
        self.data.clear()
        if not write_tile(studio.planes[self.plane],self.keys[self.tile],
                          self.data,self.colors,_MAX_TILE,True):
            raise Error("Empty editable tile")

    def measure(mut self, studio: Studio) raises -> Int:
        """Bound preflight work independently of the number of strokes."""
        var size = 0
        for _ in range(4):
            if not self.pending():
                self.measured = True
                self.plane = 0
                self.tile = 0
                self.data.clear()
                break
            self.pack(studio)
            size += 4+len(self.data)
            self.tile += 1
        return size


struct PlaneReader(Movable):
    var counts: List[Int]
    var layer: Int
    var previous: Int
    var remaining: Int
    var size: Int
    var data: List[UInt8]
    var canonical: List[UInt8]
    var colors: List[UInt32]

    def __init__(out self):
        self.counts = List[Int]()
        self.layer = 0
        self.previous = -1
        self.remaining = 0
        self.size = 0
        self.data = List[UInt8]()
        self.canonical = List[UInt8]()
        self.colors = List[UInt32]()

    def begin(mut self, mut studio: Studio, table: List[UInt8], clips: List[Int], payload: Int) raises:
        self.counts = install_table(studio,table,0)
        self.colors = List[UInt32](length=TILE_SIDE,fill=0)
        var tiles = 0
        var moved = False
        for i in range(len(self.counts)):
            var origin = studio.layers[i].origin
            moved = moved or origin.x != 0 or origin.y != 0
            if clips[i] and studio.is_pixel(i):
                raise Error("Clipped pixel layer")
            tiles += self.counts[i]
        if not moved and table[0] == WITH_ORIGINS:
            raise Error("Redundant pixel origins")
        if not tiles*(4+_MIN_TILE) <= payload <= tiles*(4+_MAX_TILE):
            raise Error("Invalid editable tile count or size")
        self.remaining = payload
        self._skip()

    def pending(self) -> Bool:
        return self.layer < len(self.counts)

    def _skip(mut self) raises:
        while self.pending() and not self.counts[self.layer]:
            self.layer += 1
            self.previous = -1
        if not self.pending() and self.remaining:
            raise Error("Unexpected trailing pixel data")

    def start(mut self, size: Int) raises:
        if not _MIN_TILE <= size <= _MAX_TILE or size+4 > self.remaining:
            raise Error("Invalid editable tile length")
        self.size = size
        self.remaining -= size+4
        self.data.clear()

    def install(mut self, mut studio: Studio) raises:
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
