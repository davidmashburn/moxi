"""Bounded neighborhood filtering of sparse, straight-alpha RGBA8 tiles."""
from std.collections import Dict, List
from .pixel_kernel import ColorSum, FOCUS_RADIUS, weighted, filter_color
from .pixel_tiles import PixelPlane, TileBounds, MAX_SIDE, TILE_SIDE


comptime MAX_RADIUS = 16
comptime MAX_SHARPEN = 200
comptime SHARPEN_RADIUS = FOCUS_RADIUS
comptime _STRIDE = MAX_SIDE//TILE_SIDE


comptime _WideSum = SIMD[DType.int64,4]


def _kernel_v1(radius: Int) -> List[Int32]:
    """Freeze the journal weights independently of the host math library."""
    # One half per radius, center first. Nearest integer to
    # 512 * exp(-0.5 * (3 * distance / (radius+1))²).
    comptime assert MAX_RADIUS == 16
    var weights: List[Int32] = [
        512, 166,
        512, 311, 69,
        512, 386, 166, 41,
        512, 428, 249, 101, 29,
        512, 452, 311, 166, 69, 22,
        512, 467, 355, 224, 118, 52, 19,
        512, 477, 386, 272, 166, 88, 41, 16,
        512, 484, 410, 311, 210, 128, 69, 34, 15,
        512, 489, 428, 341, 249, 166, 101, 56, 29, 13,
        512, 493, 441, 366, 282, 202, 134, 83, 47, 25, 12,
        512, 496, 452, 386, 311, 234, 166, 111, 69, 41, 22, 12,
        512, 499, 460, 403, 334, 263, 196, 139, 93, 59, 36, 20, 11,
        512, 500, 467, 416, 355, 288, 224, 166, 118, 80, 52, 32, 19, 11,
        512, 502, 473, 428, 372, 311, 249, 192, 142, 101, 69, 46, 29, 17, 10,
        512, 503, 477, 437, 386, 330, 272, 216, 166, 123, 88, 61, 41, 26, 16, 10,
        512, 504, 481, 445, 399, 347, 292, 239, 189, 145, 108, 78, 54, 37, 24, 15, 10,
    ]
    var base = (radius-1)*(radius+2)//2
    var kernel = List[Int32](capacity=2*radius+1)
    for i in range(-radius,radius+1):
        kernel.append(weights[base+abs(i)])
    return kernel^


struct _Gaussian(Movable):
    """Separable Gaussian with one tile of unrounded horizontal sums."""
    var kernel: List[Int32]
    var mass: Int
    var horizontal: List[ColorSum]

    def __init__(out self, radius: Int):
        # sigma = (radius+1)/3. At most 33*512*255² per horizontal
        # channel fits in Int32. The second pass needs Int64.
        self.kernel = _kernel_v1(radius)
        self.mass = 0
        for w in self.kernel:
            self.mass += Int(w)
        self.mass *= self.mass
        self.horizontal = List[ColorSum](length=TILE_SIDE*(TILE_SIDE+2*radius),fill=ColorSum(0))

    def prepare(mut self, pixels: List[UInt32], mut row: List[ColorSum],
                stride: Int, width: Int, height: Int):
        for j in range(height+len(self.kernel)-1):
            for i in range(stride):
                row[i] = weighted(pixels[j*stride+i])
            for i in range(width):
                var total = ColorSum(0)
                for k in range(len(self.kernel)):
                    total += row[i+k]*self.kernel[k]
                self.horizontal[j*width+i] = total

    def sample(self, index: Int, width: Int) -> _WideSum:
        var total = _WideSum(0)
        for k in range(len(self.kernel)):
            total += self.horizontal[index+k*width].cast[DType.int64]()*Int64(self.kernel[k])
        return total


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
    var _columns: List[ColorSum]
    var _row: List[UInt32]
    var _weights: List[UInt8]
    var _gaussian: Optional[_Gaussian]

    def __init__(out self, radius: Int, sharpen: Int, gaussian: Bool = False) raises:
        if not 1 <= radius <= MAX_RADIUS or not 0 <= sharpen <= MAX_SHARPEN:
            raise Error("Invalid box filter")
        self._gaussian = None
        if gaussian:
            if sharpen:
                raise Error("Gaussian requires blur")
            self._gaussian = _Gaussian(radius)
        self._radius = radius
        self._sharpen = sharpen
        self._cursor = 0
        self._seen = Dict[Int,Bool]()
        self._dest = List[Int]()
        var side = TILE_SIDE+2*radius
        self._pixels = List[UInt32](length=side*side,fill=0)
        self._columns = List[ColorSum](length=side,fill=ColorSum(0))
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
        if self._gaussian:
            ref blur = self._gaussian.value()
            blur.prepare(self._pixels,self._columns,stride,width,box.bottom-box.y)
            for y in range(box.y,box.bottom):
                var level = plane.selection_row(box.x,y,self._weights)
                if not level:
                    continue
                var changed = False
                for i in range(width):
                    var old = self._pixels[(y-box.y+r)*stride+r+i]
                    var total = blur.sample((y-box.y)*width+i,width)
                    var weight = Int(self._weights[i]) if level < 0 else level
                    var color = filter_color(old,total,blur.mass,weight,locked,0)
                    self._row[i] = color
                    changed = changed or old != color
                if changed:
                    plane.put_run(box.x,y,self._row,width)
            return
        for x in range(stride):
            self._columns[x] = ColorSum(0)
        for j in range(diameter-1):
            for x in range(stride):
                self._columns[x] += weighted(self._pixels[j*stride+x])
        for y in range(box.y,box.bottom):
            var top = (y-box.y)*stride
            var last = top+(diameter-1)*stride
            for x in range(stride):
                self._columns[x] += weighted(self._pixels[last+x])
                if top:
                    self._columns[x] -= weighted(self._pixels[top-stride+x])
            var level = plane.selection_row(box.x,y,self._weights)
            if not level:
                continue
            var total = ColorSum(0)
            for i in range(diameter-1):
                total += self._columns[i]
            var changed = False
            for i in range(width):
                total += self._columns[i+diameter-1]
                var old = self._pixels[top+r*stride+r+i]
                var weight = Int(self._weights[i]) if level < 0 else level
                var color = filter_color(old,total,diameter*diameter,weight,locked,self._sharpen)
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
        return self.complete(len(keys))

    def complete(self, count: Int) -> Bool:
        return self._cursor == count and not len(self._dest)
