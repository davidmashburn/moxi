"""Analytic pixel selection. No mask allocation for empty space or interiors."""
from std.collections import List, Optional
from std.memory import ArcPointer
from .pixel_channel import ChannelRef, PixelChannel, MAX_CHANNEL_TILES
from .pixel_channel_extent import ChannelBounds, channel_bounds
from .pixel_lasso import LassoRef, MaskRow, MASK_SPAN, PixelLasso, PixelVertex
from std.math import abs, acos, sqrt


comptime REPLACE = 0
comptime ADD = 1
comptime SUBTRACT = 2
comptime INTERSECT = 3
# Bound retained geometry and outline work across the whole selection.
comptime MAX_OUTLINE_POINTS = 4096
comptime MAX_OUTLINE_PIECES = 8192
comptime MAX_SHAPES = 32


@fieldwise_init
struct _Step(ImplicitlyCopyable, Equatable):
    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64
    var ellipse: Bool
    var mode: Int
    var lasso: LassoRef
    var channel: ChannelRef
    var extent: ChannelBounds
    var invert_before: Bool


def _combine(a: Int, b: Int, mode: Int) -> Int:
    """Combine mask values, preserving unknown edges (-1) in tile queries."""
    if mode == ADD:
        if a == 255 or b == 255:
            return 255
        return -1 if a < 0 or b < 0 else max(a,b)
    if mode == SUBTRACT:
        if a == 0 or b == 255:
            return 0
        return -1 if a < 0 or b < 0 else max(0,a-b)
    if a == 0 or b == 0:
        return 0
    return -1 if a < 0 or b < 0 else min(a,b)


def _flip(value: Int, inverted: Bool) -> Int:
    return 255-value if inverted and value >= 0 else value


def _ellipse_area(x: Float64, y: Float64) -> Float64:
    """Signed unit disk area from the origin to (x,y), clipped at each axis."""
    var u = min(abs(x),1.0)
    var v = min(abs(y),1.0)
    var area = u*v
    if u*u+v*v > 1:
        # Integrate the circular arc between the top and right edges.
        area = (u*sqrt(1-u*u)+v*sqrt(1-v*v)+1.5707963267948966-acos(u)-acos(v))*0.5
    return -area if (x < 0) != (y < 0) else area


