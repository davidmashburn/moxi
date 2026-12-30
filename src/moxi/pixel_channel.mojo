"""Immutable binary pixel selections with an editable box feather."""
from std.bit import pop_count
from std.collections import Dict, List, Optional
from std.memory import ArcPointer, Pointer


comptime SIDE = 64
comptime LIMIT = 1 << 20
comptime STRIDE = LIMIT//SIDE
# 4 MiB of row bits across a composed selection. Directories cost extra.
comptime MAX_CHANNEL_TILES = 8192


def low_bits(n: Int) -> UInt64:
    return ~UInt64(0) if n == SIDE else (UInt64(1) << UInt64(n))-1


struct PixelChannel(Movable):
    """Each bit flips the default within the finite source layer.

    A transparent seed can select a million-square empty plane with no
    tiles. Only the positions which differ from empty space cost storage.
    """
    var width: Int
    var height: Int
    var _base: Bool
    var _tiles: Dict[Int,List[UInt64]]

    def __init__(out self, width: Int, height: Int, base: Bool) raises:
        if not 0 < width <= LIMIT or not 0 < height <= LIMIT:
            raise Error("Invalid pixel channel size")
        self.width = width
        self.height = height
        self._base = base
        self._tiles = Dict[Int,List[UInt64]]()

    def add(mut self, x: Int, y: Int, differences: UInt64) raises:
        """Union an aligned row of exceptions into a channel under construction."""
        if not differences:
            return
        if x%SIDE or not 0 <= x < self.width or not 0 <= y < self.height:
            raise Error("Invalid pixel channel row")
        var key = (y//SIDE)*STRIDE+x//SIDE
        if key not in self._tiles:
            if len(self._tiles) >= MAX_CHANNEL_TILES:
                raise Error("Color selection covers too many tiles")
            self._tiles[key] = List[UInt64](length=SIDE,fill=0)
        self._tiles[key][y%SIDE] |= differences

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
            ref rows = self._tiles[key]
            var total = 0
            for i in range(max(y0-y,0),min(y1-y,SIDE)):
                total += Int(pop_count(rows[i] & mask))
            return total
        except:
            return 0

    def _area(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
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
        return (x1-x0)*(y1-y0)-total if self._base else total


struct ChannelRef(ImplicitlyCopyable, Equatable):
    """The marquee stores the page origin. Copies share a frozen snapshot."""
    var _data: Optional[ArcPointer[PixelChannel]]

    def __init__(out self):
        self._data = None

    def __init__(out self, var channel: PixelChannel):
        self._data = Optional(ArcPointer(channel^))

    def __eq__(self, other: Self) -> Bool:
        if not self._data or not other._data:
            return Bool(self._data) == Bool(other._data)
        return Pointer(to=self._data.value()[]) == Pointer(to=other._data.value()[])

    def active(self) -> Bool:
        return Bool(self._data)

    def tiles(self) -> Int:
        return len(self._data.value()[]._tiles) if self._data else 0

    def uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        var area = self._data.value()[]._area(left,top,right,bottom)
        if area == 0:
            return 0
        return 255 if area == (right-left)*(bottom-top) else -1

    def coverage(self, x: Int, y: Int, radius: Int) -> UInt8:
        var area = self._data.value()[]._area(x-radius,y-radius,x+radius+1,y+radius+1)
        var size = (2*radius+1)*(2*radius+1)
        return UInt8((area*255+size//2)//size)
