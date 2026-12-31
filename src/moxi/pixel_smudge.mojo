"""A moving, pressure-sensitive pickup brush for one open pixel edit."""
from std.math import abs, floor, isfinite, sqrt
from .pixel_brush import MAX_DIAMETER
from .pixel_lasso import MaskRow
from .pixel_kernel import ColorSum, weighted
from .pixel_tiles import MAX_SIDE, TILE_SIDE, PixelPlane


comptime _MAX_WORK = 1 << 20
comptime _EMPTY = -1
comptime _UNIT = 256


def _deposit(old: UInt32, pickup: ColorSum, weight: Int, locked: Bool, no_erase: Bool) -> UInt32:
    # The pickup holds premultiplied color and alpha with eight fractional
    # bits. Blend before rounding, so faint trails fade out on empty paper.
    var mix = Int64(weight)
    var alpha = Int64(old & 255)
    var mass = Int64(pickup[3])
    if (locked and not alpha) or ((locked or no_erase) and not mass):
        return old
    var back = alpha*(255-mix)*_UNIT
    var total = back+mass*mix
    var result = UInt32(alpha if locked else (total+255*_UNIT//2)//(255*_UNIT))
    # Preserve the destination coverage as a floor. Unlike locking alpha,
    # this still permits paint to spread into holes and translucent edges.
    if no_erase:
        result = max(result,UInt32(alpha))
    if not result:
        return old & 0xFFFFFF00
    comptime for c in range(3):
        var shift = UInt32(24-8*c)
        var before = Int64((old >> shift) & 255)
        var channel = Int64(pickup[c])
        var value = (before*back+channel*mix+total//2)//total
        if locked:
            value = (before*(255-mix)*mass+channel*mix+255*mass//2)//(255*mass)
        result |= UInt32(min(Int64(255),value)) << shift
    return result


struct PixelSmudge(Movable):
    """One reservoir per tip cell. Dabs are spaced by travelled distance.

    Each cell reads its destination once, including earlier dabs, then
    mixes it into the color it carries. No other cell in that dab writes
    there. At zero flow a tap only picks up color. Positive flow adds
    foreground RGB to each deposit, including a tap, without tinting the
    reservoir. Finish deposits the final short step.
    """
    var _size: Int
    var _rate: Int
    var _no_erase: Bool
    var _flow: Int32
    var _paint: ColorSum
    var _spacing: Float64
    var _until: Float64
    var _x: Float64
    var _y: Float64
    var _pressure: Float64
    var _left: Int
    var _top: Int
    var _started: Bool
    var _mask: List[UInt8]
    var _colors: List[UInt32]
    var _pickup: List[ColorSum]

    def __init__(out self, diameter: Float64, rate: Int, hardness: Int = 100,
                 pencil: Bool = False, no_erase: Bool = False,
                 flow: Int = 0, foreground: UInt32 = 0x000000FF) raises:
        if not (0.0 < diameter <= MAX_DIAMETER and 0 <= rate <= 100
                and 0 <= hardness <= 100 and 0 <= flow <= 100):
            raise Error("Invalid smudge tip")
        self._size = max(1,Int(diameter+0.5))
        self._rate = rate
        self._no_erase = no_erase
        self._flow = Int32(flow)
        # Flow sets the proportion of opaque paint, independent of the
        # ordinary brush opacity. Precompute its share once per stroke.
        self._paint = weighted(foreground | 255)*_UNIT*self._flow
        self._spacing = max(1.0,Float64(self._size)/8)
        self._until = self._spacing
        self._x = 0
        self._y = 0
        self._pressure = 0
        self._left = 0
        self._top = 0
        self._started = False
        var count = self._size*self._size
        self._colors = List[UInt32](length=TILE_SIDE,fill=0)
        self._pickup = List[ColorSum](length=count,fill=ColorSum(_EMPTY))
        self._mask = List[UInt8](length=count,fill=0)
        var r = 0.5*Float64(self._size)
        var fade = 1.0+Float64(self._size-1)*Float64(100-hardness)/200
        for j in range(self._size):
            var dy = Float64(j)+0.5-r
            for i in range(self._size):
                var dx = Float64(i)+0.5-r
                var edge = r-sqrt(dx*dx+dy*dy)
                if pencil:
                    self._mask[j*self._size+i] = 255 if edge >= 0 else 0
                elif edge > -0.5:
                    self._mask[j*self._size+i] = UInt8(min(1.0,(edge+0.5)/fade)*255.0+0.5)

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64, var pressure: Float64 = 1) raises:
        if not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16 and isfinite(pressure)):
            plane.cancel()
            raise Error("Invalid smudge sample")
        pressure = max(0.0,min(1.0,pressure))
        if not self._started:
            self._dab(plane,x,y,pressure)
            self._started = True
        else:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            if length >= self._until+Float64(_MAX_WORK//(self._size*self._size))*self._spacing:
                plane.cancel()
                raise Error("Smudge step too large")
            while self._until <= length:
                var t = self._until/length
                self._dab(plane,self._x+dx*t,self._y+dy*t,
                          self._pressure+(pressure-self._pressure)*t)
                self._until += self._spacing
            self._until -= length
        self._x = x
        self._y = y
        self._pressure = pressure

    def finish(mut self, mut plane: PixelPlane) raises:
        if self._started:
            self._dab(plane,self._x,self._y,self._pressure)

    def _dab(mut self, mut plane: PixelPlane, x: Float64, y: Float64, pressure: Float64) raises:
        var offset = Float64(self._size-1)*0.5
        var left = Int(floor(x-offset))
        var top = Int(floor(y-offset))
        if (not self._rate and not self._flow) or (self._started and left == self._left and top == self._top):
            return
        self._left = left
        self._top = top
        var strength = Int(pressure*255+0.5)
        var first = min(self._size,max(0,-left))
        var last = max(first,min(self._size,plane.width-left))
        for j in range(self._size):
            var py = top+j
            var row = j*self._size
            # A cell must pick up fresh color after leaving the image.
            if py < 0 or py >= plane.height:
                for i in range(self._size):
                    self._pickup[row+i] = ColorSum(_EMPTY)
                continue
            for i in range(first):
                self._pickup[row+i] = ColorSum(_EMPTY)
            for i in range(last,self._size):
                self._pickup[row+i] = ColorSum(_EMPTY)
            var start = first
            while start < last:
                var px = left+start
                var n = min(last-start,TILE_SIDE-px%TILE_SIDE)
                var locked = plane.preview_run(px,py,n,self._colors)
                var selected = MaskRow(0)
                var level = plane.paint_span(px,py,n,selected)
                var changed = False
                for i in range(n):
                    var index = row+start+i
                    if not self._mask[index]:
                        continue
                    ref carry = self._pickup[index]
                    var selection = level if level >= 0 else Int(selected[i])
                    if not selection:
                        carry = ColorSum(_EMPTY)
                        continue
                    var old = self._colors[i]
                    if carry[3] == _EMPTY:
                        carry = weighted(old)*_UNIT
                        if not self._flow:
                            continue
                    elif self._rate < 100:
                        # At most 255*255*256*100 + 50, within signed 32 bits.
                        var rate = Int32(self._rate)
                        var fresh = weighted(old)*_UNIT
                        carry = (carry*rate+fresh*(100-rate)+50)//100
                    var weight = (Int(self._mask[index])*selection*strength+32512)//65025
                    if weight:
                        var pigment = carry
                        if self._flow:
                            pigment = (carry*(100-self._flow)+self._paint+50)//100
                        self._colors[i] = _deposit(old,pigment,weight,locked,self._no_erase)
                        changed |= self._colors[i] != old
                if changed:
                    plane.put_run(px,py,self._colors,n)
                start += n
