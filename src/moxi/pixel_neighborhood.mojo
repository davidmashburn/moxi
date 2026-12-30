"""Bounded box filtering of sparse, straight-alpha RGBA8 tiles."""
from std.collections import Dict, List
from .pixel_tiles import PixelPlane, TileBounds, MAX_SIDE, TILE_SIDE


comptime MAX_RADIUS = 16
comptime MAX_SHARPEN = 200
comptime SHARPEN_RADIUS = 2
comptime _STRIDE = MAX_SIDE//TILE_SIDE
# Even the largest window sums at most 33*33*255*255 per channel.
comptime _Sum = SIMD[DType.int32,4]


def _weighted(color: UInt32) -> _Sum:
    var a = Int32(color & 255)
    return _Sum(Int32(color >> 24)*a,Int32((color >> 16) & 255)*a,
                Int32((color >> 8) & 255)*a,a)


def _filter(old: UInt32, total: _Sum, count: Int, weight: Int,
            locked: Bool, sharpen: Int) -> UInt32:
    var alpha = Int(old & 255)
    var mass = Int(total[3])
    if not weight or not mass or (not alpha and (locked or sharpen)):
        return old
    var target = alpha if locked or sharpen else (mass+count//2)//count
    var divisor = alpha*(255-weight)+target*weight
    var result = UInt32((divisor+127)//255)
    if not result:
        return old & 0xFFFFFF00
    comptime for c in range(3):
        var shift = UInt32(24-8*c)
        var before = Int((old >> shift) & 255)
        var mean = (Int(total[c])+mass//2)//mass
        var after = mean
        if sharpen:
            after = min(255,max(0,(before*100+(before-mean)*sharpen+50)//100))
        # Interpolate in premultiplied space so an invisible pixel's
        # hidden RGB never tints its newly visible neighbors.
        var value = after
        if weight < 255 and alpha:
            value = (before*alpha*(255-weight)+after*target*weight+divisor//2)//divisor
        result |= UInt32(value) << shift
    return result


struct BoxFilter(Movable):
    """Slide a column sum per x across a tile plus a clamped source border.

    The source is always the committed layer. The selection masks the
    output only. Scratch pixels and column sums are reused across tiles.
    """
    var _radius: Int
    var _sharpen: Int
    var _cursor: Int
    var _seen: Dict[Int,Bool]
    var _dest: List[Int]
    var _pixels: List[UInt32]
    var _columns: List[_Sum]
    var _row: List[UInt32]
    var _weights: List[UInt8]

    def __init__(out self, radius: Int, sharpen: Int) raises:
        if not 1 <= radius <= MAX_RADIUS or not 0 <= sharpen <= MAX_SHARPEN:
            raise Error("Invalid box filter")
        self._radius = radius
        self._sharpen = sharpen
        self._cursor = 0
        self._seen = Dict[Int,Bool]()
        self._dest = List[Int]()
        var side = TILE_SIDE+2*radius
        self._pixels = List[UInt32](length=side*side,fill=0)
        self._columns = List[_Sum](length=side,fill=_Sum(0))
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._weights = List[UInt8](length=TILE_SIDE,fill=0)

    def _read(mut self, plane: PixelPlane, box: TileBounds, stride: Int) raises -> Bool:
        var r = self._radius
        var width = box.right-box.x
        var locked = False
        for j in range(box.bottom-box.y+2*r):
            var y = min(plane.height-1,max(0,box.y+j-r))
            var start = j*stride
            locked = plane.row_before_edit(box.x,y,self._row)
            for i in range(width):
                self._pixels[start+r+i] = self._row[i]
            if box.x:
                _ = plane.row_before_edit(box.x-TILE_SIDE,y,self._row)
                for i in range(r):
                    self._pixels[start+i] = self._row[TILE_SIDE-r+i]
            else:
                for i in range(r):
                    self._pixels[start+i] = self._pixels[start+r]
            if box.right < plane.width:
                _ = plane.row_before_edit(box.right,y,self._row)
                for i in range(r):
                    self._pixels[start+r+width+i] = self._row[min(i,plane.width-1-box.right)]
            else:
                for i in range(r):
                    self._pixels[start+r+width+i] = self._pixels[start+r+width-1]
        return locked

    def _apply(mut self, mut plane: PixelPlane, box: TileBounds) raises:
        var r = self._radius
        var width = box.right-box.x
        var stride = width+2*r
        var diameter = 2*r+1
        var locked = self._read(plane,box,stride)
        for x in range(stride):
            self._columns[x] = _Sum(0)
        for j in range(diameter-1):
            for x in range(stride):
                self._columns[x] += _weighted(self._pixels[j*stride+x])
        for y in range(box.y,box.bottom):
            var top = (y-box.y)*stride
            var last = top+(diameter-1)*stride
            for x in range(stride):
                self._columns[x] += _weighted(self._pixels[last+x])
                if top:
                    self._columns[x] -= _weighted(self._pixels[top-stride+x])
            var level = plane.selection_row(box.x,y,self._weights)
            if not level:
                continue
            var total = _Sum(0)
            for i in range(diameter-1):
                total += self._columns[i]
            var changed = False
            for i in range(width):
                total += self._columns[i+diameter-1]
                var old = self._pixels[top+r*stride+r+i]
                var weight = Int(self._weights[i]) if level < 0 else level
                var color = _filter(old,total,diameter*diameter,weight,locked,self._sharpen)
                self._row[i] = color
                changed = changed or old != color
                total -= self._columns[i]
            if changed:
                plane.put_run(box.x,y,self._row,width)

    def advance(mut self, mut plane: PixelPlane, keys: List[Int], tiles: Int) raises -> Bool:
        """Only blur can spread color into previously absent tiles."""
        comptime assert MAX_RADIUS <= TILE_SIDE
        for _ in range(tiles):
            if not len(self._dest):
                if self._cursor == len(keys):
                    break
                var source = plane.stored_bounds(keys[self._cursor])
                self._cursor += 1
                if self._sharpen:
                    if plane.may_paint(source):
                        self._apply(plane,source)
                    continue
                for y in range(max(0,source.y-TILE_SIDE),min(plane.height,source.y+2*TILE_SIDE),TILE_SIDE):
                    for x in range(max(0,source.x-TILE_SIDE),min(plane.width,source.x+2*TILE_SIDE),TILE_SIDE):
                        var key = (y//TILE_SIDE)*_STRIDE+x//TILE_SIDE
                        if key not in self._seen:
                            self._seen[key] = True
                            self._dest.append(key)
                if not len(self._dest):
                    continue
            var key = self._dest.pop()
            var x = key%_STRIDE*TILE_SIDE
            var y = key//_STRIDE*TILE_SIDE
            var box = TileBounds(x,y,min(plane.width,x+TILE_SIDE),min(plane.height,y+TILE_SIDE))
            if plane.may_paint(box):
                self._apply(plane,box)
        return self._cursor == len(keys) and not len(self._dest)
