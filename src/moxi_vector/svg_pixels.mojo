"""Incremental plain SVG images in layer coordinates, clipped to the page."""
from std.math import ceil, isfinite
from moxi.pixel_tiles import PixelPlane, TileBounds, MAX_SIDE, TILE_SIDE
from moxi.png_writer import PngWriter
from .svg_stream import SvgByteSink, SvgStream

comptime _ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
comptime _SCAN_TILES = 8
comptime _IMAGE_SIDE = 8192
comptime _IMAGE_PIXELS = 4096*4096


def pixel_extent(length: Float64) raises -> Int:
    if not isfinite(length) or length <= 0:
        raise Error("Invalid SVG page")
    # A translated plane cannot reach farther than this.
    return Int(ceil(min(length,Float64(2*MAX_SIDE))))


def pixel_clip(plane: PixelPlane, x: Int, y: Int, width: Int, height: Int) -> TileBounds:
    return TileBounds(max(0,-x),max(0,-y),min(plane.width,width-x),min(plane.height,height-y))


struct _DataUrl(Movable):
    var output: List[UInt8]
    var word: Int
    var bits: Int

    def __init__(out self):
        self.output = List[UInt8](capacity=11264)
        self.word = 0
        self.bits = 0

    def emit[S: SvgByteSink](mut self, mut stream: SvgStream[S], data: List[UInt8], last: Bool) raises:
        var alphabet = String(_ALPHABET)
        var chars = alphabet.as_bytes()
        self.output.clear()
        for byte in data:
            self.word = (self.word << 8) | Int(byte)
            self.bits += 8
            while self.bits >= 6:
                self.bits -= 6
                self.output.append(chars[(self.word >> self.bits) & 63])
            self.word &= (1 << self.bits)-1
        if last and self.bits:
            self.output.append(chars[self.word << (6-self.bits)])
            self.output.append(61)
            if self.bits == 2:
                self.output.append(61)
            self.bits = 0
            self.word = 0
        stream._emit(String(from_utf8_lossy=Span(self.output)))


def _bounds(boxes: List[TileBounds]) -> TileBounds:
    var area = boxes[0]
    for box in boxes:
        area.x = min(area.x,box.x)
        area.y = min(area.y,box.y)
        area.right = max(area.right,box.right)
        area.bottom = max(area.bottom,box.bottom)
    return area


def _gap(boxes: List[TileBounds], start: Int, end: Int, horizontal: Bool) -> Int:
    """Find an empty tile strip near the middle. Each box fits in one tile."""
    var low = start//TILE_SIDE
    var high = (end-1)//TILE_SIDE
    var used = List[UInt8](length=high-low+1,fill=0)
    for box in boxes:
        used[(box.x if horizontal else box.y)//TILE_SIDE-low] = 1
    var middle = (high-low)//2
    for i in range(middle+1):
        if not used[middle-i]:
            return (low+middle-i)*TILE_SIDE
        if not used[middle+i]:
            return (low+middle+i)*TILE_SIDE
    return 0


struct SvgPixels(Movable):
    """Scan only stored tiles. Emit ordinary pictures as a single image.

    Bisect sparse regions instead of encoding a page-sized transparent gap.
    Keep neighbors together across tile boundaries where possible. Split
    continuous artwork only when the image exceeds the decoder safety cap.
    """
    var _keys: List[Int]
    var _index: Int
    var _pending: List[List[TileBounds]]
    var _clip: TileBounds
    var _writer: Optional[PngWriter]
    var _url: _DataUrl

    def __init__(out self, plane: PixelPlane, x: Int, y: Int, width: Int, height: Int) raises:
        self._keys = plane.stored_keys()
        self._index = 0
        self._pending = List[List[TileBounds]]()
        self._pending.append(List[TileBounds](capacity=len(self._keys)))
        self._clip = pixel_clip(plane,x,y,width,height)
        self._writer = None
        self._url = _DataUrl()

    def _scan(mut self, plane: PixelPlane) raises:
        var end = min(self._index+_SCAN_TILES,len(self._keys))
        while self._index < end:
            var key = self._keys[self._index]
            self._index += 1
            var tile = plane.stored_bounds(key)
            if (tile.x >= self._clip.right or tile.y >= self._clip.bottom
                    or tile.right <= self._clip.x or tile.bottom <= self._clip.y):
                continue
            var area = TileBounds(plane.width,plane.height,0,0)
            plane.include_visible(key,area)
            area.x = max(self._clip.x,area.x)
            area.y = max(self._clip.y,area.y)
            area.right = min(self._clip.right,area.right)
            area.bottom = min(self._clip.bottom,area.bottom)
            if area.x < area.right and area.y < area.bottom:
                self._pending[0].append(area)

    def _split(mut self, boxes: List[TileBounds], area: TileBounds) -> Bool:
        var w = area.right-area.x
        var h = area.bottom-area.y
        var large = max(w,h) > _IMAGE_SIDE or w*h > _IMAGE_PIXELS
        if not large and w*h <= max(256*256,4*len(boxes)*TILE_SIDE*TILE_SIDE):
            return False
        var horizontal = w >= h
        var cut = 0
        for _ in range(2):
            cut = (_gap(boxes,area.x,area.right,True) if horizontal
                   else _gap(boxes,area.y,area.bottom,False))
            if cut:
                break
            horizontal = not horizontal
        if not cut:
            if not large:
                return False
            var mid = (area.x+area.right)//2 if horizontal else (area.y+area.bottom)//2
            cut = (mid//TILE_SIDE)*TILE_SIDE
        var left = List[TileBounds]()
        var right = List[TileBounds]()
        for box in boxes:
            if (box.x if horizontal else box.y) < cut:
                left.append(box)
            else:
                right.append(box)
        self._pending.append(right^)
        self._pending.append(left^)
        return True

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S], plane: PixelPlane,
                               x: Int, y: Int) raises -> Bool:
        if self._index < len(self._keys):
            self._scan(plane)
            return False
        if not self._writer:
            if not len(self._pending):
                return True
            var boxes = self._pending.pop()
            if not len(boxes):
                return not len(self._pending)
            var area = _bounds(boxes)
            if self._split(boxes,area):
                return False
            stream._emit(String('<image xmlns:xlink="http://www.w3.org/1999/xlink" x="',x+area.x,
                                '" y="',y+area.y,'" width="',area.right-area.x,
                                '" height="',area.bottom-area.y,
                                '" preserveAspectRatio="none" xlink:href="data:image/png;base64,'))
            self._writer = PngWriter(plane,area)
        var done = self._writer.value().advance(plane)
        self._url.emit(stream,self._writer.value().output,done)
        if not done:
            return False
        stream._emit('"/>\n')
        self._writer = None
        return not len(self._pending)
