"""Color matching, four-connected paint fill, color and alpha selections."""
from .pixel_channel import PixelChannel, SIDE, LIMIT, low_bits
from .pixel_marquee import PixelMarquee
from std.collections import Dict, List
from .pixel_tiles import MAX_SIDE, PixelPlane, TILE_SIDE, _address
from .pixel_pattern import PixelPattern


# Two 64-bit row masks per row, plus at most one pending item per row.
comptime MAX_MASK_TILES = 8192
comptime _STRIDE = MAX_SIDE//TILE_SIDE


@fieldwise_init
struct _Row(ImplicitlyCopyable):
    var x: Int
    var y: Int


def _matched(a: UInt32, b: UInt32, tolerance: Int) -> Bool:
    # Invisible RGB is not a boundary. For partially transparent pixels use
    # the largest difference among premultiplied color channels and alpha.
    if a == b or not ((a | b) & 255):
        return True
    if not tolerance:
        return False
    var aa = Int(a & 255)
    var ba = Int(b & 255)
    if abs(aa-ba) > tolerance:
        return False
    comptime for channel in range(3):
        var shift = UInt32(8+8*channel)
        var ca = Int((a >> shift) & 255)*aa
        var cb = Int((b >> shift) & 255)*ba
        if abs(ca-cb) > tolerance*255:
            return False
    return True


def _spread(seeds: UInt64, allowed: UInt64) -> UInt64:
    """Connect seeds within uninterrupted runs by doubling reach each step."""
    var result = seeds & allowed
    if not result or result == allowed:
        return result
    var left = allowed
    var right = allowed
    comptime for step in range(6):
        var d = UInt64(1 << step)
        result |= ((result << d) & left) | ((result >> d) & right)
        left &= left << d
        right &= right >> d
    return result


