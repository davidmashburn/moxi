"""Alpha-weighted area reduction from ordered spans, with two scratch rows."""
from .pixel_kernel import weighted
from .pixel_scale import _color
from .pixel_tiles import MAX_SIDE
from .png_writer import PngRows

comptime _Sum = SIMD[DType.int64,4]
comptime THUMBNAIL_SIDE = 256


struct Thumbnail(Movable):
    """Never upscale. One source pixel overlaps at most two cells on each axis.

    The integer weight of one destination cell is source width times height.
    A channel sum is bounded by MAX_SIDE squared times 255 squared.
    """
    var width: Int
    var height: Int
    var _source_width: Int
    var _source_height: Int
    var _x: Int
    var _y: Int
    var _line: List[_Sum]
    var _total: List[_Sum]
    var _pixels: List[UInt32]

    def __init__(out self, width: Int, height: Int) raises:
        if not (1 <= width <= MAX_SIDE and 1 <= height <= MAX_SIDE):
            raise Error("Invalid thumbnail source dimensions")
        var span = max(THUMBNAIL_SIDE,max(width,height))
        self.width = max(1,(width*THUMBNAIL_SIDE+span//2)//span)
        self.height = max(1,(height*THUMBNAIL_SIDE+span//2)//span)
        self._source_width = width
        self._source_height = height
        self._x = 0
        self._y = 0
        self._line = List[_Sum](length=self.width,fill=_Sum(0))
        self._total = List[_Sum](length=self.width,fill=_Sum(0))
        self._pixels = List[UInt32](capacity=self.width*self.height)

    def append(mut self, x: Int, y: Int, n: Int, row: List[UInt32]) raises:
        if (x != self._x or y != self._y or y >= self._source_height
                or not 0 < n <= min(len(row),self._source_width-x)):
            raise Error("Expected consecutive thumbnail input")
        for i in range(n):
            var start = (x+i)*self.width
            var col = start//self._source_width
            var left = min(self.width,(col+1)*self._source_width-start)
            var value = weighted(row[i]).cast[DType.int64]()
            self._line[col] += value*Int64(left)
            if left < self.width:
                self._line[col+1] += value*Int64(self.width-left)
        self._x += n
        if self._x == self._source_width:
            self._finish_line()
            self._x = 0
            self._y += 1

    def _finish_line(mut self):
        var start = self._y*self.height
        var until = self._source_height-start%self._source_height
        var area = self._source_width*self._source_height
        for i in range(self.width):
            if until <= self.height:
                var total = self._total[i]+self._line[i]*Int64(until)
                self._pixels.append(_color(total,area,0))
                self._total[i] = self._line[i]*Int64(self.height-until)
            else:
                self._total[i] += self._line[i]*Int64(self.height)
            self._line[i] = _Sum(0)


@fieldwise_init
struct ThumbnailRows(PngRows):
    comptime Source = Thumbnail
    comptime preserve_hidden_rgb = False

    def gather(mut self, source: Thumbnail, x: Int, y: Int, n: Int,
               mut row: List[UInt32]) raises:
        if (source._y != source._source_height or not 0 <= y < source.height
                or not 0 <= x < source.width or not 0 < n <= min(source.width-x,len(row))):
            raise Error("Missing thumbnail pixels")
        for i in range(n):
            row[i] = source._pixels[y*source.width+x+i]
