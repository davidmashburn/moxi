"""Frozen brush silhouettes filtered in constant time per destination pixel."""
from std.math import isfinite
from std.memory import ArcPointer
from .pixel_nib import PixelNib
from .pixel_pattern import MAX_PATTERN_SIDE, PixelPattern
from .pixel_tone import luma


comptime MAX_STAMP_RADIUS = 128


def sampled_weight(pixel: UInt32, darkness: Bool) -> Int:
    """Alpha carries ink. In darkness mode white also leaves a gap."""
    var a = Int(pixel & 255)
    return (a*(255-luma(pixel))+127)//255 if darkness else a


struct _Coverage(Movable):
    var width: Int
    var height: Int
    var darkness: Bool
    var rgb_stride: Int
    var sums: List[UInt32]

    def __init__(out self, pattern: PixelPattern, darkness: Bool, colored: Bool):
        self.width = pattern.width()
        self.height = pattern.height()
        self.darkness = darkness
        var pitch = self.width+1
        # The optional RGB planes sum channel * alpha without rounding.
        # Even 256² opaque white cells fit in a UInt32 (4,261,478,400).
        comptime assert MAX_PATTERN_SIDE <= 256
        var size = pitch*(self.height+1)
        self.rgb_stride = size if colored else 0
        self.sums = List[UInt32](length=size+3*self.rgb_stride,fill=0)
        for y in range(self.height):
            var row = UInt32(0)
            var rgb = SIMD[DType.uint32,4](0)
            for x in range(self.width):
                var pixel = pattern.sample(x,y)
                var alpha = UInt32(sampled_weight(pixel,darkness))
                row += alpha
                var i = pitch*y+x+1
                self.sums[i+pitch] = self.sums[i]+row
                if colored:
                    comptime for c in range(3):
                        var j = i+(c+1)*size
                        rgb[c] += ((pixel >> UInt32(24-8*c)) & 255)*alpha
                        self.sums[j+pitch] = self.sums[j]+rgb[c]

    def _box(self, left: Float64, top: Float64, right: Float64, bottom: Float64,
             offset: Int = 0) -> Float64:
        """Integral over a clipped box. Resolve each fractional boundary once."""
        var l = max(0.0,left)
        var r = min(Float64(self.width),right)
        var t = max(0.0,top)
        var b = min(Float64(self.height),bottom)
        var x0 = min(Int(l),self.width-1)
        var x1 = min(Int(r),self.width-1)
        var y0 = min(Int(t),self.height-1)
        var y1 = min(Int(b),self.height-1)
        var fx = l-Float64(x0)
        var gx = r-Float64(x1)
        var fy = t-Float64(y0)
        var gy = b-Float64(y1)
        var start = offset+y0*(self.width+1)
        var end = offset+y1*(self.width+1)
        return (self._corner(end+x1,gx,gy)-self._corner(end+x0,fx,gy)
                -self._corner(start+x1,gx,fy)+self._corner(start+x0,fx,fy))

    @always_inline
    def _corner(self, i: Int, fx: Float64, fy: Float64) -> Float64:
        var pitch = self.width+1
        var a = Float64(self.sums[i])
        var b = Float64(self.sums[i+pitch])
        var top = a+(Float64(self.sums[i+1])-a)*fx
        var bottom = b+(Float64(self.sums[i+pitch+1])-b)*fx
        return top+(bottom-top)*fy


