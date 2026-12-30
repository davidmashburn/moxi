"""Incremental four-connected paint fill on a sparse RGBA8 plane."""
from std.collections import Dict, List
from .pixel_tiles import MAX_SIDE, PixelPlane, TILE_SIDE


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


struct PixelFlood(Movable):
    """Use one fresh plane edit. Finish or cancel it before changing the layer."""
    var _masks: Dict[Int,List[UInt64]]
    var _stack: List[_Row]
    var _colors: List[UInt32]
    var _weights: List[UInt8]
    var _seed: UInt32
    var _source: UInt32
    var _tolerance: Int
    var _limit: Int

    def __init__(out self, plane: PixelPlane, x: Int, y: Int, source: UInt32,
                 tolerance: Int = 0, limit: Int = MAX_MASK_TILES) raises:
        comptime assert TILE_SIDE == 64
        if (not plane.contains(x,y) or not 0 <= tolerance <= 255
                or not 1 <= limit <= MAX_MASK_TILES or plane.pending_count()):
            raise Error("Invalid pixel fill")
        self._seed = plane.sample(x,y,False)
        self._source = source
        self._tolerance = tolerance
        self._limit = limit
        self._stack = List[_Row]()
        self._masks = Dict[Int,List[UInt64]]()
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)
        self._weights = List[UInt8](length=TILE_SIDE,fill=0)
        if source & 255 and (source != self._seed or tolerance or (source & 255) != 255):
            self._request(x-x%TILE_SIDE,y,UInt64(1) << UInt64(x%TILE_SIDE))

    def _request(mut self, x: Int, y: Int, seeds: UInt64) raises:
        var key = (y//TILE_SIDE)*_STRIDE+x//TILE_SIDE
        var row = y%TILE_SIDE
        if key not in self._masks:
            if len(self._masks) == self._limit:
                raise Error("Fill covers too many tiles")
            self._masks[key] = List[UInt64](length=2*TILE_SIDE,fill=0)
        ref masks = self._masks[key]
        var new = seeds & ~masks[row]
        if new:
            if not masks[row+TILE_SIDE]:
                self._stack.append(_Row(x,y))
            masks[row+TILE_SIDE] |= new

    def _step(mut self, mut plane: PixelPlane) raises:
        var item = self._stack.pop()
        var x = item.x
        var y = item.y
        var key = (y//TILE_SIDE)*_STRIDE+x//TILE_SIDE
        var row = y%TILE_SIDE
        var level = plane.selection_row(x,y,self._weights)
        if not level:
            self._masks[key][row+TILE_SIDE] = 0
            self._masks[key][row] = ~UInt64(0)
            return
        var locked = plane.row_before_edit(x,y,self._colors)
        var allowed = UInt64(0)
        for i in range(min(TILE_SIDE,plane.width-x)):
            var color = self._colors[i]
            if ((not locked or color & 255) and (level == 255 or self._weights[i])
                    and _matched(color,self._seed,self._tolerance)):
                allowed |= UInt64(1) << UInt64(i)
        ref masks = self._masks[key]
        var reached = _spread(masks[row+TILE_SIDE],allowed & ~masks[row])
        masks[row+TILE_SIDE] = 0
        masks[row] |= reached | ~allowed
        if not reached:
            return
        plane._paint_row_once(x,y,reached,self._source,self._colors,level,self._weights)
        if x and reached & 1:
            self._request(x-TILE_SIDE,y,UInt64(1) << 63)
        if x+TILE_SIDE < plane.width and reached >> 63:
            self._request(x+TILE_SIDE,y,1)
        if y:
            self._request(x,y-1,reached)
        if y+1 < plane.height:
            self._request(x,y+1,reached)

    def advance(mut self, mut plane: PixelPlane, rows: Int) raises -> Bool:
        """Process up to rows aligned spans, reporting completion. Abort on error."""
        try:
            for _ in range(rows):
                if not len(self._stack):
                    break
                self._step(plane)
        except error:
            plane.cancel()
            raise error^
        return not len(self._stack)
