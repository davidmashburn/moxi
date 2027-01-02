"""Multi-stop sRGB fill in curve-local coordinates. Each stop can attenuate the fill opacity."""
from std.math import sqrt
from .affine import Affine


comptime MAX_INTERIOR = 4
comptime STOP_GAP = 1e-6


struct Interior(ImplicitlyCopyable, Equatable):
    """Interior colors only. Unused positions are canonical zeroes."""
    var offsets: SIMD[DType.float64,MAX_INTERIOR]
    var colors: SIMD[DType.uint32,MAX_INTERIOR]

    # One complement byte per stop in geometric order, including both
    # endpoints. Zero encodes an unchanged opaque stop, even for black.
    var fades: UInt64

    def __init__(out self):
        self.offsets = 0
        self.colors = 0
        self.fades = 0

    def alpha(self, slot: Int) -> UInt32:
        return 255-UInt32((self.fades >> UInt64(8*slot)) & 255)

    def set_alpha(mut self, slot: Int, alpha: UInt32):
        var shift = UInt64(8*slot)
        self.fades = (self.fades & ~(UInt64(255) << shift)) | (UInt64(255-alpha) << shift)

    def shown(self, slot: Int, rgb: UInt32, fill: UInt32) -> UInt32:
        return (rgb & 0xFFFFFF00) | ((self.alpha(slot)*(fill & 255)+127)//255)

    def needs_table(self) -> Bool:
        return self.fades != 0 or self.count() != 0

    def count(self) -> Int:
        var n = 0
        while n < MAX_INTERIOR and self.colors[n] != 0:
            n += 1
        return n

    def at(self, i: Int) -> Float64:
        if i < 0:
            return 0
        if i >= MAX_INTERIOR or not self.colors[i]:
            return 1
        return self.offsets[i]

    def valid(self) -> Bool:
        var n = self.count()
        if self.fades >> UInt64(8*(n+2)):
            return False
        for i in range(MAX_INTERIOR):
            if i < n:
                if (self.colors[i] & 255) != 255 or not (self.offsets[i]-self.at(i-1) >= STOP_GAP-1e-14
                                                        and self.offsets[i] <= 1-STOP_GAP+1e-14):
                    return False
            elif self.colors[i] != 0 or self.offsets[i] != 0:
                return False
        return True

    def insert(mut self, i: Int, offset: Float64, color: UInt32, alpha: UInt32 = 255) raises:
        var n = self.count()
        if (alpha > 255 or n == MAX_INTERIOR or i < 0 or i > n or (color & 255) != 255 or
                not (offset-self.at(i-1) >= STOP_GAP-1e-14 and self.at(i)-offset >= STOP_GAP-1e-14)):
            raise Error("Invalid or excessive gradient stops")
        for k in range(n+1,i,-1):
            self.set_alpha(k+1,self.alpha(k))
        self.set_alpha(i+1,alpha)
        for k in range(n,i,-1):
            self.offsets[k] = self.offsets[k-1]
            self.colors[k] = self.colors[k-1]
        self.offsets[i] = offset
        self.colors[i] = color

    def remove(mut self, i: Int):
        var n = self.count()
        if i < 0 or i >= n:
            return
        for k in range(i+1,n+1):
            self.set_alpha(k,self.alpha(k+1))
        self.set_alpha(n+1,255)
        for k in range(i,n-1):
            self.offsets[k] = self.offsets[k+1]
            self.colors[k] = self.colors[k+1]
        self.offsets[n-1] = 0
        self.colors[n-1] = 0

    def reversed(self) -> Self:
        var result = Self()
        var n = self.count()
        for i in range(n+2):
            result.set_alpha(i,self.alpha(n+1-i))
        for i in range(n):
            result.colors[i] = self.colors[n-i-1]
            result.offsets[i] = 1-self.offsets[n-i-1]
        return result


struct Gradient(ImplicitlyCopyable, Equatable):
    # Zero means solid, otherwise opaque RGB. The first stop is the mark color.
    var end: UInt32
    var x: Float64
    var y: Float64
    var u: Float64
    var v: Float64
    # A radial fill maps the unit disk with columns (u-x,v-y) and (sx,sy).
    var radial: Bool
    var sx: Float64
    var sy: Float64
    var stops: Interior

    def __init__(out self, end: UInt32 = 0, x: Float64 = 0, y: Float64 = 0,
                 u: Float64 = 0, v: Float64 = 0, radial: Bool = False, sx: Float64 = 0, sy: Float64 = 0,
                 stops: Interior = Interior()):
        self.end = end
        self.x = x
        self.y = y
        self.u = u
        self.v = v
        self.radial = radial
        self.sx = sx
        self.sy = sy
        self.stops = stops

    def valid(self) -> Bool:
        var dx = self.u-self.x
        var dy = self.v-self.y
        if self.radial:
            var area = dx*self.sy-dy*self.sx
            var norm = dx*dx+dy*dy+self.sx*self.sx+self.sy*self.sy
            if not (abs(self.sx) <= 1e12 and abs(self.sy) <= 1e12 and
                    area*area >= 1e-12*norm and abs(area) >= 1e-7*norm):
                return False
        elif self.sx != 0 or self.sy != 0:
            return False
        return (self.stops.valid() and (self.end & 255) == 255 and abs(self.x) <= 1e12 and abs(self.y) <= 1e12
                and abs(self.u) <= 1e12 and abs(self.v) <= 1e12 and dx*dx+dy*dy >= 1e-12)

    def second(self, first: UInt32) -> UInt32:
        return (self.end & 0xFFFFFF00) | (first & 255)

    def sample(self, first: UInt32, x: Float64, y: Float64) -> UInt32:
        if not self.end:
            return first
        var dx = self.u-self.x
        var dy = self.v-self.y
        var t: Float64
        if self.radial:
            var det = dx*self.sy-dy*self.sx
            var a = ((x-self.x)*self.sy-(y-self.y)*self.sx)/det
            var b = ((y-self.y)*dx-(x-self.x)*dy)/det
            t = min(1.0,sqrt(a*a+b*b))
        else:
            t = max(0.0,min(1.0,((x-self.x)*dx+(y-self.y)*dy)/(dx*dx+dy*dy)))
        return self.color_at(first,t)

    def interval(self, offset: Float64) -> Int:
        var i = 0
        while i < self.stops.count() and self.stops.offsets[i] < offset:
            i += 1
        return i

    def fraction(self, i: Int, offset: Float64) -> Float64:
        var left = self.stops.at(i-1)
        return (max(0.0,min(1.0,offset))-left)/(self.stops.at(i)-left)

    def opacity_at(self, i: Int, t: Float64) -> Float64:
        var a = Float64(self.stops.alpha(i))
        return a+(Float64(self.stops.alpha(i+1))-a)*t

    def color_at(self, first: UInt32, offset: Float64) -> UInt32:
        var i = self.interval(offset)
        var t = self.fraction(i,offset)
        var low = first if not i else self.stops.colors[i-1]
        var high = self.end if i == self.stops.count() else self.stops.colors[i]
        var color = UInt32(self.opacity_at(i,t)*Float64(first & 255)/255+0.5)
        for i in range(1,4):
            var shift = UInt32(i*8)
            var a = Float64((low >> shift) & 255)
            var b = Float64((high >> shift) & 255)
            color |= UInt32(a+(b-a)*t+0.5) << shift
        return color

    def insert_sample(mut self, first: UInt32, offset: Float64) raises -> Int:
        """Split the local blend, keeping stop opacity independent of fill alpha."""
        if not self.valid() or not (offset > 0 and offset < 1):
            raise Error("Invalid gradient sample")
        var i = self.interval(offset)
        var color = self.color_at(first,offset)
        var alpha = UInt32(self.opacity_at(i,self.fraction(i,offset))+0.5)
        self.stops.insert(i,offset,color | 255,alpha)
        return i

    def shifted(self, dx: Float64, dy: Float64) -> Self:
        if not self.end:
            return self
        return Self(self.end,self.x+dx,self.y+dy,self.u+dx,self.v+dy,self.radial,self.sx,self.sy,self.stops)

    def mapped(self, x: Float64, y: Float64, a: Float64, b: Float64,
               c: Float64, d: Float64) -> Self:
        """Map disk axes directly and linear color fields by the inverse transpose."""
        if not self.end:
            return self
        var dx = self.u-self.x
        var dy = self.v-self.y
        if self.radial:
            return Self(self.end,x,y,x+a*dx+c*dy,y+b*dx+d*dy,True,
                        a*self.sx+c*self.sy,b*self.sx+d*self.sy,self.stops)
        var nx = d*dx-b*dy
        var ny = a*dy-c*dx
        var k = (a*d-b*c)*(dx*dx+dy*dy)/(nx*nx+ny*ny)
        return Self(self.end,x,y,x+nx*k,y+ny*k,stops=self.stops)

    def transformed(self, t: Affine, dx: Float64, dy: Float64) -> Self:
        if not self.end:
            return self
        var p = t.point(self.x+dx,self.y+dy)
        var i = t.vector(1,0)
        var j = t.vector(0,1)
        return self.mapped(p.x,p.y,i.x,i.y,j.x,j.y)


struct Gradients(Movable):
    """Only paths with a gradient fill need an entry. Rows survive paint-order edits."""
    var rows: Dict[Int,Gradient]

    def __init__(out self):
        self.rows = Dict[Int,Gradient]()

    def get(self, row: Int) -> Gradient:
        if not len(self.rows):
            return Gradient()
        return self.rows.get(row,Gradient())

    def put(mut self, row: Int, ramp: Gradient):
        if ramp.end:
            self.rows[row] = ramp
        elif len(self.rows):
            _ = self.rows.pop(row,Gradient())
