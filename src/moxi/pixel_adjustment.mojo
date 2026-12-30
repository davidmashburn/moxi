"""Sparse, resumable edits to visible pixels in an RGBA8 plane."""
from std.collections import List
from .hsl import adjust_rgb
from .pixel_neighborhood import BoxFilter, MAX_RADIUS, MAX_SHARPEN, SHARPEN_RADIUS
from .pixel_tiles import PixelPlane, TILE_SIDE


comptime BRIGHTNESS = 0
comptime CONTRAST = 1
comptime GRAYSCALE = 2
comptime NEGATIVE = 3
comptime CLEAR = 4
comptime HUE = 5
comptime SATURATION = 6
comptime THRESHOLD = 7
comptime BLUR = 8
comptime SHARPEN = 9
comptime COUNT = SHARPEN+1


def minimum(kind: Int) -> Int:
    if kind == HUE:
        return -180
    return -100 if kind == BRIGHTNESS or kind == CONTRAST or kind == SATURATION else 0


def maximum(kind: Int) -> Int:
    if kind == BLUR:
        return MAX_RADIUS
    if kind == SHARPEN:
        return MAX_SHARPEN
    return 180 if kind == HUE else 255 if kind == THRESHOLD else 100


def default_amount(kind: Int) -> Int:
    if kind == HUE:
        return 60
    if kind == THRESHOLD:
        return 128
    if kind == BLUR:
        return 4
    return 20 if minimum(kind) < 0 else 100


def _mix(a: Int, b: Int, weight: Int) -> Int:
    return (a*(255-weight)+b*weight+127)//255


struct PixelAdjustment(Movable):
    """Work against the pre-edit tiles. Publication belongs to the caller.

    Brightness interpolates toward black or white. Contrast scales encoded
    channels about 127.5 by 0..2. Hue and saturation use the same HSL
    adjustments as the vector palette. Threshold includes the cutoff.
    Blur uses a square neighborhood. Sharpen adds the difference from
    a local mean, leaving alpha intact. Both sample across tile edges.
    Selection coverage interpolates the final sample once.
    """
    var kind: Int
    var amount: Int
    var _window: Optional[BoxFilter]
    var _curve: List[Int]
    var _keys: List[Int]
    var _next: Int
    var _row: List[UInt32]

    def __init__(out self, plane: PixelPlane, kind: Int, amount: Int) raises:
        if not (0 <= kind < COUNT and minimum(kind) <= amount <= maximum(kind)):
            raise Error("Invalid pixel adjustment")
        self.kind = kind
        self.amount = amount
        self._keys = plane.stored_keys()
        self._next = 0
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._curve = List[Int](capacity=256)
        self._window = None
        if kind == BLUR or kind == SHARPEN:
            if amount:
                self._window = BoxFilter(amount,0) if kind == BLUR else BoxFilter(SHARPEN_RADIUS,amount)
            else:
                self._next = len(self._keys)
            return
        for v in range(256):
            var result = v
            if kind == BRIGHTNESS:
                result = (v*(100-abs(amount))+255*max(0,amount)+50)//100
            elif kind == CONTRAST:
                result = min(255,max(0,(v*200+(2*v-255)*amount+100)//200))
            elif kind == NEGATIVE:
                result = (v*(100-amount)+(255-v)*amount+50)//100
            elif kind == CLEAR:
                result = (v*(100-amount)+50)//100
            self._curve.append(result)

    def _color(self, old: UInt32, weight: Int) -> UInt32:
        var alpha = Int(old & 255)
        if self.kind == CLEAR:
            return (old & 0xFFFFFF00) | UInt32(_mix(alpha,self._curve[alpha],weight))
        var gray = 0
        var rgb = UInt32(0)
        if self.kind == HUE or self.kind == SATURATION:
            rgb = adjust_rgb(old & 0xFFFFFF00,self.amount if self.kind == HUE else 0,
                             self.amount if self.kind == SATURATION else 0,0)
        elif self.kind == GRAYSCALE or self.kind == THRESHOLD:
            # Rec. 709 luma coefficients on encoded RGB, rounded to nearest.
            gray = (2126*Int(old >> 24)+7152*Int((old >> 16) & 255)
                    +722*Int((old >> 8) & 255)+5000)//10000
        var result = UInt32(alpha)
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var before = Int((old >> shift) & 255)
            var after = self._curve[before]
            if self.kind == GRAYSCALE:
                after = (before*(100-self.amount)+gray*self.amount+50)//100
            elif self.kind == THRESHOLD:
                after = 255 if gray >= self.amount else 0
            elif self.kind == HUE or self.kind == SATURATION:
                after = Int((rgb >> shift) & 255)
            result |= UInt32(_mix(before,after,weight)) << shift
        return result

    def advance(mut self, mut plane: PixelPlane, tiles: Int) raises -> Bool:
        """Skip tiles outside the effect footprint. On error discard the preview."""
        try:
            if self._window:
                return self._window.value().advance(plane,self._keys,tiles)
            for _ in range(tiles):
                if self._next == len(self._keys):
                    break
                var bounds = plane.stored_bounds(self._keys[self._next])
                self._next += 1
                if not plane.may_paint(bounds):
                    continue
                var width = bounds.right-bounds.x
                for y in range(bounds.y,bounds.bottom):
                    var locked = plane.row_before_edit(bounds.x,y,self._row)
                    if locked and self.kind == CLEAR:
                        raise Error("Unlock alpha to clear pixels")
                    var changed = False
                    for i in range(width):
                        var old = self._row[i]
                        if not (old & 255):
                            continue
                        var weight = Int(plane.paint_coverage(bounds.x+i,y))
                        if not weight:
                            continue
                        var color = self._color(old,weight)
                        changed = changed or color != old
                        self._row[i] = color
                    if changed:
                        plane.put_run(bounds.x,y,self._row,width)
        except error:
            plane.cancel()
            raise error^
        return self._next == len(self._keys)