struct PixelMarquee(ImplicitlyCopyable, Equatable):
    """Continuous pixel-edge coordinates, normally in page space.

    An inactive marquee passes the entire plane. A positive-area marquee
    restricts brush and bucket coverage even when it misses the layer.
    """
    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64
    var ellipse: Bool
    var inverted: Bool
    var feather: Int
    # Immutable after publication. The scalar fields describe the first
    # shape. A single rectangle or ellipse needs no heap allocation.
    var lasso: LassoRef
    var channel: ChannelRef
    var _extent: ChannelBounds
    var _steps: Optional[ArcPointer[List[_Step]]]

    def __init__(out self, left: Float64, top: Float64, right: Float64, bottom: Float64,
                 ellipse: Bool, inverted: Bool, feather: Int = 0):
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
        self.ellipse = ellipse
        self.inverted = inverted
        self.feather = max(0,feather)
        self.lasso = LassoRef()
        self.channel = ChannelRef()
        self._extent = ChannelBounds(0,0,0,0)
        self._steps = None

    @staticmethod
    def polygon(points: List[PixelVertex], feather: Int = 0, *,
                ends: List[Int] = List[Int](), even_odd: Bool = True) raises -> Self:
        """Close each contour independently. Ends are exclusive, defaulting to one loop."""
        var shape = PixelLasso(points,ends,even_odd)
        var result = Self(shape.left,shape.top,shape.right,shape.bottom,False,False,feather)
        result.lasso = LassoRef(shape^)
        return result

    @staticmethod
    def from_channel(var data: PixelChannel, x: Int, y: Int, feather: Int = 0) -> Self:
        return Self.from_snapshot(ChannelRef(data^),x,y,feather)

    @staticmethod
    def from_snapshot(channel: ChannelRef, x: Int, y: Int, feather: Int = 0) -> Self:
        assert channel.active()
        ref data = channel._data.value()[]
        var result = Self(Float64(x),Float64(y),Float64(x)+Float64(data.width),
                          Float64(y)+Float64(data.height),False,False,feather)
        result.channel = channel
        # Keep the origin and whole channel dimensions for sampling. Only
        # framing needs the tight bounds. Local copies share this measurement.
        result._extent = channel_bounds(channel)
        return result

    def channel_tiles(self) -> Int:
        var n = self.channel.tiles()
        if self._steps:
            for step in self._steps.value()[]:
                n += step.channel.tiles()
        return n

    def channel_units(self) -> Int:
        var n = self.channel.storage_units()
        if self._steps:
            for step in self._steps.value()[]:
                n += step.channel.storage_units()
        return n

    def __eq__(self, other: Self) -> Bool:
        if (self.left != other.left or self.top != other.top or self.right != other.right
                or self.bottom != other.bottom or self.ellipse != other.ellipse
                or self.inverted != other.inverted or self.feather != other.feather
                or self.lasso != other.lasso or self.channel != other.channel
                or Bool(self._steps) != Bool(other._steps)):
            return False
        return not self._steps or self._steps.value()[] == other._steps.value()[]

    def count(self) -> Int:
        return 1+len(self._steps.value()[]) if self._steps else Int(self.active())

    def frame_bounds(self) -> Tuple[Float64,Float64,Float64,Float64]:
        """Outer edges for one selection. Return an empty box if unavailable."""
        if not self.active() or self.inverted or self._steps:
            return 0.0,0.0,0.0,0.0
        var r = Float64(self.feather)
        if self.channel.active():
            if not self._extent.active():
                return 0.0,0.0,0.0,0.0
            return (self.left+Float64(self._extent.left)-r,self.top+Float64(self._extent.top)-r,
                    self.left+Float64(self._extent.right)+r,self.top+Float64(self._extent.bottom)+r)
        return self.left-r,self.top-r,self.right+r,self.bottom+r

    def can_crop(self) -> Bool:
        return self.active() and not self.inverted and not self._steps and not self.channel.active()

    def combined(self, shape: Self, mode: Int) raises -> Self:
        """Append a primitive. Inversion applies to the result so far.
        Feather is shared by all operands and remains editable afterward.
        """
        if (mode < REPLACE or mode > INTERSECT or not shape.active()
                or shape.inverted or shape._steps):
            raise Error("Invalid selection shape or mode")
        if mode == REPLACE or not self.active():
            return shape
        if self.count() >= MAX_SHAPES:
            raise Error("Selection full. Replace or deselect first")
        if shape.channel.storage_units() + self.channel_units() > MAX_CHANNEL_TILES:
            raise Error("Selection full. Replace or deselect first")
        if shape.lasso.count():
            var points = self.lasso.count()+shape.lasso.count()
            var pieces = self.lasso.pieces()+shape.lasso.pieces()
            if self._steps:
                for step in self._steps.value()[]:
                    points += step.lasso.count()
                    pieces += step.lasso.pieces()
            if points > MAX_OUTLINE_POINTS or pieces > MAX_OUTLINE_PIECES:
                raise Error("Selection outline is too complex")
        var steps = self._steps.value()[].copy() if self._steps else List[_Step]()
        steps.append(_Step(shape.left,shape.top,shape.right,shape.bottom,
                           shape.ellipse,mode,shape.lasso,shape.channel,shape._extent,self.inverted))
        var result = self
        result._steps = Optional(ArcPointer(steps^))
        result.inverted = False
        return result

    def part(self, index: Int) -> Self:
        """One primitive for drawing its outline, without the composed inversion."""
        if index == 0:
            var first = Self(self.left,self.top,self.right,self.bottom,self.ellipse,False,self.feather)
            first.lasso = self.lasso
            first.channel = self.channel
            first._extent = self._extent
            return first
        ref step = self._steps.value()[][index-1]
        var result = Self(step.left,step.top,step.right,step.bottom,step.ellipse,False,self.feather)
        result.lasso = step.lasso
        result.channel = step.channel
        result._extent = step.extent
        return result

    def mode(self, index: Int) -> Int:
        return REPLACE if index == 0 else self._steps.value()[][index-1].mode

    @staticmethod
    def all() -> Self:
        return Self(0,0,0,0,False,False)

    def active(self) -> Bool:
        return self.left < self.right and self.top < self.bottom

    def local(self, x: Int, y: Int) -> Self:
        var dx = Float64(x)
        var dy = Float64(y)
        var result = Self(self.left-dx,self.top-dy,self.right-dx,self.bottom-dy,
                          self.ellipse,self.inverted,self.feather)
        result.lasso = self.lasso
        result.channel = self.channel
        result._extent = self._extent
        result.lasso.translate(x,y)
        if self._steps:
            var steps = self._steps.value()[].copy()
            for i in range(len(steps)):
                steps[i].lasso.translate(x,y)
                steps[i].left -= dx
                steps[i].top -= dy
                steps[i].right -= dx
                steps[i].bottom -= dy
            result._steps = Optional(ArcPointer(steps^))
        return result

    def uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        """Classify a nonempty, half-open tile. Return -1 for uncertain edges."""
        if not self.active():
            return 255
        var a = self._single_uniform(left,top,right,bottom)
        if self._steps:
            for i in range(len(self._steps.value()[])):
                ref step = self._steps.value()[][i]
                var b = self.part(i+1)._single_uniform(left,top,right,bottom)
                a = _combine(_flip(a,step.invert_before),b,step.mode)
        return _flip(a,self.inverted)

    def _single_uniform(self, left: Int, top: Int, right: Int, bottom: Int) -> Int:
        var r = Float64(self.feather)
        if (Float64(right)+r <= self.left or Float64(bottom)+r <= self.top
                or Float64(left)-r >= self.right or Float64(top)-r >= self.bottom):
            return 0
        if self.channel.active():
            var x = Int(self.left)
            var y = Int(self.top)
            return self.channel.uniform(left-x-self.feather,top-y-self.feather,
                                        right-x+self.feather,bottom-y+self.feather)
        if self.lasso.count():
            return self.lasso.uniform(Float64(left)-r,Float64(top)-r,
                                      Float64(right)+r,Float64(bottom)+r)
        if self.feather:
            # Accept only if the shape contains every filter window.
            var horizontal = min(Float64(left)-self.left,self.right-Float64(right))-r
            var vertical = min(Float64(top)-self.top,self.bottom-Float64(bottom))-r
            if horizontal < 0 or vertical < 0:
                return -1
            if self.ellipse:
                var dx = 1-2*horizontal/(self.right-self.left)
                var dy = 1-2*vertical/(self.bottom-self.top)
                if dx*dx+dy*dy > 1:
                    return -1
            return 255
        # Both shapes are convex. If all four corner pixels pass in full,
        # every intervening cell also passes, including ellipse subsamples.
        if (self._inside(Float64(left),Float64(top)) == 255
                and self._inside(Float64(right-1),Float64(top)) == 255
                and self._inside(Float64(left),Float64(bottom-1)) == 255
                and self._inside(Float64(right-1),Float64(bottom-1)) == 255):
            return 255
        return -1

    def row(self, x: Int, y: Int, n: Int, mut values: MaskRow) raises -> Int:
        """Return 0 or 255 for uniform spans or fill the first n entries."""
        if not 0 < n <= MASK_SPAN:
            raise Error("Invalid mask span")
        var level = self.uniform(x,y,x+n,y+1)
        if level >= 0:
            return level
        self._single_row(x,y,n,values)
        if self._steps:
            var other = MaskRow(0)
            for i in range(len(self._steps.value()[])):
                ref step = self._steps.value()[][i]
                self.part(i+1)._single_row(x,y,n,other)
                for j in range(n):
                    var a = _flip(Int(values[j]),step.invert_before)
                    values[j] = UInt8(_combine(a,Int(other[j]),step.mode))
        if self.inverted:
            for j in range(n):
                values[j] = 255-values[j]
        return -1

    def _single_row(self, x: Int, y: Int, n: Int, mut values: MaskRow) raises:
        if self.channel.active():
            self.channel._row(x-Int(self.left),y-Int(self.top),self.feather,n,values)
        elif self.lasso.count():
            self.lasso._row(x,y,self.feather,n,values)
        elif not self.ellipse:
            # The vertical overlap is constant across a rectangle row.
            var r = Float64(self.feather)
            var span = 2*r+1
            var h = max(0.0,min(Float64(y)+1+r,self.bottom)-max(Float64(y)-r,self.top))
            for i in range(n):
                var p = Float64(x+i)
                var w = max(0.0,min(p+1+r,self.right)-max(p-r,self.left))
                values[i] = UInt8(Int(w*h*255/(span*span)+0.5))
        else:
            for i in range(n):
                values[i] = self._analytic(Float64(x+i),Float64(y))

    def coverage(self, x: Int, y: Int) -> UInt8:
        if not self.active():
            return 255
        var a = Int(self._inside(Float64(x),Float64(y)))
        if self._steps:
            for i in range(len(self._steps.value()[])):
                ref step = self._steps.value()[][i]
                var b = Int(self.part(i+1)._inside(Float64(x),Float64(y)))
                a = _combine(_flip(a,step.invert_before),b,step.mode)
        return UInt8(_flip(a,self.inverted))

    def _inside(self, x: Float64, y: Float64) -> UInt8:
        if self.channel.active():
            return self.channel.coverage(Int(x-self.left),Int(y-self.top),self.feather)
        if self.lasso.count():
            var radius = Float64(self.feather)
            if (x+1+radius <= self.left or y+1+radius <= self.top
                    or x-radius >= self.right or y-radius >= self.bottom):
                return 0
            return self.lasso.coverage(x-radius,y-radius,2*radius+1)
        return self._analytic(x,y)

    def _analytic(self, x: Float64, y: Float64) -> UInt8:
        if self.feather:
            return self._soft(x,y)
        if x >= self.right or x+1 <= self.left or y >= self.bottom or y+1 <= self.top:
            return 0
        if not self.ellipse:
            var w = min(x+1,self.right)-max(x,self.left)
            var h = min(y+1,self.bottom)-max(y,self.top)
            return UInt8(Int(w*h*255+0.5))
        # Reject exterior and accept interior cells by their nearest and
        # farthest corners. Supersample only the one-pixel boundary band.
        var width = self.right-self.left
        var height = self.bottom-self.top
        var dx = abs((x-self.left)*2+1-width)
        var dy = abs((y-self.top)*2+1-height)
        var far_x = (dx+1)/width
        var far_y = (dy+1)/height
        if far_x*far_x+far_y*far_y <= 1:
            return 255
        var near_x = max(0.0,dx-1)/width
        var near_y = max(0.0,dy-1)/height
        if near_x*near_x+near_y*near_y >= 1:
            return 0
        var hits = 0
        for j in range(8):
            var sy = (dy+(Float64(j)-3.5)*0.25)/height
            for i in range(8):
                var sx = (dx+(Float64(i)-3.5)*0.25)/width
                hits += Int(sx*sx+sy*sy <= 1)
        return UInt8((255*hits+32)//64)

    def _soft(self, x: Float64, y: Float64) -> UInt8:
        # Average continuous coverage in a (2r+1)-pixel square. Cost depends
        # on the shape, never on radius or the area of the selection.
        var r = Float64(self.feather)
        var span = 2*r+1
        var w = min(x+1+r,self.right)-max(x-r,self.left)
        var h = min(y+1+r,self.bottom)-max(y-r,self.top)
        if w <= 0 or h <= 0:
            return 0
        if not self.ellipse:
            return UInt8(Int(w*h*255/(span*span)+0.5))
        var a = (self.right-self.left)*0.5
        var b = (self.bottom-self.top)*0.5
        var dx = abs(x+0.5-self.left-a)
        var dy = abs(y+0.5-self.top-b)
        var x0 = (dx-r-0.5)/a
        var x1 = (dx+r+0.5)/a
        var y0 = (dy-r-0.5)/b
        var y1 = (dy+r+0.5)/b
        if x1*x1+y1*y1 <= 1:
            return 255
        var near_x = max(0.0,x0)
        var near_y = max(0.0,y0)
        if near_x*near_x+near_y*near_y >= 1:
            return 0
        var area = (_ellipse_area(x1,y1)-_ellipse_area(x0,y1)
                    -_ellipse_area(x1,y0)+_ellipse_area(x0,y0))*a*b
        return UInt8(Int(max(0.0,min(255.0,area*255/(span*span)))+0.5))
