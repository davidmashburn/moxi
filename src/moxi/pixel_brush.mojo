"""Round pressure brush for sparse RGBA8 planes."""
from std.math import abs, ceil, floor, isfinite, sqrt
from .pixel_perspective import CloneShift, clone_sample
from .pixel_kernel import ColorSum, FOCUS_RADIUS
from .pixel_stamp import StampFrame, MAX_STAMP_RADIUS
from .pixel_texture import PixelTexture
from .pixel_tone import OFF, PixelTone
from .pixel_nib import PixelNib
from .pixel_flow import NO_BUILDUP, MAX_FLOW
from .pixel_tiles import PixelPlane, MAX_SIDE, TILE_SIDE


comptime MAX_DIAMETER = 2*MAX_STAMP_RADIUS
# Keep scalar paint for small tips where row setup costs more than it saves.
comptime _ROW_RADIUS = 6.0
comptime _MAX_WORK = 1 << 20


def draw_from_layer[
    Brush: Movable,
    draw: def(mut Brush, mut PixelPlane, Optional[PixelPlane], Float64, Float64, Float64) raises thin -> None,
](mut brush: Brush, mut planes: List[PixelPlane], target: Int, source: Int,
  x: Float64, y: Float64, pressure: Float64) raises:
    """Give a stroke exclusive destination access and a read-only source for one sample."""
    if not 0 <= target < len(planes):
        raise Error("Invalid clone destination")
    if not 0 <= source < len(planes) or source == target:
        planes[target].cancel()
        raise Error("Choose another layer for Clone")
    # Separate the borrows in constant time. Move only plane headers,
    # keeping the list capacity and every sparse tile allocation intact.
    var last = planes.pop()
    if source < len(planes):
        swap(last,planes[source])
    var input = Optional(last^)
    var dest = source if target == len(planes) else target
    try:
        draw(brush,planes[dest],input,x,y,pressure)
    finally:
        var back = input.take()
        if source < len(planes):
            swap(back,planes[source])
        planes.append(back^)


