"""Canonical sparse layer-mask frames for journals and editable drawings.

The parent supplies layer dimensions. A six-byte header holds the version,
flags, tile count and storage units. Sorted tiles contain the fixed-stride
key (u32) and payload size (u16, top bit means fractional coverage).
Each payload is the channel's differences from its base in row order,
with bit zero on the left for binary rows. Use byte runs only when smaller.
"""
from std.bit import pop_count
from moxi.pixel_channel import (
    ChannelRef, PixelChannel, SIDE, STRIDE, MAX_CHANNEL_TILES, FRACTIONAL_UNITS,
    low_bits, _MaskTile, _SharedTile,
)
from moxi.pixel_mask import LayerMask
from .wire import append_unsigned as _put, read_unsigned as _unsigned
from .pixel_runs import reserve_span


comptime MASK_HEADER = 6
comptime TILE_PREFIX = 6
comptime UNIT = SIDE*SIDE//8
comptime MAX_FRAME = TILE_PREFIX+SIDE*SIDE
comptime _VERSION = 1
comptime _FULL = 1
comptime _ENABLED = 2
comptime _SOFT = 1 << 15
comptime _REPEAT = 128


def header(mut data: List[UInt8], mask: LayerMask):
    """The enclosing table can reserve six zeros for an absent mask."""
    assert mask.present()
    ref channel = mask.channel._data.value()[]
    data.append(_VERSION)
    data.append(UInt8(_FULL*Int(mask.channel.base)+_ENABLED*Int(mask.enabled)))
    _put(data,UInt64(mask.channel.tiles()),2)
    _put(data,UInt64(channel.units),2)


def _run(raw: List[UInt8], first: Int) -> Int:
    var end = first+1
    while end < min(first+_REPEAT+2,len(raw)) and raw[end] == raw[first]:
        end += 1
    return end-first


def _pack(raw: List[UInt8], mut packed: List[UInt8]):
    """Greedy runs of 3–130 equal bytes or groups of 1–128 literals."""
    packed.clear()
    var i = 0
    while i < len(raw):
        var n = _run(raw,i)
        if n >= 3:
            packed.append(UInt8(_REPEAT+n-3))
            packed.append(raw[i])
            i += n
        else:
            var first = i
            i += 1
            while i < min(first+_REPEAT,len(raw)) and _run(raw,i) < 3:
                i += 1
            packed.append(UInt8(i-first-1))
            for j in range(first,i):
                packed.append(raw[j])


def _unpack(data: List[UInt8], start: Int, end: Int, size: Int, mut raw: List[UInt8]) raises:
    raw.clear()
    if end-start == size:
        for i in range(start,end):
            raw.append(data[i])
        return
    var offset = start
    while offset < end:
        var tag = Int(data[offset])
        offset += 1
        var repeat = tag >= _REPEAT
        var n = tag-_REPEAT+3 if repeat else tag+1
        var amount = 1 if repeat else n
        if amount > end-offset or n > size-len(raw):
            raise Error("Invalid mask run")
        for j in range(n):
            raw.append(data[offset if repeat else offset+j])
        offset += amount
    if len(raw) != size:
        raise Error("Incomplete mask tile")


struct MaskWriter(Movable):
    var mask: LayerMask
    var keys: List[Int]
    var index: Int
    var _binary: List[UInt8]
    var _packed: List[UInt8]

    def __init__(out self, mask: LayerMask) raises:
        if not mask.present():
            raise Error("Missing mask to write")
        self.mask = mask
        self.keys = List[Int]()
        for key in mask.channel._data.value()[]._tiles.keys():
            self.keys.append(key)
        sort(self.keys)
        self.index = 0
        self._binary = List[UInt8]()
        self._packed = List[UInt8]()

    def pending(self) -> Bool:
        return self.index < len(self.keys)

    def write(mut self, mut data: List[UInt8], limit: Int) raises:
        if not self.pending():
            raise Error("No more mask tiles")
        var key = self.keys[self.index]
        ref tile = self.mask.channel._data.value()[]._tiles[key][]
        var soft = len(tile.samples) != 0
        if not soft:
            self._binary.clear()
            for bits in tile.bits:
                _put(self._binary,bits,8)
            _frame(key,self._binary,False,self._packed,data,limit)
        else:
            _frame(key,tile.samples,True,self._packed,data,limit)
        self.index += 1


