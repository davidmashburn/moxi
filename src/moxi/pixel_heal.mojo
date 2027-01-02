"""Transfer texture while matching the light around the brush boundary."""
from std.math import abs, ceil, cos, floor, isfinite, sin, sqrt
from .pixel_brush import MAX_DIAMETER, draw_from_layer
from .pixel_lasso import MaskRow
from .pixel_tiles import MAX_SIDE, TILE_SIDE, PixelPlane, _address


comptime _Channels = SIMD[DType.float64,4]
comptime _MAX_WORK = 1 << 20


def _rgb(pixel: UInt32) -> _Channels:
    return _Channels(Float64(pixel >> 24),Float64((pixel >> 16) & 255),
                     Float64((pixel >> 8) & 255),0.0)


struct _Correction(ImplicitlyCopyable):
    """Fit destination minus source as a plane in each encoded RGB channel.

    Sample just outside the tip so a central blemish cannot bias its own
    repair. This first-order approximation reproduces uniform shifts and
    linear gradients without an iterative solve or a patch-sized buffer.
    """
    var supported: Bool
    var center: _Channels
    var horizontal: _Channels
    var vertical: _Channels

    def __init__(out self, plane: PixelPlane, source: PixelPlane, x: Float64, y: Float64,
                 radius: Float64, dx: Int, dy: Int) raises:
        self.supported = False
        self.center = _Channels(0)
        self.horizontal = _Channels(0)
        self.vertical = _Channels(0)
        var r = radius+1.25
        var count = Int(ceil(6.283185307179586*r))
        var mass: Float64 = 0
        var sx: Float64 = 0
        var sy: Float64 = 0
        var xx: Float64 = 0
        var xy: Float64 = 0
        var yy: Float64 = 0
        for i in range(count):
            var angle = 6.283185307179586*Float64(i)/Float64(count)
            var col = Int(floor(x+r*cos(angle)))
            var row = Int(floor(y+r*sin(angle)))
            if not (plane.contains(col,row) and source.contains(col+dx,row+dy)):
                continue
            var dest = plane.sample(col,row,False)
            var src = source.sample(col+dx,row+dy,False)
            var w = Float64(min(dest & 255,src & 255))
            if not w:
                continue
            var u = Float64(col)+0.5-x
            var v = Float64(row)+0.5-y
            mass += w
            sx += u*w
            sy += v*w
            xx += u*u*w
            xy += u*v*w
            yy += v*v*w
            var diff = (_rgb(dest)-_rgb(src))*_Channels(w)
            self.center += diff
            self.horizontal += diff*_Channels(u)
            self.vertical += diff*_Channels(v)
        if not mass:
            return
        self.supported = True
        self.center /= _Channels(mass)
        xx -= sx*sx/mass
        xy -= sx*sy/mass
        yy -= sy*sy/mass
        var det = xx*yy-xy*xy
        # A sliver near the edge cannot constrain extrapolated slopes.
        if det < 0.01*mass*mass*r*r*r*r:
            self.horizontal = _Channels(0)
            self.vertical = _Channels(0)
            return
        var a = self.horizontal-self.center*_Channels(sx)
        var b = self.vertical-self.center*_Channels(sy)
        self.horizontal = (a*_Channels(yy)-b*_Channels(xy))/_Channels(det)
        self.vertical = (b*_Channels(xx)-a*_Channels(xy))/_Channels(det)
        self.center -= self.horizontal*_Channels(sx/mass)+self.vertical*_Channels(sy/mass)

    def apply(self, dest: UInt32, src: UInt32, u: Float64, v: Float64, weight: Int) -> UInt32:
        var shift = self.center+self.horizontal*_Channels(u)+self.vertical*_Channels(v)
        var result = dest & 255
        comptime for c in range(3):
            var bits = UInt32(24-8*c)
            var before = Int((dest >> bits) & 255)
            var value = Float64((src >> bits) & 255)+shift[c]
            var target = Int(min(255.0,max(0.0,value))+0.5)
            result |= UInt32((before*(255-weight)+target*weight+127)//255) << bits
        return result


struct PixelHeal(Movable):
    """A pressure-sensitive heal stroke in a single open plane transaction.

    Sample both patches before the stroke. Preserve the destination alpha
    even when unlocked. No paired visible boundary means no repair.
    """
    var _diameter: Float64
    var _fade: Float64
    var _opacity: Int
    var _dx: Int
    var _dy: Int
    var _until: Float64
    var _x: Float64
    var _y: Float64
    var _radius: Float64
    var _pending: Bool
    var _before: List[UInt32]
    var _source: List[UInt32]
    var _weights: List[UInt8]

    def __init__(out self, diameter: Float64, opacity: UInt8, dx: Int, dy: Int,
                 hardness: Int = 100) raises:
        if not (0.0 < diameter <= MAX_DIAMETER and 0 <= hardness <= 100
                and -MAX_SIDE*32 <= dx <= MAX_SIDE*32 and -MAX_SIDE*32 <= dy <= MAX_SIDE*32):
            raise Error("Invalid healing brush")
        self._diameter = diameter
        self._opacity = Int(opacity)
        self._dx = dx
        self._dy = dy
        self._fade = 1.0+max(0.0,diameter-1)*Float64(100-hardness)/200
        self._until = 0
        self._x = 0
        self._y = 0
        self._radius = -1
        self._pending = False
        self._before = List[UInt32](length=TILE_SIDE,fill=0)
        self._source = List[UInt32](length=TILE_SIDE,fill=0)
        self._weights = List[UInt8](length=TILE_SIDE,fill=0)

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
             pressure: Float64 = 1) raises:
        self._draw(plane,None,x,y,pressure)

    def draw_from(mut self, mut planes: List[PixelPlane], target: Int, source: Int,
                  x: Float64, y: Float64, pressure: Float64 = 1) raises:
        """Use the same pair of planes through finish_from. Offsets map local cells."""
        draw_from_layer[Self,Self._draw](self,planes,target,source,x,y,pressure)

    def _draw(mut self, mut plane: PixelPlane, source: Optional[PixelPlane],
              x: Float64, y: Float64, pressure: Float64) raises:
        if not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16 and isfinite(pressure)):
            plane.cancel()
            raise Error("Invalid heal sample")
        # Interpolate raw radii. Clamping input samples bends a straight
        # pressure ramp when another event arrives near the half-pixel floor.
        var r = self._diameter*0.5*min(1.0,max(0.0,pressure))
        if self._radius < 0:
            self._dab(plane,source,x,y,r)
            self._until = max(0.5,r/4)
        else:
            var dx = x-self._x
            var dy = y-self._y
            # Travel in position and radius so stationary pressure changes
            # also produce dabs. Narrow tips must never inherit wide spacing.
            var dr = r-self._radius
            var length = sqrt(dx*dx+dy*dy+dr*dr)
            if length > 0:
                self._pending = True
            var budget = _MAX_WORK
            while self._until <= length:
                var t = self._until/length
                var radius = self._radius+dr*t
                var side = max(1,Int(ceil(2*radius)))+3
                budget -= side*side+4*side+12
                if budget < 0:
                    plane.cancel()
                    raise Error("Heal step too large")
                self._dab(plane,source,self._x+dx*t,self._y+dy*t,radius)
                self._pending = self._until < length
                self._until += max(0.5,radius/4)
            self._until -= length
        self._x = x
        self._y = y
        self._radius = r

    def finish(mut self, mut plane: PixelPlane) raises:
        if self._pending:
            self._dab(plane,None,self._x,self._y,self._radius)
            self._pending = False

    def finish_from(mut self, mut planes: List[PixelPlane], target: Int, source: Int) raises:
        if self._pending:
            var x = self._x
            var y = self._y
            var r = self._radius
            draw_from_layer[Self,Self._dab](self,planes,target,source,x,y,r)
            self._pending = False

    def _dab(mut self, mut plane: PixelPlane, source: Optional[PixelPlane],
             x: Float64, y: Float64, raw: Float64) raises:
        if not self._opacity or (not source and not self._dx and not self._dy):
            return
        var radius = max(0.5,raw)
        var reach = radius+0.5
        var width = source.value().width if source else plane.width
        var height = source.value().height if source else plane.height
        var left = max(max(0,-self._dx),Int(floor(x-reach)))
        var right = min(min(plane.width,width-self._dx),Int(ceil(x+reach)))
        var top = max(max(0,-self._dy),Int(floor(y-reach)))
        var bottom = min(min(plane.height,height-self._dy),Int(ceil(y+reach)))
        if left >= right or top >= bottom:
            return
        var model = (_Correction(plane,source.value(),x,y,radius,self._dx,self._dy) if source
                     else _Correction(plane,plane,x,y,radius,self._dx,self._dy))
        if not model.supported:
            return
        for row in range(top,bottom):
            var v = Float64(row)+0.5-y
            for base in range(left//TILE_SIDE*TILE_SIDE,right,TILE_SIDE):
                var first = max(left,base)
                var count = min(right,base+TILE_SIDE)-first
                var selection = MaskRow(0)
                var level = plane.paint_span(first,row,count,selection)
                if not level:
                    continue
                _ = plane.row_before_edit(base,row,self._before)
                if source:
                    source.value().committed_span(first+self._dx,row+self._dy,count,self._source)
                else:
                    plane.committed_span(first+self._dx,row+self._dy,count,self._source)
                var bits = UInt64(0)
                for j in range(count):
                    var i = first-base+j
                    var dest = self._before[i]
                    var src = self._source[j]
                    if not (dest & 255) or not (src & 255):
                        continue
                    var u = Float64(first+j)+0.5-x
                    var edge = reach-sqrt(u*u+v*v)
                    if edge <= 0:
                        continue
                    var coverage = Int(min(1.0,edge/self._fade)*255+0.5)
                    if level < 0:
                        coverage = (coverage*Int(selection[j])+127)//255
                    var weight = (coverage*Int(src & 255)*self._opacity+32512)//65025
                    if not weight:
                        continue
                    var value = model.apply(dest,src,u,v,weight)
                    if value == dest:
                        continue
                    self._weights[i] = UInt8(weight)
                    self._before[i] = value
                    bits |= UInt64(1) << UInt64(i)
                if bits:
                    var key, offset = _address(base,row)
                    bits = plane._strongest(key,offset,bits,self._weights)
                    if bits:
                        plane._write_row(key,offset,row,bits,self._before)
