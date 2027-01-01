"""Separable area reduction and bilinear expansion of straight-alpha sRGB."""
from .pixel_kernel import weighted
from .pixel_tiles import PixelPlane, TILE_SIDE, MAX_SIDE


comptime MIN_PERCENT = 25
comptime MAX_PERCENT = 400
# A five-cell side at 25% rounds to one. Allow two extra touched endpoints.
comptime _SPAN = 5*TILE_SIDE+2
# At most (2*MAX_SIDE)^2 * 255^2 per channel, less than 2^58.
comptime _Sum = SIMD[DType.int64,4]


struct ScaleAnchor(ImplicitlyCopyable, Equatable):
    """Fixed point on a 3 by 3 grid, numbered across each row from the top."""
    var index: Int
    comptime CENTER = 4
    comptime COUNT = 9

    def __init__(out self, index: Int = Self.CENTER):
        self.index = index

    def valid(self) -> Bool:
        return 0 <= self.index < Self.COUNT

    def horizontal(self) -> Int:
        return self.index%3-1

    def vertical(self) -> Int:
        return self.index//3-1

    @staticmethod
    def _position(side: Int, length: Int) -> Int:
        # Match the legacy whole-pixel center, including odd/even pairs.
        return 0 if side < 0 else length if side > 0 else length//2

    def x(self, width: Int) -> Int:
        return Self._position(self.horizontal(),width)

    def y(self, height: Int) -> Int:
        return Self._position(self.vertical(),height)

    def dx(self, source: Int, target: Int) -> Int:
        return self.x(source)-self.x(target)

    def dy(self, source: Int, target: Int) -> Int:
        return self.y(source)-self.y(target)


def scaled(side: Int, percent: Int) -> Int:
    return max(1,(side*percent+50)//100)


def valid_dimension(source: Int, dest: Int) -> Bool:
    return 1 <= source <= MAX_SIDE and 1 <= dest <= MAX_SIDE


struct _Axis(ImplicitlyCopyable):
    """Nonzero source interval, inclusive, and its integer weights."""
    var first: Int
    var last: Int
    var nearest: Int
    var left: Int
    var right: Int
    var step: Int
    var total: Int

    def __init__(out self, i: Int, source: Int, dest: Int, nearest: Bool):
        self.nearest = ((2*i+1)*source)//(2*dest)
        self.step = dest
        if nearest or source == dest:
            self.first = self.nearest
            self.last = self.first
            self.total = 1
            self.left = 1
            self.right = 0
        elif source > dest:
            # Intersection of each source pixel with [i,i+1), in units
            # of 1/dest of a source pixel. No skipped cells on reduction.
            var start = i*source
            var stop = start+source
            self.first = start//dest
            self.last = (stop-1)//dest
            self.left = (self.first+1)*dest-start
            self.right = stop-self.last*dest
            self.total = source
        else:
            # Evaluate between pixel centers. Clamp once at the layer edge.
            self.total = 2*dest
            var pos = min((source-1)*self.total,max(0,(2*i+1)*source-dest))
            self.first = pos//self.total
            self.right = pos%self.total
            self.left = self.total-self.right
            self.last = self.first+Int(self.right != 0)

    def weight(self, index: Int) -> Int:
        return self.left if index == self.first else self.right if index == self.last else self.step


def _color(total: _Sum, divisor: Int, hidden: UInt32) -> UInt32:
    var mass = Int(total[3])
    if not mass:
        return hidden
    var color = UInt32((mass+divisor//2)//divisor)
    comptime for c in range(3):
        color |= UInt32((Int(total[c])+mass//2)//mass) << UInt32(24-8*c)
    return color


def blend_four(p: UInt32, q: UInt32, r: UInt32, s: UInt32, a: Int, b: Int,
               c: Int, d: Int, area: Int, hidden: UInt32) -> UInt32:
    """Bilinear taps in premultiplied space with caller-defined edge rules."""
    var total = weighted(p).cast[DType.int64]()*Int64(a)
    total += weighted(q).cast[DType.int64]()*Int64(b)
    total += weighted(r).cast[DType.int64]()*Int64(c)
    total += weighted(s).cast[DType.int64]()*Int64(d)
    return _color(total,area,hidden)


struct PixelScaler(Movable):
    """Scratch space for one bounded destination row and its source taps."""
    var _nearest: Bool
    var _columns: List[_Axis]
    var _pixels: List[UInt32]
    var _row: List[UInt32]
    var _totals: List[_Sum]

    def __init__(out self, source: PixelPlane, width: Int, height: Int, nearest: Bool) raises:
        if not valid_dimension(source.width,width) or not valid_dimension(source.height,height):
            raise Error("Invalid scaled layer size")
        self._nearest = nearest
        self._columns = List[_Axis](length=TILE_SIDE,fill=_Axis(0,1,1,True))
        self._pixels = List[UInt32](length=_SPAN,fill=0)
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._totals = List[_Sum](length=TILE_SIDE,fill=_Sum(0))

    def tile(mut self, source: PixelPlane, mut dest: PixelPlane, x: Int, y: Int) raises:
        var width = min(TILE_SIDE,dest.width-x)
        for i in range(width):
            self._columns[i] = _Axis(x+i,source.width,dest.width,self._nearest)
        var left = self._columns[0].first
        var count = self._columns[width-1].last-left+1
        if count > len(self._pixels):
            if not self._nearest:
                raise Error("Use the sparse sampler for a large reduction")
            # Distant centers still need only one committed pixel each.
            # Never expand the row buffer to span the gaps between taps.
            for row in range(y,min(dest.height,y+TILE_SIDE)):
                var sy = _Axis(row,source.height,dest.height,True).nearest
                for i in range(width):
                    self._row[i] = source.sample(self._columns[i].nearest,sy,False)
                dest.put_run(x,row,self._row,width)
            return
        for row in range(y,min(dest.height,y+TILE_SIDE)):
            var v = _Axis(row,source.height,dest.height,self._nearest)
            if self._nearest:
                source.committed_span(left,v.nearest,count,self._pixels)
                for i in range(width):
                    self._row[i] = self._pixels[self._columns[i].nearest-left]
            else:
                for i in range(width):
                    self._totals[i] = _Sum(0)
                for sy in range(v.first,v.last+1):
                    source.committed_span(left,sy,count,self._pixels)
                    var wy = v.weight(sy)
                    for i in range(width):
                        var u = self._columns[i]
                        if sy == v.nearest:
                            self._row[i] = self._pixels[u.nearest-left]
                        var sum = _Sum(0)
                        for sx in range(u.first,u.last+1):
                            var pixel = self._pixels[sx-left]
                            sum += weighted(pixel).cast[DType.int64]()*Int64(u.weight(sx))
                        self._totals[i] += sum*Int64(wy)
                for i in range(width):
                    self._row[i] = _color(self._totals[i],v.total*self._columns[i].total,self._row[i])
            dest.put_run(x,row,self._row,width)
