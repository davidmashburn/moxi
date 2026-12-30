"""Immutable pixel selections with an editable box feather."""
from .pixel_lasso import MaskRow, MASK_SPAN
from std.utils import StaticTuple
from std.bit import pop_count
from std.collections import Dict, List, Optional
from std.memory import ArcPointer, Pointer


comptime SIDE = 64
comptime _ROW_RADIUS = 64
comptime _Columns = StaticTuple[UInt16,MASK_SPAN+2*_ROW_RADIUS]
comptime LIMIT = 1 << 20
comptime STRIDE = LIMIT//SIDE
# 4 MiB of mask payload across a composed selection, in units of one
# binary tile. A fractional tile uses eight units. Directories cost extra.
comptime MAX_CHANNEL_TILES = 8192
comptime FRACTIONAL_UNITS = 8


def low_bits(n: Int) -> UInt64:
    return ~UInt64(0) if n == SIDE else (UInt64(1) << UInt64(n))-1


struct _MaskTile(Copyable, Movable):
    """Hard edges cost one bit per pixel. Promote only soft tiles to bytes."""
    var bits: List[UInt64]
    var samples: List[UInt8]
    var total: Int
    var partial: Int

    def __init__(out self):
        self.bits = List[UInt64](length=SIDE,fill=0)
        self.samples = List[UInt8]()
        self.total = 0
        self.partial = 0

    def units(self) -> Int:
        if not self.total:
            return 0
        return FRACTIONAL_UNITS if len(self.samples) else 1

    def column_sums(self, x: Int, first: Int, last: Int) -> SIMD[DType.uint16,16]:
        """Sum sixteen adjacent columns of a fractional tile in parallel."""
        # Each lane holds at most 64 * 255. The last unaligned load fits
        # entirely within one row, including at the right and bottom edges.
        assert len(self.samples) == SIDE*SIDE and 0 <= x <= SIDE-16
        assert 0 <= first < last <= SIDE
        var sums = SIMD[DType.uint16,16](0)
        for y in range(first,last):
            sums += self.samples.unsafe_ptr().unsafe_load[width=16](y*SIDE+x).cast[DType.uint16]()
        return sums

    def promote(mut self):
        self.samples = List[UInt8](length=SIDE*SIDE,fill=0)
        for y in range(SIDE):
            var row = self.bits[y]
            if row:
                for i in range(SIDE):
                    self.samples[y*SIDE+i] = UInt8((row >> UInt64(i)) & 1)*255
        self.bits = List[UInt64]()

    def raise_sample(mut self, at: Int, value: UInt8):
        var old = self.samples[at]
        if value > old:
            self.total += Int(value-old)
            self.partial += Int(value != 255)-Int(old != 0)
            self.samples[at] = value

    def compact(mut self) -> Int:
        """Union can fill the last fractional pixel. Reclaim its storage."""
        if not len(self.samples) or self.partial:
            return 0
        self.bits = List[UInt64](length=SIDE,fill=0)
        for j in range(SIDE*SIDE):
            if self.samples[j]:
                self.bits[j//SIDE] |= UInt64(1) << UInt64(j%SIDE)
        self.samples = List[UInt8]()
        return FRACTIONAL_UNITS-1

    def merge(mut self, y: Int, differences: UInt64):
        if len(self.samples):
            for i in range(SIDE):
                if differences & (UInt64(1) << UInt64(i)):
                    self.raise_sample(y*SIDE+i,255)
        else:
            self.total += Int(pop_count(differences & ~self.bits[y]))*255
            self.bits[y] |= differences


# Builders exclusively own their tiles. Once frozen, a mask edit can share
# untouched tiles with a selection, duplicate or previous layer snapshot.
comptime _SharedTile = ArcPointer[_MaskTile]


struct PixelChannel(Movable):
    """Each bit flips the default within the finite source layer.
    Fractional tiles store the distance from this same default.

    A transparent seed can select a million-square empty plane with no
    tiles. Only the positions which differ from empty space cost storage.
    """
    var width: Int
    var height: Int
    var _base: Bool
    var _tiles: Dict[Int,_SharedTile]
    var units: Int

    def __init__(out self, width: Int, height: Int, base: Bool) raises:
        if not 0 < width <= LIMIT or not 0 < height <= LIMIT:
            raise Error("Invalid pixel channel size")
        self.width = width
        self.height = height
        self._base = base
        self._tiles = Dict[Int,_SharedTile]()
        self.units = 0

    def __init__(out self, like: Self, base: Bool):
        """Empty channel with already validated dimensions."""
        self.width = like.width
        self.height = like.height
        self._base = base
        self._tiles = Dict[Int,_SharedTile]()
        self.units = 0

    def _ensure(mut self, key: Int) raises:
        if key not in self._tiles:
            if self.units >= MAX_CHANNEL_TILES:
                raise Error("Selection mask exceeds memory limit")
            self._tiles[key] = _SharedTile(_MaskTile())
            self.units += 1

    def add(mut self, x: Int, y: Int, differences: UInt64) raises:
        """Union an aligned row of exceptions into a channel under construction."""
        if not differences:
            return
        if x%SIDE or not 0 <= x < self.width or not 0 <= y < self.height:
            raise Error("Invalid pixel channel row")
        var key = (y//SIDE)*STRIDE+x//SIDE
        var clipped = differences & low_bits(min(SIDE,self.width-x))
        if not clipped:
            return
        self._ensure(key)
        ref tile = self._tiles[key][]
        tile.merge(y%SIDE,clipped)
        self.units -= tile.compact()

    def add_alpha(mut self, x: Int, y: Int, pixels: List[UInt32]) raises:
        """Union a tile row of raw alpha into a transparent-based channel."""
        if self._base:
            raise Error("Invalid alpha selection row")
        if not self.try_row(x,y,pixels):
            raise Error("Selection mask exceeds memory limit")

    def try_row(mut self, x: Int, y: Int, pixels: List[UInt32],
                limit: Int = MAX_CHANNEL_TILES) raises -> Bool:
        """Supply absolute coverage once per row. False means no space."""
        var n = min(SIDE,self.width-x)
        if (x%SIDE or not 0 <= x < self.width
                or not 0 <= y < self.height or len(pixels) < n):
            raise Error("Invalid alpha selection row")
        var base = UInt32(255) if self._base else UInt32(0)
        var bits = UInt64(0)
        var key = (y//SIDE)*STRIDE+x//SIDE
        for i in range(n):
            var a = (pixels[i] & 255) ^ base
            if a == 255:
                bits |= UInt64(1) << UInt64(i)
            elif a:
                var cost = FRACTIONAL_UNITS
                if key in self._tiles:
                    ref existing = self._tiles[key][]
                    if not len(existing.samples) and existing.bits[y%SIDE] & (UInt64(1) << UInt64(i)):
                        continue
                    cost = 0 if len(existing.samples) else FRACTIONAL_UNITS-1
                if self.units+cost > min(limit,MAX_CHANNEL_TILES):
                    return False
                self._ensure(key)
                ref tile = self._tiles[key][]
                if not len(tile.samples):
                    tile.promote()
                    self.units += FRACTIONAL_UNITS-1
                for j in range(n):
                    var at = (y%SIDE)*SIDE+j
                    var value = UInt8((pixels[j] & 255) ^ base)
                    tile.raise_sample(at,value)
                self.units -= tile.compact()
                return True
        if bits and self.units >= min(limit,MAX_CHANNEL_TILES) and key not in self._tiles:
            return False
        self.add(x,y,bits)
        return True

    def _hard_row(self, x: Int, y: Int, n: Int, mut values: MaskRow, base: Bool) raises:
        for i in range(n):
            values[i] = 0
        if y < 0 or y >= self.height:
            return
        var at = max(0,x)
        var end = min(x+n,self.width)
        while at < end:
            var key = (y//SIDE)*STRIDE+at//SIDE
            var bits = ~UInt64(0) if base else UInt64(0)
            var stop = min(end,at+SIDE-at%SIDE)
            if key in self._tiles:
                ref tile = self._tiles[key][]
                if len(tile.samples):
                    for i in range(at,stop):
                        values[i-x] = tile.samples[y%SIDE*SIDE+i%SIDE] ^ UInt8(bits & 255)
                    at = stop
                    continue
                bits ^= tile.bits[y%SIDE]
            for i in range(at,stop):
                values[i-x] = UInt8((bits >> UInt64(i%SIDE)) & 1)*255
            at = stop

    def _columns(self, left: Int, top: Int, right: Int, bottom: Int,
                 mut sums: _Columns, base: Bool) raises:
        """Count exceptions vertically. Eight byte lanes fit in a row word.
        At most 129 rows contribute, so addition cannot carry between lanes.
        """
        var y0 = max(top,0)
        var y1 = min(bottom,self.height)
        if y0 >= y1:
            return
        var at = max(left,0)
        var end = min(right,self.width)
        while at < end:
            var x = at-at%SIDE
            var stop = min(x+SIDE,end)
            var counts = StaticTuple[UInt64,8](0)
            for ty in range(y0//SIDE,(y1-1)//SIDE+1):
                var key = ty*STRIDE+x//SIDE
                if key in self._tiles:
                    ref tile = self._tiles[key][]
                    var first = max(0,y0-ty*SIDE)
                    var last = min(SIDE,y1-ty*SIDE)
                    if len(tile.samples):
                        var i = at
                        while i < stop:
                            var start = min(i-x,SIDE-16)
                            var partial = tile.column_sums(start,first,last)
                            var tail = min(stop,x+start+16)
                            for j in range(i,tail):
                                sums[j-left] += partial[j-x-start]
                            i = tail
                        continue
                    for row in range(first,last):
                        var bits = tile.bits[row]
                        comptime for shift in range(8):
                            counts[shift] += (bits >> UInt64(shift)) & 0x0101010101010101
            for i in range(at,stop):
                var count = UInt8(counts[i%8] >> UInt64((i-x)//8*8))
                sums[i-left] += UInt16(count)*255
                if base:
                    sums[i-left] = UInt16(y1-y0)*255-sums[i-left]
            at = stop

    def _count(self, key: Int, x0: Int, y0: Int, x1: Int, y1: Int) -> Int:
        var x = (key%STRIDE)*SIDE
        var y = (key//STRIDE)*SIDE
        var left = max(x0-x,0)
        var right = min(x1-x,SIDE)
        if right <= left or y1 <= y or y0 >= y+SIDE:
            return 0
        var mask = low_bits(right) ^ low_bits(left)
        # Both callers supply a known key. Borrow instead of copying the list.
        try:
            ref tile = self._tiles[key][]
            var first = max(y0-y,0)
            var last = min(y1-y,SIDE)
            if left == 0 and right == SIDE and first == 0 and last == SIDE:
                return tile.total
            var total = 0
            if len(tile.samples):
                if last-first == 1:
                    for j in range(left,right):
                        total += Int(tile.samples[first*SIDE+j])
                    return total
                var i = left
                while i+16 <= right:
                    total += Int(tile.column_sums(i,first,last).cast[DType.uint32]().reduce_add())
                    i += 16
                if i < right:
                    var start = min(i,SIDE-16)
                    var partial = tile.column_sums(start,first,last)
                    for j in range(i,right):
                        total += Int(partial[j-start])
                return total
            for i in range(first,last):
                total += Int(pop_count(tile.bits[i] & mask))
            return total*255
        except:
            return 0

    def _area(self, left: Int, top: Int, right: Int, bottom: Int, base: Bool) -> Int:
        var x0 = max(left,0)
        var y0 = max(top,0)
        var x1 = min(right,self.width)
        var y1 = min(bottom,self.height)
        if x0 >= x1 or y0 >= y1:
            return 0
        var a = x0//SIDE
        var b = (x1-1)//SIDE+1
        var c = y0//SIDE
        var d = (y1-1)//SIDE+1
        var total = 0
        if (b-a)*(d-c) > len(self._tiles):
            for key in self._tiles.keys():
                total += self._count(key,x0,y0,x1,y1)
        else:
            for j in range(c,d):
                for i in range(a,b):
                    var key = j*STRIDE+i
                    if key in self._tiles:
                        total += self._count(key,x0,y0,x1,y1)
        return (x1-x0)*(y1-y0)*255-total if base else total


struct ChannelRef(ImplicitlyCopyable, Equatable):
    """The marquee stores the page origin. Copies share a frozen snapshot."""
    var _data: Optional[ArcPointer[PixelChannel]]
    # Binary and fractional tiles both store distance from the base.
    # Each read-only view can therefore invert without copying any tiles.
    var base: Bool

    def __init__(out self):
        self._data = None
        self.base = False

    def __init__(out self, var channel: PixelChannel):
        self.base = channel._base
        self._data = Optional(ArcPointer(channel^))

    def __eq__(self, other: Self) -> Bool:
        if not self._data or not other._data:
            return Bool(self._data) == Bool(other._data)
        return self.base == other.base and Pointer(to=self._data.value()[]) == Pointer(to=other._data.value()[])

    def active(self) -> Bool:
        return Bool(self._data)

    def tiles(self) -> Int:
        return len(self._data.value()[]._tiles) if self._data else 0

    def storage_units(self) -> Int:
        return self._data.value()[].units if self._data else 0

    def uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        var area = self._data.value()[]._area(left,top,right,bottom,self.base)
        if area == 0:
            return 0
        return 255 if area == (right-left)*(bottom-top)*255 else -1

    def _row(self, x: Int, y: Int, radius: Int, n: Int, mut values: MaskRow) raises:
        ref data = self._data.value()[]
        if radius <= 0:
            data._hard_row(x,y,n,values,self.base)
            return
        if n < 8 or radius > _ROW_RADIUS:
            for i in range(n):
                values[i] = self.coverage(x+i,y,radius)
            return
        # Slide one filter window through the column sums. Each incoming
        # column replaces one outgoing column, including zero padding.
        var columns = _Columns(0)
        data._columns(x-radius,y-radius,x+n+radius,y+1+radius,columns,self.base)
        var span = 2*radius+1
        var size = span*span
        var area = 0
        for i in range(span):
            area += Int(columns[i])
        values[0] = UInt8((area+size//2)//size)
        for i in range(1,n):
            area += Int(columns[i+span-1])-Int(columns[i-1])
            values[i] = UInt8((area+size//2)//size)

    def coverage(self, x: Int, y: Int, radius: Int) -> UInt8:
        var area = self._data.value()[]._area(x-radius,y-radius,x+radius+1,y+radius+1,self.base)
        var size = (2*radius+1)*(2*radius+1)
        return UInt8((area+size//2)//size)
