"""Incremental multi-stop gradients on sparse pixel layers."""
from std.math import atan2, floor, log, pi, pow, sin, sqrt
from std.memory import ArcPointer
from .hue import hue_rgb, hue_sector
from .srgb import LinearSRGB
from .pixel_lasso import MaskRow
from .pixel_tiles import PixelPlane, TileBounds, TILE_SIDE


comptime LINEAR = 0
comptime RADIAL = 1
comptime BILINEAR = 2
comptime SQUARE = 3
comptime CONE = 4
comptime SWEEP = 5

# Transition within one copy, independent of its geometry and color space.
comptime STRAIGHT = 0
comptime CURVED = 1
comptime SINE = 2
comptime SPHERE_INCREASING = 3
comptime SPHERE_DECREASING = 4
comptime STEP = 5

comptime ENCODED_RGB = 0
comptime LINEAR_RGB = 1
comptime HSV_CCW = 2
comptime HSV_CW = 3

comptime EXTEND = 0
comptime REPEAT = 1
comptime REFLECT = 2
# Limit total search work even for enormous, entirely unchanged previews.
# A binary tree over 4,096 contiguous tiles needs 8,191 nodes.
comptime MAX_REGIONS = 65536


def _tolerance(scale: Float64) -> Float64:
    comptime epsilon = 2.220446049250313e-16
    return min(1e-7,4*epsilon*max(1.0,abs(scale)))


def _reduce_periods(value: Float64, length: Float64) -> Float64:
    # Keep two periods so reflection keeps its direction. Dividing first
    # can round away the fractional part of a distant sample. Subtract
    # powers of two times the period in the original units instead.
    var rest = abs(value)
    var pair = length*2
    var scale = pair
    while scale <= rest*0.5:
        scale *= 2
    while scale >= pair:
        if rest >= scale:
            rest -= scale
        scale *= 0.5
    return (-rest if value < 0 else rest)/length


def _hsv(rgb: UInt32) -> Tuple[Float64,Float64,Float64]:
    var r = Float64(rgb >> 24)
    var g = Float64((rgb >> 16) & 255)
    var b = Float64((rgb >> 8) & 255)
    var value = max(r,max(g,b))
    var chroma = value-min(r,min(g,b))
    var hue = hue_sector(r,g,b,value,chroma)
    if hue < 0:
        hue += 6
    return (hue,chroma/value if value > 0 else Float64(0),value)


struct _HueRamp(ImplicitlyCopyable):
    """Interpolate saturation, value and an oriented hue arc."""
    var h: Float64
    var s: Float64
    var v: Float64
    var dh: Float64
    var ds: Float64
    var dv: Float64

    def __init__(out self, first: UInt32, last: UInt32, clockwise: Bool):
        var a = _hsv(first)
        var b = _hsv(last)
        self.h = a[0]
        self.s = a[1]
        self.v = a[2]
        self.dh = b[0]-self.h
        # Identical hues deliberately make a full turn in either direction.
        if clockwise and self.dh >= 0:
            self.dh -= 6
        elif not clockwise and self.dh <= 0:
            self.dh += 6
        self.ds = b[1]-self.s
        self.dv = b[2]-self.v

    def rgb(self, t: Float64) -> UInt32:
        var value = self.v+self.dv*t
        var chroma = (self.s+self.ds*t)*value
        return hue_rgb(self.h+self.dh*t,value-chroma,chroma)


comptime MAX_INNER_STOPS = 8


@fieldwise_init
struct GradientStop(ImplicitlyCopyable):
    """An interior stop in whole percent, with straight RGBA8 color."""
    var percent: Int
    var rgba: UInt32


@fieldwise_init
struct _Interval(ImplicitlyCopyable):
    var left: Int
    var right: Int
    var first: UInt32
    var last: UInt32
    var hue: Optional[_HueRamp]