struct SampledTip(ImplicitlyCopyable):
    """Mirrored brushes share one immutable coverage table."""
    var _data: Optional[ArcPointer[_Coverage]]

    def __init__(out self):
        self._data = None

    def __init__(out self, pattern: PixelPattern, darkness: Bool, colored: Bool = False):
        self._data = None
        if pattern.active():
            self._data = Optional(ArcPointer(_Coverage(pattern,darkness,colored and not darkness)))

    def active(self) -> Bool:
        return Bool(self._data)

    def darkness(self) -> Bool:
        return self.active() and self._data.value()[].darkness

    def colored(self) -> Bool:
        return self.active() and self._data.value()[].rgb_stride > 0

    def weight(self, left: Float64, top: Float64, right: Float64, bottom: Float64) -> UInt8:
        """Average over the whole box. Everything outside the sample is clear."""
        return UInt8(self._sample[False](left,top,right,bottom))

    def rgba(self, left: Float64, top: Float64, right: Float64, bottom: Float64) -> UInt32:
        """Unpremultiply only after filtering so clear cells cannot tint edges."""
        if not self.colored():
            return 0
        return self._sample[True](left,top,right,bottom)

    def _sample[rgb: Bool](self, left: Float64, top: Float64, right: Float64, bottom: Float64) -> UInt32:
        if not self.active() or not (left < right and top < bottom):
            return 0
        ref data = self._data.value()[]
        if left >= Float64(data.width) or top >= Float64(data.height) or right <= 0 or bottom <= 0:
            return 0
        var area = (right-left)*(bottom-top)
        if not isfinite(area) or area <= 0:
            return 0
        var total = data._box(left,top,right,bottom)
        var alpha = UInt32(Int(min(255.0,max(0.0,total/area+0.50000001))))
        if not rgb or not alpha:
            return alpha
        var result = alpha
        comptime for c in range(3):
            var mass = data._box(left,top,right,bottom,(c+1)*data.rgb_stride)
            var value = Int(min(255.0,max(0.0,mass/total+0.50000001)))
            result |= UInt32(value) << UInt32(24-8*c)
        return result