@fieldwise_init
struct PixelBrush(ImplicitlyCopyable):
    """Round paint, pencil, eraser, clone or retouch stroke within one plane transaction."""
    var diameter: Float64
    var color: UInt32
    var erase: Bool
    var cloning: Bool
    var offset_x: Int
    var offset_y: Int
    var pencil: Bool
    var hardness: Int
    var tone: PixelTone
    var texture: PixelTexture
    var projection: Optional[CloneShift]
    var _anchor: Optional[Tuple[Int,Int]]
    var _x: Float64
    var _y: Float64
    var _radius: Float64

    @staticmethod
    def start(diameter: Float64, color: UInt32, erase: Bool = False,
              pencil: Bool = False, hardness: Int = 100, texture: PixelTexture = PixelTexture()) -> Self:
        return Self(diameter,color,erase,False,0,0,pencil,hardness,PixelTone(),texture,None,None,0,0,-1)

    @staticmethod
    def clone(diameter: Float64, opacity: UInt8, dx: Int, dy: Int, hardness: Int = 100) -> Self:
        """Sample the original pixel at destination + offset for this stroke."""
        return Self(diameter,UInt32(opacity),False,True,dx,dy,False,hardness,PixelTone(),PixelTexture(),None,None,0,0,-1)

    @staticmethod
    def fixed_clone(diameter: Float64, opacity: UInt8, x: Int, y: Int, hardness: Int = 100) raises -> Self:
        """Repeat a patch centered on a layer pixel. Each draw places one dab."""
        if not (-MAX_SIDE <= x <= MAX_SIDE and -MAX_SIDE <= y <= MAX_SIDE):
            raise Error("Invalid clone anchor")
        var brush = Self.clone(diameter,opacity,0,0,hardness)
        brush._anchor = (x,y)
        return brush

    def fixed(self) -> Bool:
        return Bool(self._anchor)

    @staticmethod
    def retouch(diameter: Float64, tone: PixelTone, hardness: Int = 100,
                pencil: Bool = False) -> Self:
        return Self(diameter,0,False,False,0,0,pencil,hardness,tone,PixelTexture(),None,None,0,0,-1)

    def lift(mut self):
        """Start a new dab without ending the plane's coverage transaction."""
        self._radius = -1

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
             pressure: Float64 = 1) raises:
        var work = 0
        _ = self.draw_budgeted(plane,x,y,pressure,work)

    def draw_from(mut self, mut planes: List[PixelPlane], target: Int, source: Int,
                  x: Float64, y: Float64, pressure: Float64 = 1) raises:
        """Clone with an independent, committed source in the same stack.

        For Exact the offset maps destination cells to source cells. For
        Perspective it maps projected centers into the source layer. Layer
        origins and source selection belong to the caller. Never borrow a tile
        from the mutable destination or retain a reference between samples.
        """
        draw_from_layer[Self,Self._external](self,planes,target,source,x,y,pressure)

    def _external(mut self, mut plane: PixelPlane, source: Optional[PixelPlane],
                  x: Float64, y: Float64, pressure: Float64) raises:
        if not self.cloning or self.fixed() or self.tone.kind != OFF or self.erase:
            plane.cancel()
            raise Error("Choose another layer for Clone")
        var work = 0
        _ = self._draw(plane,x,y,pressure,work,NO_BUILDUP,PixelNib(),255,source)

    def spray(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
              pressure: Float64, flow: Int, mut work: Int) raises -> Tuple[Float64,Float64]:
        """One isolated impression. Higher flow deposits more of the remaining ink."""
        if not 1 <= flow <= MAX_FLOW:
            plane.cancel()
            raise Error("Invalid airbrush tip")
        return self.dab(plane,x,y,pressure,PixelNib(),work,flow)

    def dab(mut self, mut plane: PixelPlane, x: Float64, y: Float64, pressure: Float64,
            nib: PixelNib, mut work: Int, flow: Int = NO_BUILDUP,
            strength: UInt8 = 255, flipped: Bool = False) raises -> Tuple[Float64,Float64]:
        """One oriented mark. Strength scales tip coverage before selection and flow."""
        if not nib.valid() or not NO_BUILDUP <= flow <= MAX_FLOW or self.cloning or self.tone.kind != OFF:
            plane.cancel()
            raise Error("Invalid brush impression")
        self.lift()
        var center = self._draw(plane,x,y,pressure,work,flow,nib,strength,flipped=flipped)
        self.lift()
        return center

    def draw_budgeted(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
                      pressure: Float64, mut work: Int,
                      source: Optional[PixelPlane] = None) raises -> Tuple[Float64,Float64]:
        """Place one sampled stamp or sweep a disk with linearly changing radius.

        Brush softness uses the maximum signed distance to the edge, so
        subdividing a straight pressure ramp leaves the coverage unchanged.
        Pencil instead quantizes each sample to the pixel grid.
        Return the actual center and charge all tips for the same input
        sample to one work counter starting at zero.
        """
        if source and not self.fixed():
            plane.cancel()
            raise Error("A separate stamp source requires Fixed Clone")
        return self._draw(plane,x,y,pressure,work,NO_BUILDUP,PixelNib(),255,source)

    def _draw(mut self, mut plane: PixelPlane, var x: Float64, var y: Float64, pressure: Float64,
              mut work: Int, flow: Int, nib: PixelNib, strength: UInt8,
              external: Optional[PixelPlane] = None, flipped: Bool = False) raises -> Tuple[Float64,Float64]:
        if not (0 <= work <= _MAX_WORK and self.diameter > 0 and self.diameter <= MAX_DIAMETER and isfinite(pressure)
                and 0 <= self.hardness <= 100 and self.tone.valid() and self.texture.valid()
                and not (self.texture.tip.active() and (self.cloning or self.tone.kind != OFF))
                and -MAX_SIDE*32 <= self.offset_x <= MAX_SIDE*32
                and -MAX_SIDE*32 <= self.offset_y <= MAX_SIDE*32
                and abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16):
            plane.cancel()
            raise Error("Invalid brush sample")
        if self._anchor:
            if self.projection or not self.cloning:
                plane.cancel()
                raise Error("Invalid fixed clone")
            self.lift()
            var sx,sy = self._anchor.value()
            # Center each impression on one cell. A tiny tolerance keeps
            # interpolated grid crossings stable across packet boundaries.
            x = floor(x+1e-8)+0.5
            y = floor(y+1e-8)+0.5
            self.offset_x = sx-Int(floor(x))
            self.offset_y = sy-Int(floor(y))
        if plane.painting_mask() and (self.cloning or self.erase or self.tone.kind != OFF):
            plane.cancel()
            raise Error("Choose a brush or pencil for the mask")
        var r = 0.5*self.diameter*max(0.0,min(1.0,pressure))
        if self.pencil:
            # Odd diameters center on a pixel. Even ones straddle the
            # nearest pixel boundary. A 1 px tap always hits its own cell.
            var size = max(1,Int(2*r+0.5))
            r = 0.5*Float64(size)
            var offset = Float64(size%2)*0.5
            x = floor(x+0.5-offset)+offset
            y = floor(y+0.5-offset)+offset
        if not strength:
            # Even an empty impression supplies the snapped center for mirrors.
            return x,y
        if self.texture.tip.active():
            var frame = StampFrame(self.texture.tip,nib,max(0.5,r),flipped)
            self._stamp(plane,x,y,frame,work,flow,strength)
            self.lift()
            return x,y
        if self._radius < 0:
            self._x = x
            self._y = y
            self._radius = r
        # Interpolate raw radii. Clamping only the input endpoints would
        # paint a different taper when a device sends intermediate samples.
        if (self._radius-0.5)*(r-0.5) < 0:
            var t = (0.5-self._radius)/(r-self._radius)
            var sx = self._x+t*(x-self._x)
            var sy = self._y+t*(y-self._y)
            self._sweep(plane,sx,sy,0.5,work,flow,nib,strength,external)
        self._sweep(plane,x,y,r,work,flow,nib,strength,external)
        return x,y

    def _stamp(self, mut plane: PixelPlane, x: Float64, y: Float64, frame: StampFrame,
               mut work: Int, flow: Int, strength: UInt8) raises:
        """Clip before charging work. Share the normal paint, mask and undo paths."""
        var left = max(0,Int(floor(x-frame.reach_x+0.5)))
        var right = min(plane.width,Int(ceil(x+frame.reach_x-0.5)))
        var top = max(0,Int(floor(y-frame.reach_y+0.5)))
        var bottom = min(plane.height,Int(ceil(y+frame.reach_y-0.5)))
        if left >= right or top >= bottom:
            return
        work += (bottom-top)*(1+right-left)
        if work > _MAX_WORK:
            plane.cancel()
            raise Error("Brush span exceeds work limit")
        var weights = List[UInt8](length=TILE_SIDE,fill=0)
        var colors = List[UInt32](length=TILE_SIDE,fill=0)
        var columns = List[ColorSum]()
        var inks = List[UInt32]()
        if frame.tip.colored() and not self.erase and not plane.painting_mask():
            inks = List[UInt32](length=TILE_SIDE,fill=0)
        for row in range(top,bottom):
            var dy = Float64(row)+0.5-y
            var start,stop = frame._span(x,dy,left,right)
            if start >= stop:
                continue
            for base in range(start//TILE_SIDE*TILE_SIDE,stop,TILE_SIDE):
                var first = max(start,base)
                var end = min(stop,base+TILE_SIDE)
                var bits = UInt64(0)
                if len(inks):
                    for col in range(first,end):
                        var pixel = frame.rgba(Float64(col)+0.5-x,dy)
                        var weight = (Int(pixel & 255)*Int(strength)+127)//255
                        if weight:
                            inks[col-base] = pixel
                            weights[col-base] = UInt8(weight)
                            bits |= UInt64(1) << UInt64(col-base)
                else:
                    bits = frame._row(x,dy,first,end,base,strength,weights)
                if bits:
                    plane._brush_row(base,row,bits,self.color,self.erase,weights,colors,self.tone,columns,flow,inks)

    def _sweep(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
               raw: Float64, mut work: Int, flow: Int, nib: PixelNib, strength: UInt8,
               external: Optional[PixelPlane]) raises:
        var r = max(0.5,raw)
        var stretch = nib.stretch(r)
        var start = max(0.5,self._radius)
        var dx = x-self._x
        var dy = y-self._y
        var dr = r-start
        var length = sqrt(dx*dx+dy*dy)
        var ux: Float64 = 0.0
        var uy: Float64 = 0.0
        var slope: Float64 = 0.0
        var skew: Float64 = 0.0
        if length > abs(dr):
            ux = dx/length
            uy = dy/length
            slope = dr/length
            skew = dr/sqrt(length*length-dr*dr)
        var reach = max(start,r)+0.5
        var top = max(0,Int(floor(min(self._y,y)-reach)))
        var bottom = min(plane.height,Int(ceil(max(self._y,y)+reach)))
        # Keep the fade width fixed across pressure changes. At full
        # hardness only the outermost pixel is softened.
        var fade = 1.0+max(0.0,self.diameter-1)*Float64(100-self.hardness)/200
        # Wide fixed-color tips amortize tile lookups across a whole row.
        var batch = flow != NO_BUILDUP or plane.painting_mask() or self.tone.kind != OFF or (not self.cloning and max(start,r) >= _ROW_RADIUS)
        var weights = List[UInt8]()
        var colors = List[UInt32]()
        var columns = List[ColorSum]()
        if self.tone.filtering():
            columns = List[ColorSum](length=TILE_SIDE+2*FOCUS_RADIUS,fill=ColorSum(0))
        if batch:
            weights = List[UInt8](length=TILE_SIDE,fill=0)
            colors = List[UInt32](length=TILE_SIDE,fill=0)
        for row in range(top,bottom):
            var py = Float64(row)+0.5-self._y
            var lo = min(self._x,x)
            var hi = max(self._x,x)
            if abs(dy) > reach:
                var a = (py-reach)/dy
                var b = (py+reach)/dy
                var l = self._x+dx*max(0.0,min(a,b))
                var h = self._x+dx*min(1.0,max(a,b))
                lo = min(l,h)
                hi = max(l,h)
            var left = max(0,Int(floor(lo-reach)))
            var right = min(plane.width,Int(ceil(hi+reach)))
            # A perspective tip can read four committed cells per pixel.
            work += 1+max(0,right-left)*(4 if self.projection else 1)
            if work > _MAX_WORK:
                plane.cancel()
                raise Error("Brush span exceeds work limit")
            if left >= right:
                continue
            for base in range(left//TILE_SIDE*TILE_SIDE,right,TILE_SIDE):
                var bits = UInt64(0)
                for col in range(max(left,base),min(right,base+TILE_SIDE)):
                    var edge: Float64
                    var px = Float64(col)+0.5-self._x
                    var radius = start
                    if stretch > 0:
                        # A dab uses the existing circular bounds and budget.
                        edge = nib.inset(px,py,r,stretch)
                    elif length > abs(dr):
                        var along = px*ux+py*uy
                        var normal = abs(px*uy-py*ux)
                        var t = max(0.0,min(length,along+normal*skew))
                        radius += t*slope
                        px -= t*ux
                        var v = py-t*uy
                        var dist = sqrt(px*px+v*v)
                        edge = radius-dist
                    else:
                        # One endpoint disk contains the other.
                        var v = py
                        if dr > 0:
                            radius = r
                            px -= dx
                            v -= dy
                        edge = radius-sqrt(px*px+v*v)
                    if not (edge > -0.5):
                        continue
                    var coverage = strength
                    if self.pencil:
                        if edge < 0:
                            continue
                    else:
                        coverage = UInt8(min(1.0,(edge+0.5)/fade)*Float64(strength)+0.5)
                        if not coverage:
                            continue
                    if self.texture.active():
                        coverage = self.texture.apply(col,row,coverage)
                        if not coverage:
                            continue
                    if batch:
                        weights[col-base] = coverage
                        bits |= UInt64(1) << UInt64(col-base)
                    else:
                        self._cover(plane,col,row,coverage,external)
                if bits:
                    plane._brush_row(base,row,bits,self.color,self.erase,weights,colors,self.tone,columns,flow)
        self._x = x
        self._y = y
        self._radius = raw

    def _cover(self, mut plane: PixelPlane, x: Int, y: Int, coverage: UInt8,
               external: Optional[PixelPlane]) raises:
        var color = self.color
        if self.cloning:
            var source: UInt32
            if self.projection:
                if external:
                    source = clone_sample(external.value(),self.projection.value(),x,y,
                                          self.offset_x,self.offset_y)
                else:
                    source = clone_sample(plane,self.projection.value(),x,y)
            else:
                var sx = x+self.offset_x
                var sy = y+self.offset_y
                if external:
                    if not external.value().contains(sx,sy):
                        return
                    source = external.value().sample(sx,sy,False)
                else:
                    if not plane.contains(sx,sy):
                        return
                    source = plane.sample(sx,sy,False)
            var alpha = ((source & 255)*(self.color & 255)+127)//255
            if not alpha:
                return
            color = (source & 0xFFFFFF00) | alpha
        # A fixed patch can bring different colors to the same destination
        # cell. Composite in path order while reading the original source.
        plane.paint(x,y,color,coverage,self.erase,once=not self.fixed())