def _frame(key: Int, raw: List[UInt8], soft: Bool, mut packed: List[UInt8],
           mut data: List[UInt8], limit: Int) raises:
    _pack(raw,packed)
    var n = min(len(raw),len(packed))
    reserve_span(data,TILE_PREFIX+n,limit)
    _put(data,UInt64(key),4)
    _put(data,UInt64(n+_SOFT*Int(soft)),2)
    for i in range(n):
        data.append(packed[i] if n < len(raw) else raw[i])


def _tile(var raw: List[UInt8], soft: Bool, w: Int, h: Int) raises -> _MaskTile:
    """Reject nonzero padding, redundant tiles and binary data stored as bytes."""
    var tile = _MaskTile()
    if soft:
        for i in range(len(raw)):
            var value = Int(raw[i])
            if value and (i%SIDE >= w or i//SIDE >= h):
                raise Error("Invalid fractional mask padding")
            tile.partial += Int(0 < value < 255)
            tile.total += value
        if not tile.partial:
            raise Error("Expected fractional coverage")
        tile.bits = List[UInt64]()
        tile.samples = raw^
    else:
        var valid = low_bits(w)
        for y in range(SIDE):
            var bits = _unsigned(raw,8*y,8)
            if bits and (y >= h or bits & ~valid):
                raise Error("Invalid binary mask padding")
            tile.bits[y] = bits
            tile.total += Int(pop_count(bits))*255
        if not tile.total:
            raise Error("Empty mask tile")
    return tile^


struct MaskReader(Movable):
    var _channel: PixelChannel
    var _enabled: Bool
    var _previous: Int
    var _remaining: Int
    var _units: Int
    var _failed: Bool
    var _packed: List[UInt8]

    def __init__(out self, data: List[UInt8], at: Int, width: Int, height: Int, available: Int) raises:
        if not 0 <= at <= len(data)-MASK_HEADER or data[at] != _VERSION:
            raise Error("Invalid mask header")
        var flags = Int(data[at+1])
        var count = Int(_unsigned(data,at+2,2))
        var units = Int(_unsigned(data,at+4,2))
        self._channel = PixelChannel(width,height,Bool(flags & _FULL))
        var total = ((width+SIDE-1)//SIDE)*((height+SIDE-1)//SIDE)
        if (flags & ~(_ENABLED|_FULL) or count > total or units > MAX_CHANNEL_TILES
                or not count <= units <= FRACTIONAL_UNITS*count or (units-count)%(FRACTIONAL_UNITS-1)
                or units*UNIT > available):
            raise Error("Invalid mask flags, tile count or budget")
        self._enabled = Bool(flags & _ENABLED)
        self._previous = -1
        self._remaining = count
        self._units = units
        self._failed = False
        self._packed = List[UInt8]()

    def pending(self) -> Bool:
        return self._remaining > 0

    def read(mut self, data: List[UInt8], at: Int) raises -> Int:
        """Consume exactly one frame. Discard the reader after any failure."""
        if self._failed:
            raise Error("Mask reader stopped")
        self._failed = True
        if not self.pending() or not 0 <= at <= len(data)-TILE_PREFIX:
            raise Error("Unexpected or missing mask tile")
        var key = Int(_unsigned(data,at,4))
        var w = min(SIDE,self._channel.width-(key%STRIDE)*SIDE)
        var h = min(SIDE,self._channel.height-(key//STRIDE)*SIDE)
        var code = Int(_unsigned(data,at+4,2))
        var soft = Bool(code & _SOFT)
        var size = code & (_SOFT-1)
        var cost = FRACTIONAL_UNITS if soft else 1
        var start = at+TILE_PREFIX
        var end = start+size
        var left = self._units-self._channel.units-cost
        if (key <= self._previous or w <= 0 or h <= 0 or end > len(data)
                or not 0 < size <= cost*UNIT
                or not self._remaining-1 <= left <= (self._remaining-1)*FRACTIONAL_UNITS):
            raise Error("Invalid mask tile extent, order or length")
        var raw = List[UInt8](capacity=cost*UNIT)
        _unpack(data,start,end,cost*UNIT,raw)
        _pack(raw,self._packed)
        if size != min(len(raw),len(self._packed)):
            raise Error("Noncanonical mask length")
        if size < len(raw):
            for j in range(size):
                if data[start+j] != self._packed[j]:
                    raise Error("Noncanonical mask runs")
        self._channel._tiles[key] = _SharedTile(_tile(raw^,soft,w,h))
        self._channel.units += cost
        self._remaining -= 1
        self._previous = key
        self._failed = False
        return end

    def finish(deinit self) raises -> LayerMask:
        if self._failed or self.pending() or self._channel.units != self._units:
            raise Error("Incomplete layer mask")
        return LayerMask(ChannelRef(self._channel^),self._enabled)