struct GradientRamp(ImplicitlyCopyable):
    """Straight sRGB and alpha, sampled at pixel centers.

    Colors interpolate in encoded sRGB by default. Linear RGB and
    directional HSV use the same opacity curve. In HSV, equal hues
    take a full turn and achromatic stops have hue zero.

    Optional interior stops must be in strictly increasing order.
    Each interval uses the same transition, midpoint and color space.
    Spread folds the entire ramp before interval selection.

    Coordinates are in layer space. For a single-color fade, use RGB
    mixing with equal RGB stops and make one alpha zero. To reverse
    an HSV gradient, swap the stops and the hue direction together.
    """
    var first: UInt32
    var last: UInt32
    # Preserve the radial switch for two-shape callers.
    var radial: Bool
    var _shape: Int
    var spread: Int
    var _light: Optional[ArcPointer[LinearSRGB]]
    var _hue: Optional[_HueRamp]
    var _intervals: Optional[ArcPointer[List[_Interval]]]
    var _inner_alpha: UInt32
    var _midpoint: Float64
    var _transition: Int
    var _exponent: Float64
    var _x: Float64
    var _y: Float64
    var _dx: Float64
    var _dy: Float64
    var _length2: Float64

    def __init__(out self, x: Float64, y: Float64, u: Float64, v: Float64,
                 first: UInt32, last: UInt32, radial: Bool = False, spread: Int = EXTEND) raises:
        self = Self(x,y,u,v,first,last,shape=RADIAL if radial else LINEAR,spread=spread)

    def __init__(out self, x: Float64, y: Float64, u: Float64, v: Float64,
                 first: UInt32, last: UInt32, *, shape: Int, spread: Int = EXTEND,
                 midpoint: Int = 50, linear_light: Bool = False,
                 transition: Int = STRAIGHT, mix: Int = ENCODED_RGB,
                 stops: List[GradientStop] = List[GradientStop]()) raises:
        if not 1 <= midpoint <= 99:
            raise Error("Gradient midpoint must be from 1 to 99 percent")
        self._midpoint = Float64(midpoint)/100
        if not STRAIGHT <= transition <= STEP:
            raise Error("Unknown gradient transition")
        self._transition = transition
        # Solve midpoint ** exponent = 1/2 once for the entire gesture.
        self._exponent = log(Float64(0.5))/log(self._midpoint) if transition == CURVED else Float64(1)
        if not LINEAR <= shape <= SWEEP:
            raise Error("Unknown gradient shape")
        var dx = u-x
        var dy = v-y
        var length2 = dx*dx+dy*dy
        if not (abs(x) <= 1e12 and abs(y) <= 1e12 and abs(u) <= 1e12 and abs(v) <= 1e12
                and length2 >= 1e-12 and EXTEND <= spread <= REFLECT):
            raise Error("Choose two distinct gradient points and a valid repeat mode")
        self._x = x
        self._y = y
        self._dx = dx
        self._dy = dy
        self._length2 = length2
        self.first = first
        self.last = last
        self.radial = shape == RADIAL
        self._shape = LINEAR if self.radial else shape
        self.spread = spread
        if not ENCODED_RGB <= mix <= HSV_CW or (linear_light and mix >= HSV_CCW):
            raise Error("Choose one gradient color space")
        self._hue = None
        self._light = None
        self._intervals = None
        self._inner_alpha = 0
        var hue = mix == HSV_CCW or mix == HSV_CW
        var varied = (first >> 8) != (last >> 8)
        if len(stops):
            if len(stops) > MAX_INNER_STOPS:
                raise Error("Too many interior gradient stops")
            var parts = List[_Interval](capacity=len(stops)+1)
            var previous = GradientStop(0,first)
            for i in range(len(stops)+1):
                var stop = GradientStop(100,last)
                if i < len(stops):
                    stop = stops[i]
                    if not previous.percent < stop.percent < 100:
                        raise Error("Gradient stops must increase between 0 and 100 percent")
                    self._inner_alpha |= stop.rgba & 255
                    varied = varied or (first >> 8) != (stop.rgba >> 8)
                var arc = Optional[_HueRamp]()
                if hue:
                    arc = _HueRamp(previous.rgba,stop.rgba,mix == HSV_CW)
                parts.append(_Interval(previous.percent,stop.percent,previous.rgba,stop.rgba,arc))
                previous = stop
            self._intervals = Optional(ArcPointer(parts^))
        elif hue:
            self._hue = _HueRamp(first,last,mix == HSV_CW)
        if (linear_light or mix == LINEAR_RGB) and varied:
            # One table shared by ramp copies and all intervals.
            self._light = Optional(ArcPointer(LinearSRGB()))

    def sample(self, x: Int, y: Int) -> UInt32:
        var dx = Float64(x)+0.5-self._x
        var dy = Float64(y)+0.5-self._y
        var t: Float64
        if self.radial:
            t = sqrt((dx*dx+dy*dy)/self._length2)
        elif self._shape == SQUARE:
            t = max(abs(dx),abs(dy))/max(abs(self._dx),abs(self._dy))
        elif self._shape == CONE or self._shape == SWEEP:
            # In downward-positive layer coordinates the cross product
            # below measures counterclockwise turns from the handle.
            if dx == 0 and dy == 0:
                t = 0.5
            else:
                var angle = atan2(dx*self._dy-dy*self._dx,dx*self._dx+dy*self._dy)/pi
                if self._shape == CONE:
                    t = abs(angle)
                else:
                    t = angle*0.5
                    if t < 0:
                        t += 1
        else:
            t = (dx*self._dx+dy*self._dy)/self._length2
            if self._shape == BILINEAR:
                t = abs(t)
        # Switch before four Float64 epsilons per period exceed the
        # 1e-7 midpoint correction. Use unscaled lengths on the axes.
        comptime distant = Float64(1 << 26)
        if self.spread != EXTEND and abs(t) >= distant:
            if self.radial:
                # Preserve the ratio of squares for diagonal distances.
                # Rounding two roots separately can move a repeat seam.
                if (dx == 0 or dy == 0) and (self._dx == 0 or self._dy == 0):
                    t = _reduce_periods(max(abs(dx),abs(dy)),max(abs(self._dx),abs(self._dy)))
            elif self._shape == SQUARE:
                t = _reduce_periods(max(abs(dx),abs(dy)),max(abs(self._dx),abs(self._dy)))
            else:
                if self._dy == 0:
                    t = _reduce_periods(dx if self._dx > 0 else -dx,abs(self._dx))
                elif self._dx == 0:
                    t = _reduce_periods(dy if self._dy > 0 else -dy,abs(self._dy))
                # A rounded dot product can move a repeat seam. Only
                # reduce integral projections whose terms and sum fit
                # exactly in the Float64 significand.
                elif (floor(dx) == dx and floor(dy) == dy
                      and floor(self._dx) == self._dx and floor(self._dy) == self._dy
                      and abs(dx*self._dx)+abs(dy*self._dy) < Float64(1 << 53)
                      and self._length2 < Float64(1 << 53)):
                    t = _reduce_periods(dx*self._dx+dy*self._dy,self._length2)
                if self._shape == BILINEAR:
                    t = abs(t)
        var unfolded = t
        if self.spread == REPEAT:
            t -= floor(t)
        elif self.spread == REFLECT:
            t = 1-abs(t-2*floor(t*0.5)-1)
        elif t <= 0:
            return self.first
        elif t >= 1:
            return self.last
        if not self._intervals:
            return self._mix(t,unfolded,self.first,self.last,self._hue)
        ref parts = self._intervals.value()[]
        var percent = t*100
        var index = 0
        while index+1 < len(parts) and percent > Float64(parts[index].right):
            index += 1
        ref part = parts[index]
        # Snap nominal stop coordinates before applying a steep curve.
        # A small projection error can otherwise visibly change a stop.
        var width = Float64(part.right-part.left)
        var local = (percent-Float64(part.left))/width
        var scale = max(1.0,abs(unfolded))*100/width
        var tolerance = _tolerance(scale)
        if local <= tolerance:
            return part.first
        if local >= 1-tolerance:
            return part.last
        return self._mix(local,scale,part.first,part.last,part.hue)

    def _mix(self, var t: Float64, unfolded: Float64, first: UInt32, last: UInt32,
             hue: Optional[_HueRamp]) -> UInt32:
        # Shape both opacity and color after folding the repeat. A step
        # picks an exact endpoint, even when mixing in linear light.
        # Rounding error depends on the coordinate before folding (e.g.
        # 300.09). Limit the correction for subpixel periods far away.
        if self._transition != STRAIGHT or self._intervals:
            if abs(t-self._midpoint) <= _tolerance(unfolded):
                t = self._midpoint
        if self._transition == STEP:
            return first if t < self._midpoint else last
        if self._transition == CURVED:
            t = 0.5 if t == self._midpoint else pow(t,self._exponent)
        else:
            if self._midpoint != 0.5:
                if t < self._midpoint:
                    t = 0.5*t/self._midpoint
                else:
                    t = 0.5+0.5*(t-self._midpoint)/(1-self._midpoint)
            if self._transition == SINE:
                t = 0.5+0.5*sin(pi*(t-0.5))
            elif self._transition == SPHERE_INCREASING:
                t = sqrt(t*(2-t))
            elif self._transition == SPHERE_DECREASING:
                t = 1-sqrt((1-t)*(1+t))
        var color = UInt32(0)
        if self._light or hue:
            var alpha = Float64(first & 255)
            color = UInt32(alpha+(Float64(last & 255)-alpha)*t+0.5)
            if hue:
                return color | hue.value().rgb(t)
            ref table = self._light.value()[]
            comptime for channel in range(1,4):
                var shift = UInt32(channel*8)
                var a = table.decode(Int((first >> shift) & 255))
                var b = table.decode(Int((last >> shift) & 255))
                color |= UInt32(table.encode(a+(b-a)*t)) << shift
            return color
        comptime for channel in range(4):
            var shift = UInt32(channel*8)
            var a = Float64((first >> shift) & 255)
            var b = Float64((last >> shift) & 255)
            color |= UInt32(a+(b-a)*t+0.5) << shift
        return color

    def _axial(self) -> Bool:
        return not self.radial and (self._shape == LINEAR or self._shape == BILINEAR)

    def _empty(self, box: TileBounds) -> Bool:
        """Cull clamped transparent tails before subdividing a sparse sheet."""
        if self.spread != EXTEND or ((self.first & 255) and (self.last & 255)):
            return False
        # Angular ramps have no clamped tail beyond the handle.
        if self._shape == CONE or self._shape == SWEEP:
            return False
        var x0 = Float64(box.x)+0.5-self._x
        var x1 = Float64(box.right)-0.5-self._x
        var y0 = Float64(box.y)+0.5-self._y
        var y1 = Float64(box.bottom)-0.5-self._y
        if self.radial or self._shape == SQUARE:
            var a = max(0.0,max(x0,-x1))
            var b = max(0.0,max(y0,-y1))
            if self.radial:
                return not (self.last & 255) and a*a+b*b >= self._length2
            return not (self.last & 255) and max(a,b) >= max(abs(self._dx),abs(self._dy))
        var high = max(x0*self._dx,x1*self._dx)+max(y0*self._dy,y1*self._dy)
        var low = min(x0*self._dx,x1*self._dx)+min(y0*self._dy,y1*self._dy)
        if self._shape == BILINEAR:
            # A box straddling the axis can be opaque even if every corner is clear.
            return not (self.last & 255) and (low >= self._length2 or high <= -self._length2)
        return ((not (self.first & 255) and high <= 0)
                or (not (self.last & 255) and low >= self._length2))