struct _Wave(Movable):
    """Track pending seeds and visited or blocked cells, one tile row at a time."""
    var _masks: Dict[Int,List[UInt64]]
    var _stack: List[_Row]
    var _limit: Int

    def __init__(out self, limit: Int):
        self._limit = limit
        self._stack = List[_Row]()
        self._masks = Dict[Int,List[UInt64]]()

    def start(mut self, x: Int, y: Int) raises:
        self._request(x-x%TILE_SIDE,y,UInt64(1) << UInt64(x%TILE_SIDE))

    def pending(self) -> Bool:
        return len(self._stack) != 0

    def pop(mut self) -> _Row:
        return self._stack.pop()

    def _request(mut self, x: Int, y: Int, seeds: UInt64) raises:
        var key = (y//TILE_SIDE)*_STRIDE+x//TILE_SIDE
        var row = y%TILE_SIDE
        if key not in self._masks:
            if len(self._masks) == self._limit:
                raise Error("Connected area covers too many tiles")
            self._masks[key] = List[UInt64](length=2*TILE_SIDE,fill=0)
        ref masks = self._masks[key]
        var new = seeds & ~masks[row]
        if new:
            if not masks[row+TILE_SIDE]:
                self._stack.append(_Row(x,y))
            masks[row+TILE_SIDE] |= new

    def reach(mut self, x: Int, y: Int, allowed: UInt64, width: Int, height: Int) raises -> UInt64:
        var key = (y//TILE_SIDE)*_STRIDE+x//TILE_SIDE
        var row = y%TILE_SIDE
        ref masks = self._masks[key]
        var reached = _spread(masks[row+TILE_SIDE],allowed & ~masks[row])
        masks[row+TILE_SIDE] = 0
        masks[row] |= reached | ~allowed
        if not reached:
            return 0
        if x and reached & 1:
            self._request(x-TILE_SIDE,y,UInt64(1) << 63)
        if x+TILE_SIDE < width and reached >> 63:
            self._request(x+TILE_SIDE,y,1)
        if y:
            self._request(x,y-1,reached)
        if y+1 < height:
            self._request(x,y+1,reached)
        return reached


struct PixelFlood(Movable):
    """Use one fresh plane edit. Finish or cancel it before changing the layer."""
    var _wave: _Wave
    var _colors: List[UInt32]
    var _weights: List[UInt8]
    var _seed: UInt32
    var _source: UInt32
    var _pattern: PixelPattern
    var _tolerance: Int

    def __init__(out self, plane: PixelPlane, x: Int, y: Int, source: UInt32,
                 tolerance: Int = 0, limit: Int = MAX_MASK_TILES,
                 pattern: PixelPattern = PixelPattern()) raises:
        comptime assert TILE_SIDE == 64
        if (not plane.contains(x,y) or not 0 <= tolerance <= 255
                or not 1 <= limit <= MAX_MASK_TILES or plane.pending_count()):
            raise Error("Invalid pixel fill")
        self._seed = plane.sample(x,y,False)
        self._source = source
        self._pattern = pattern
        self._tolerance = tolerance
        self._wave = _Wave(limit)
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)
        self._weights = List[UInt8](length=TILE_SIDE,fill=0)
        if source & 255 and (pattern.active() or source != self._seed or tolerance or (source & 255) != 255):
            self._wave.start(x,y)

    def _step(mut self, mut plane: PixelPlane) raises:
        var item = self._wave.pop()
        var x = item.x
        var y = item.y
        var level = plane.selection_row(x,y,self._weights)
        if not level:
            _ = self._wave.reach(x,y,0,plane.width,plane.height)
            return
        var locked = plane.row_before_edit(x,y,self._colors)
        var allowed = UInt64(0)
        for i in range(min(TILE_SIDE,plane.width-x)):
            var color = self._colors[i]
            if ((not locked or color & 255) and (level == 255 or self._weights[i])
                    and _matched(color,self._seed,self._tolerance)):
                allowed |= UInt64(1) << UInt64(i)
        var reached = self._wave.reach(x,y,allowed,plane.width,plane.height)
        if reached:
            if self._pattern.active():
                self._pattern_row(plane,x,y,reached,level)
            else:
                plane._paint_row_once(x,y,reached,self._source,self._colors,level,self._weights)

    def _pattern_row(mut self, mut plane: PixelPlane, x: Int, y: Int, bits: UInt64, level: Int) raises:
        # Transparent samples leave holes without interrupting connectivity.
        # A later wave can reach a different part of this same tile row.
        var changed = UInt64(0)
        var opacity = self._source & 255
        for i in range(TILE_SIDE):
            var bit = UInt64(1) << UInt64(i)
            if not (bits & bit):
                continue
            var color = self._pattern.sample(x+i,y)
            var weight = UInt32(255) if level == 255 else UInt32(self._weights[i])
            var alpha = ((color & 255)*opacity*weight+32512)//65025
            if not alpha:
                continue
            var old = self._colors[i]
            var result = plane._over(old,color,alpha)
            if result != old:
                changed |= bit
                self._colors[i] = result
        if changed:
            var key, offset = _address(x,y)
            plane._write_row(key,offset,y,changed,self._colors)

    def advance(mut self, mut plane: PixelPlane, rows: Int) raises -> Bool:
        """Process up to rows aligned spans, reporting completion. Abort on error."""
        try:
            for _ in range(rows):
                if not self._wave.pending():
                    break
                self._step(plane)
        except error:
            plane.cancel()
            raise error^
        return not self._wave.pending()


struct ColorSelection(Movable):
    """Read the same committed layer until complete. Drop to cancel.

    Global color and alpha searches visit only stored rows. A connected
    search expands through matching neighbors including empty tiles.
    Compose the finished snapshot with the previous marquee afterward.
    """
    var _channel: PixelChannel
    var _wave: _Wave
    var _failed: Bool
    var _keys: List[Int]
    var _row: Int
    var _seed: UInt32
    var _tolerance: Int
    var _colors: List[UInt32]
    var alpha: Bool

    def __init__(out self, plane: PixelPlane) raises:
        """Capture straight alpha, including faint edges, without a seed."""
        comptime assert SIDE == TILE_SIDE and LIMIT == MAX_SIDE
        self.alpha = True
        self._seed = 0
        self._tolerance = 0
        self._wave = _Wave(MAX_MASK_TILES)
        self._failed = False
        self._row = 0
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)
        self._keys = plane.stored_keys()
        self._channel = PixelChannel(plane.width,plane.height,False)

    def __init__(out self, plane: PixelPlane, x: Int, y: Int, contiguous: Bool,
                 tolerance: Int = 0, limit: Int = MAX_MASK_TILES) raises:
        comptime assert SIDE == TILE_SIDE and LIMIT == MAX_SIDE
        if (not plane.contains(x,y) or not 0 <= tolerance <= 255
                or not 1 <= limit <= MAX_MASK_TILES):
            raise Error("Invalid color selection")
        self.alpha = False
        self._seed = plane.sample(x,y,False)
        self._tolerance = tolerance
        self._wave = _Wave(limit)
        self._failed = False
        self._row = 0
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)
        self._keys = List[Int]()
        var all_pixels = tolerance == 255 or not plane.tile_count()
        var base = all_pixels or (not contiguous and _matched(0,self._seed,tolerance))
        self._channel = PixelChannel(plane.width,plane.height,base)
        if not all_pixels:
            if contiguous:
                self._wave.start(x,y)
            else:
                self._keys = plane.stored_keys()

    def ready(self) -> Bool:
        return not self._failed and not len(self._keys) and not self._wave.pending()

    def advance(mut self, plane: PixelPlane, rows: Int) raises -> Bool:
        if self._failed:
            raise Error("Discard the failed selection")
        try:
            self._scan(plane,rows)
        except error:
            # A failed row can already have consumed the last pending
            # seed. Never let finish publish the partial result.
            self._failed = True
            raise error^
        return self.ready()

    def _scan(mut self, plane: PixelPlane, rows: Int) raises:
        if plane.width != self._channel.width or plane.height != self._channel.height:
            raise Error("Color selection layer changed")
        for _ in range(rows):
            if self.ready():
                break
            var connected = self._wave.pending()
            var x: Int
            var y: Int
            if connected:
                var pos = self._wave.pop()
                x = pos.x
                y = pos.y
            else:
                var box = plane.stored_bounds(self._keys[len(self._keys)-1])
                x = box.x
                y = box.y+self._row
                self._row += 1
                if y+1 == box.bottom:
                    _ = self._keys.pop()
                    self._row = 0
            var n = min(TILE_SIDE,plane.width-x)
            plane.committed_span(x,y,n,self._colors)
            if self.alpha:
                self._channel.add_alpha(x,y,self._colors)
                continue
            var bits = UInt64(0)
            for i in range(n):
                if _matched(self._colors[i],self._seed,self._tolerance):
                    bits |= UInt64(1) << UInt64(i)
            if connected:
                bits = self._wave.reach(x,y,bits,plane.width,plane.height)
            elif self._channel._base:
                bits ^= low_bits(n)
            self._channel.add(x,y,bits)

    def finish(deinit self, x: Int, y: Int, feather: Int = 0) raises -> PixelMarquee:
        if not self.ready():
            raise Error("Color selection is incomplete")
        return PixelMarquee.from_channel(self._channel^,x,y,feather)