struct StampFrame(ImplicitlyCopyable):
    """One pressure-sized impression. Reflect its local Y axis for odd mirrors."""
    var tip: SampledTip
    var reach_x: Float64
    var reach_y: Float64
    var _axis: PixelNib
    var _center_x: Float64
    var _center_y: Float64
    var _sx: Float64
    var _sy: Float64
    var _hand: Float64

    def __init__(out self, tip: SampledTip, nib: PixelNib, radius: Float64, flipped: Bool) raises:
        if not tip.active() or not nib.valid() or not 0.5 <= radius <= MAX_STAMP_RADIUS:
            raise Error("Invalid stamp geometry")
        self.tip = tip
        self._axis = nib
        ref data = tip._data.value()[]
        var width = Float64(data.width)
        var height = Float64(data.height)
        var scale = 2*radius/max(width,height)
        var w = max(1.0,width*scale)
        var h = max(1.0,height*scale*nib.aspect)
        self._center_x = width/2
        self._center_y = height/2
        self._sx = width/w
        self._sy = height/h
        self._hand = -1.0 if flipped else 1.0
        # Include the filter footprint even at a rotated corner.
        self.reach_x = (abs(nib.x)*(w+1)+abs(nib.y)*(h+1))/2
        self.reach_y = (abs(nib.y)*(w+1)+abs(nib.x)*(h+1))/2

    def coverage(self, dx: Float64, dy: Float64) -> UInt8:
        """Filter in source axes, approximating a rotated pixel by an equal-area box."""
        var left,top,right,bottom = self._window(dx,dy)
        return self.tip.weight(left,top,right,bottom)

    def rgba(self, dx: Float64, dy: Float64) -> UInt32:
        var left,top,right,bottom = self._window(dx,dy)
        return self.tip.rgba(left,top,right,bottom)

    def _window(self, dx: Float64, dy: Float64) -> Tuple[Float64,Float64,Float64,Float64]:
        var u = dx*self._axis.x+dy*self._axis.y
        var v = (dy*self._axis.x-dx*self._axis.y)*self._hand
        return (self._center_x+(u-0.5)*self._sx,self._center_y+(v-0.5)*self._sy,
                self._center_x+(u+0.5)*self._sx,self._center_y+(v+0.5)*self._sy)

    def _span(self, x: Float64, dy: Float64, left: Int, right: Int) -> Tuple[Int,Int]:
        """Intersect the rotated tip's two source strips with a destination row."""
        var a = self._axis.x
        var b = self._axis.y
        if abs(a) < 1e-6 or abs(b) < 1e-6:
            return left,right
        # u = a*dx+b*dy and v = a*dy-b*dx. Include the half-pixel
        # footprint, and round outwards before taking the integer span.
        var u = x-b*dy/a
        var v = x+a*dy/b
        var rx = (self._center_x/self._sx+0.5)/abs(a)
        var ry = (self._center_y/self._sy+0.5)/abs(b)
        var begin = max(u-rx,v-ry)
        var stop = min(u+rx,v+ry)
        return max(left,Int(begin)-1),min(right,Int(stop)+1)

    def _row(self, x: Float64, dy: Float64, first: Int, end: Int,
             base: Int, strength: UInt8, mut weights: List[UInt8]) -> UInt64:
        """Fill the active weights in one clipped tile row and return their mask."""
        if self._axis.y == 0 and abs(self._axis.x) == 1:
            return self._axis_row[False](x,dy,first,end,base,strength,weights)
        if self._axis.x == 0 and abs(self._axis.y) == 1:
            return self._axis_row[True](x,dy,first,end,base,strength,weights)
        var bits = UInt64(0)
        for col in range(first,end):
            var alpha = self.coverage(Float64(col)+0.5-x,dy)
            var weight = UInt8((Int(alpha)*Int(strength)+127)//255)
            if weight:
                weights[col-base] = weight
                bits |= UInt64(1) << UInt64(col-base)
        return bits

    def _axis_row[vertical: Bool](self, x: Float64, dy: Float64, first: Int, end: Int,
                                  base: Int, strength: UInt8, mut weights: List[UInt8]) -> UInt64:
        """Share the integral at each boundary with the next cell in a tile row."""
        ref data = self.tip._data.value()[]
        # After a quarter turn, screen X traverses source rows instead of columns.
        var stride = data.width+1 if vertical else 1
        var cross = 1 if vertical else data.width+1
        var length = data.height if vertical else data.width
        var height = data.width if vertical else data.height
        var center = self._center_y if vertical else self._center_x
        var step = self._sy if vertical else self._sx
        var sign = -self._axis.y*self._hand if vertical else self._axis.x
        var v = self._axis.y*dy if vertical else self._axis.x*dy*self._hand
        var mid = self._center_x if vertical else self._center_y
        var across = self._sx if vertical else self._sy
        var top = mid+(v-0.5)*across
        var bottom = mid+(v+0.5)*across
        var a = max(0.0,min(top,Float64(height)))
        var b = max(0.0,min(bottom,Float64(height)))
        if b <= a:
            return 0
        var i = min(Int(a),height-1)
        var j = min(Int(b),height-1)
        var fa = a-Float64(i)
        var fb = b-Float64(j)
        var bits = UInt64(0)
        var last_lo = Float64(0)
        var last_hi = Float64(0)
        var previous = Float64(0)
        for col in range(first,end+1):
            var u = center+sign*(Float64(col)-x)*step
            var pos = max(0.0,min(u,Float64(length)))
            var k = min(Int(pos),length-1)
            var frac = pos-Float64(k)
            var start = k*stride+i*cross
            var stop = k*stride+j*cross
            var lo = data._corner(start,fa,frac) if vertical else data._corner(start,frac,fa)
            var hi = data._corner(stop,fb,frac) if vertical else data._corner(stop,frac,fb)
            if col > first:
                # Preserve weight()'s corner order, even for reversed travel.
                var total: Float64
                if vertical:
                    total = hi-lo-last_hi+last_lo if sign > 0 else last_hi-last_lo-hi+lo
                else:
                    total = hi-last_hi-lo+last_lo if sign > 0 else last_hi-hi-last_lo+lo
                var avg = total/(abs(u-previous)*(bottom-top))
                var weight = (Int(min(255.0,max(0.0,avg+0.50000001)))*Int(strength)+127)//255
                if weight:
                    weights[col-1-base] = UInt8(weight)
                    bits |= UInt64(1) << UInt64(col-1-base)
            last_hi = hi
            last_lo = lo
            previous = u
        return bits
