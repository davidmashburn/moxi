"""Reuse one level of a committed plane when the camera changes."""
from std.memory import ArcPointer, OwnedPointer, Pointer
from .pixel_overview import TileOverview, overview_step
from .pixel_tiles import ProjectionChanges, PROJECTION_CHANGES
from .pixel_tiles import PixelPlane, PixelTileSink, TileBounds, TILE_SIDE, MAX_SIDE


comptime OVERVIEW_BYTES = 1 << 20
comptime OVERVIEW_TILES = 4096


trait OverviewOutput(Movable, Deinitable):
    def bitmap(mut self, bounds: TileBounds, data: List[UInt8], side: Int):
        """Consume a reduced RGBA square synchronously at the original bounds."""
        ...


@fieldwise_init
struct _Cell(Movable):
    var key: Int
    var frame: UInt64
    var data: List[UInt8]


def _key(bounds: TileBounds) -> Int:
    return bounds.y//TILE_SIDE*(MAX_SIDE//TILE_SIDE)+bounds.x//TILE_SIDE


struct _Visitor[S: OverviewOutput](PixelTileSink):
    var target: Self.S
    var image: TileOverview
    var index: Dict[Int,Int]
    var cells: List[_Cell]
    var frame: UInt64
    var cursor: Int
    var limit: Int
    var hits: Int
    var misses: Int

    def __init__(out self, var target: Self.S):
        self.target = target^
        self.image = TileOverview(1)
        self.index = Dict[Int,Int]()
        self.cells = List[_Cell]()
        self.frame = 0
        self.cursor = 0
        self.limit = 0
        self.hits = 0
        self.misses = 0

    def forget(mut self, key: Int):
        var slot = self.index.pop(key,-1)
        if slot < 0:
            return
        # Close the hole immediately, including when a tile disappeared
        # entirely or is offscreen. Duplicate invalidations are harmless.
        var tail = self.cells.pop()
        if slot < len(self.cells):
            self.index[tail.key] = slot
            self.cells[slot] = tail^

    def reuse(mut self, bounds: TileBounds) -> Bool:
        var slot = self.index.get(_key(bounds),-1)
        if slot < 0:
            return False
        self.cells[slot].frame = self.frame
        self.hits += 1
        self.target.bitmap(bounds,self.cells[slot].data,self.image.side)
        return True

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        self.misses += 1
        self.image.reduce(data)
        self.target.bitmap(bounds,self.image.data,self.image.side)
        var key = _key(bounds)
        if len(self.cells) < self.limit:
            self.index[key] = len(self.cells)
            self.cells.append(_Cell(key,self.frame,self.image.data.copy()))
            return
        # Examine one candidate per miss. Keep the overlap when a large
        # viewport visits more tiles than fit, even on repeated full scans.
        var slot = self.cursor
        self.cursor = (slot+1)%self.limit
        ref cell = self.cells[slot]
        if self.frame-cell.frame > 1:
            _ = self.index.pop(cell.key,-1)
            self.index[key] = slot
            cell.key = key
            cell.frame = self.frame
            swap(cell.data,self.image.data)


struct OverviewCache[S: OverviewOutput](Movable):
    """One bounded screen cache. Never retain source bytes or live previews."""
    var _projection: Optional[ArcPointer[UInt8]]
    var _seen: Int
    var _visit: _Visitor[Self.S]

    def __init__(out self, var target: Self.S):
        self._projection = None
        self._seen = 0
        self._visit = _Visitor[Self.S](target^)

    def set_target(mut self, var target: Self.S):
        self._visit.target = target^

    def release(mut self):
        """Drop every reduced image and the directory without touching the source."""
        self._projection = None
        self._seen = 0
        self._visit.index = Dict[Int,Int]()
        self._visit.cells = List[_Cell]()
        self._visit.image = TileOverview(1)
        self._visit.hits = 0
        self._visit.misses = 0
        self._visit.cursor = 0
        self._visit.limit = 0

    def payload_bytes(self) -> Int:
        return len(self._visit.cells)*len(self._visit.image.data)

    def hits(self) -> Int:
        return self._visit.hits

    def misses(self) -> Int:
        return self._visit.misses

    def draw(mut self, mut plane: PixelPlane, scale: Float32, left: Float64, top: Float64,
             right: Float64, bottom: Float64) raises -> Bool:
        """Return false without emitting anything if a normal pass is needed."""
        ref visit = self._visit
        visit.hits = 0
        visit.misses = 0
        var side = TILE_SIDE//overview_step(scale)
        if side == TILE_SIDE or plane._editing:
            return False
        if not plane._projection:
            plane._projection = OwnedPointer(ProjectionChanges())
        ref changes = plane._projection.value()[]
        # Hold just the token so reuse of an address cannot mimic an old plane.
        if (not self._projection or side != visit.image.side
                or Pointer(to=self._projection.value()[]) != Pointer(to=changes.identity[])
                or changes.total-self._seen > PROJECTION_CHANGES):
            visit.index = Dict[Int,Int]()
            visit.cells = List[_Cell]()
            visit.image = TileOverview(scale)
            visit.cursor = 0
            visit.limit = min(OVERVIEW_TILES,OVERVIEW_BYTES//len(visit.image.data))
            self._projection = changes.identity
        else:
            for i in range(self._seen,changes.total):
                visit.forget(Int(changes.keys[i%PROJECTION_CHANGES]))
        self._seen = changes.total
        visit.frame += 1
        plane.visit_tiles(visit,left,top,right,bottom,False)
        return True