struct PixelGradient(Movable):
    """Use in a fresh plane transaction. Cancel or commit after preview.

    Locked alpha needs only stored tiles. Otherwise split along the longer
    axis at tile boundaries. Depth-first traversal skips excluded subtrees
    and retains at most 29 boxes even at the maximum layer dimensions.
    """
    var _ramp: GradientRamp
    var _keys: List[Int]
    var _stack: List[TileBounds]
    var _row: List[UInt32]
    var _columns: List[UInt32]
    var _visited: Int

    def __init__(out self, plane: PixelPlane, ramp: GradientRamp) raises:
        if not plane._editing or plane.pending_count():
            raise Error("Start a fresh gradient preview")
        self._ramp = ramp
        self._keys = List[Int]()
        self._stack = List[TileBounds]()
        self._row = List[UInt32](length=TILE_SIDE,fill=0)
        self._columns = List[UInt32]()
        if ramp._axial() and ramp._dy == 0:
            self._columns = List[UInt32](length=TILE_SIDE,fill=0)
        self._visited = 0
        if (ramp.first | ramp.last | ramp._inner_alpha) & 255:
            if plane._alpha_locked:
                self._keys = plane.stored_keys()
            else:
                self._stack.append(TileBounds(0,0,plane.width,plane.height))

    def _split(mut self, box: TileBounds) -> Bool:
        var cols = (box.right-box.x+TILE_SIDE-1)//TILE_SIDE
        var rows = (box.bottom-box.y+TILE_SIDE-1)//TILE_SIDE
        if cols <= 1 and rows <= 1:
            return False
        var a = box
        var b = box
        if cols >= rows:
            a.right = box.x+cols//2*TILE_SIDE
            b.x = a.right
        else:
            a.bottom = box.y+rows//2*TILE_SIDE
            b.y = a.bottom
        self._stack.append(b)
        self._stack.append(a)
        return True

    def _paint(mut self, mut plane: PixelPlane, box: TileBounds) raises:
        if len(self._columns):
            self._paint_rows[True,False](plane,box)
        elif self._ramp._axial() and self._ramp._dx == 0:
            self._paint_rows[False,True](plane,box)
        else:
            self._paint_rows[False,False](plane,box)

    def _paint_rows[horizontal: Bool, vertical: Bool](
        mut self, mut plane: PixelPlane, box: TileBounds,
    ) raises:
        # Reuse only source colors. Selection, alpha lock and the existing
        # layer can differ for every pixel. Sample on demand for thin masks.
        comptime assert TILE_SIDE <= 64
        var ready = UInt64(0)
        var width = box.right-box.x
        var weights = MaskRow(0)
        for y in range(box.y,box.bottom):
            var level = plane.paint_span(box.x,y,width,weights)
            if not level:
                continue
            var locked = plane.row_before_edit(box.x,y,self._row)
            var changed = False
            var sampled = False
            var source = UInt32(0)
            for i in range(width):
                var old = self._row[i]
                var weight = UInt32(level) if level >= 0 else UInt32(weights[i])
                if not weight or (locked and not (old & 255)):
                    continue
                comptime if horizontal:
                    var bit = UInt64(1) << UInt64(i)
                    if not (ready & bit):
                        self._columns[i] = self._ramp.sample(box.x+i,y)
                        ready |= bit
                    source = self._columns[i]
                elif vertical:
                    if not sampled:
                        source = self._ramp.sample(box.x+i,y)
                        sampled = True
                else:
                    source = self._ramp.sample(box.x+i,y)
                var alpha = ((source & 255)*weight+127)//255
                if alpha:
                    var result: UInt32
                    if not locked and (alpha == 255 or not (old & 255)):
                        result = (source & 0xFFFFFF00) | alpha
                    else:
                        result = plane._over(old,source,alpha)
                    changed = changed or result != old
                    self._row[i] = result
            if changed:
                plane.put_run(box.x,y,self._row,width)

    def advance(mut self, mut plane: PixelPlane, regions: Int) raises -> Bool:
        """Bound traversal as well as painting. A failed preview rolls back."""
        try:
            for _ in range(regions):
                if not len(self._stack) and not len(self._keys):
                    return True
                self._visited += 1
                if self._visited > MAX_REGIONS:
                    raise Error("Select a smaller area for the gradient")
                var box = (self._stack.pop() if len(self._stack) else
                           plane.stored_bounds(self._keys.pop()))
                if self._ramp._empty(box) or not plane.may_paint(box) or self._split(box):
                    continue
                self._paint(plane,box)
        except error:
            plane.cancel()
            raise error^
        return not len(self._stack) and not len(self._keys)
