"""Frozen brush silhouettes filtered in constant time per destination pixel."""
from std.math import isfinite
from std.memory import ArcPointer
from .pixel_nib import PixelNib
from .pixel_pattern import PixelPattern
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
    var sums: List[UInt32]

    def __init__(out self, pattern: PixelPattern, darkness: Bool):
        self.width = pattern.width()
        self.height = pattern.height()
        self.darkness = darkness
        var pitch = self.width+1
        # A zero border and a single channel, at most 257² entries.
        # The largest possible integral is 256² * 255.
        self.sums = List[UInt32](length=pitch*(self.height+1),fill=0)
        for y in range(self.height):
            var row = UInt32(0)
            for x in range(self.width):
                row += UInt32(sampled_weight(pattern.sample(x,y),darkness))
                var i = pitch*y+x+1
                self.sums[i+pitch] = self.sums[i]+row

    def prefix(self, x: Float64, y: Float64) -> Float64:
        """Integral from the origin through any fractional source cell."""
        var u = max(0.0,min(x,Float64(self.width)))
        var v = max(0.0,min(y,Float64(self.height)))
        var col = min(Int(u),self.width-1)
        var row = min(Int(v),self.height-1)
        var fx = u-Float64(col)
        var fy = v-Float64(row)
        var pitch = self.width+1
        var i = row*pitch+col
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

    def __init__(out self, pattern: PixelPattern, darkness: Bool):
        self._data = None
        if pattern.active():
            self._data = Optional(ArcPointer(_Coverage(pattern,darkness)))

    def active(self) -> Bool:
        return Bool(self._data)

    def darkness(self) -> Bool:
        return self.active() and self._data.value()[].darkness

    def weight(self, left: Float64, top: Float64, right: Float64, bottom: Float64) -> UInt8:
        """Average over the whole box. Everything outside the sample is clear."""
        if not self.active() or not (left < right and top < bottom):
            return 0
        ref data = self._data.value()[]
        if left >= Float64(data.width) or top >= Float64(data.height) or right <= 0 or bottom <= 0:
            return 0
        var area = (right-left)*(bottom-top)
        if not isfinite(area) or area <= 0:
            return 0
        var total = (data.prefix(right,bottom)-data.prefix(left,bottom)
                     -data.prefix(right,top)+data.prefix(left,top))
        return UInt8(Int(min(255.0,max(0.0,total/area+0.50000001))))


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
        var u = dx*self._axis.x+dy*self._axis.y
        var v = (dy*self._axis.x-dx*self._axis.y)*self._hand
        return self.tip.weight(self._center_x+(u-0.5)*self._sx,self._center_y+(v-0.5)*self._sy,
                               self._center_x+(u+0.5)*self._sx,self._center_y+(v+0.5)*self._sy)
