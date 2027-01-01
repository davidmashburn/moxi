"""Accumulate one output tile over bounded slices of a sparse source."""
from .pixel_kernel import weighted
from .pixel_lasso import MaskRow, MASK_SPAN
from .pixel_scale import _Axis, _Sum, _color
from .pixel_tiles import PixelPlane, TileBounds, TILE_SIDE, _STRIDE


comptime _AREA = TILE_SIDE*TILE_SIDE
comptime _PROBES = 128
comptime _READS = 4


struct ScaleGather(Movable):
    """Large reductions can cover more pixels than fit in row scratch.
    Visit only stored tiles or the inverse footprint, whichever is smaller.
    Keep exact sums until the entire footprint has been processed.
    """
    var _columns: List[_Axis]
    var _rows: List[_Axis]
    var _totals: List[_Sum]
    var _hidden: List[UInt32]
    var _pixels: List[UInt32]
    var _cursor: Int
    var _base: Int
    var _w: Int
    var _h: Int

    def __init__(out self):
        self._columns = List[_Axis](length=TILE_SIDE,fill=_Axis(0,1,1,True))
        self._rows = List[_Axis](length=TILE_SIDE,fill=_Axis(0,1,1,True))
        self._totals = List[_Sum](length=_AREA,fill=_Sum(0))
        self._hidden = List[UInt32](length=_AREA,fill=0)
        self._pixels = List[UInt32](length=TILE_SIDE,fill=0)
        self._cursor = 0
        self._base = 0
        self._w = 0
        self._h = 0

    def advance[mask: Bool](mut self, source: PixelPlane, keys: List[Int],
                            x: Int, y: Int, width: Int, height: Int, nearest: Bool) raises -> Bool:
        """Resume with the same source, key list, output tile and filter."""
        if not self._cursor:
            self._w = min(TILE_SIDE,width-x)
            self._h = min(TILE_SIDE,height-y)
            self._base = 255 if mask and source.mask.channel.base else 0
            for i in range(self._w):
                self._columns[i] = _Axis(x+i,source.width,width,nearest)
            for j in range(self._h):
                self._rows[j] = _Axis(y+j,source.height,height,nearest)
                for i in range(self._w):
                    self._totals[j*TILE_SIDE+i] = _Sum(0)
                    self._hidden[j*TILE_SIDE+i] = 0
        var left = self._columns[0].first//TILE_SIDE
        var top = self._rows[0].first//TILE_SIDE
        var cols = self._columns[self._w-1].last//TILE_SIDE-left+1
        var rows = self._rows[self._h-1].last//TILE_SIDE-top+1
        var limit = min(len(keys),cols*rows)
        var stop = min(limit,self._cursor+_PROBES)
        var reads = 0
        while self._cursor < stop and reads < _READS:
            var index = self._cursor
            self._cursor += 1
            var key: Int
            if cols*rows < len(keys):
                key = (top+index//cols)*_STRIDE+left+index%cols
                comptime if mask:
                    if key not in source.mask.channel._data.value()[]._tiles:
                        continue
                else:
                    if key not in source._tiles:
                        continue
            else:
                key = keys[index]
                if (not left <= key%_STRIDE < left+cols
                        or not top <= key//_STRIDE < top+rows):
                    continue
            self._read[mask](source,source._bounds(key))
            reads += 1
        if self._cursor < limit:
            return False
        self._cursor = 0
        return True

    def _read[mask: Bool](mut self, source: PixelPlane, box: TileBounds) raises:
        comptime assert TILE_SIDE == MASK_SPAN
        var samples = MaskRow(0)
        var first = 0
        var stop = self._w
        while first < stop and self._columns[first].last < box.x:
            first += 1
        while first < stop and self._columns[stop-1].first >= box.right:
            stop -= 1
        if first == stop:
            return
        for j in range(self._h):
            var v = self._rows[j]
            for sy in range(max(v.first,box.y),min(v.last+1,box.bottom)):
                var n = box.right-box.x
                comptime if mask:
                    source.mask.channel._row(box.x,sy,0,n,samples)
                else:
                    source.committed_span(box.x,sy,n,self._pixels)
                for i in range(first,stop):
                    var u = self._columns[i]
                    var at = j*TILE_SIDE+i
                    var sum = _Sum(0)
                    for sx in range(max(u.first,box.x),min(u.last+1,box.right)):
                        comptime if mask:
                            # Missing tiles contribute the mask default. Store
                            # only deviations, including negative white holes.
                            sum[0] += Int64((Int(samples[sx-box.x])-self._base)*u.weight(sx))
                        else:
                            var color = self._pixels[sx-box.x]
                            if sx == u.nearest and sy == v.nearest:
                                self._hidden[at] = color
                            sum += weighted(color).cast[DType.int64]()*Int64(u.weight(sx))
                    self._totals[at] += sum*Int64(v.weight(sy))

    def row[mask: Bool](self, j: Int, mut dest: List[UInt32]):
        """Resolve an output row only after advance returns true."""
        for i in range(self._w):
            var at = j*TILE_SIDE+i
            var divisor = self._columns[i].total*self._rows[j].total
            comptime if mask:
                var total = self._base*divisor+Int(self._totals[at][0])
                dest[i] = UInt32((total+divisor//2)//divisor)
            else:
                dest[i] = _color(self._totals[at],divisor,self._hidden[at])
