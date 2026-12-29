"""Open cubic spirals from a center and a fixed outer endpoint."""
from std.math import cos, sin, log, exp, sqrt, isfinite
from .bezier import BezierPath, _coord

comptime MAX_QUARTERS = 48
comptime MAX_OPENING = 90
comptime MIN_RETAIN = 50
comptime MAX_RETAIN = 95
comptime MAX_SEGMENTS = 1024
comptime _QUARTER = 1.57079632679489661923


@fieldwise_init
struct SpiralMode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime EVEN = Self(0)
    comptime COIL = Self(1)


struct Spiral(ImplicitlyCopyable):
    var mode: SpiralMode
    var quarters: Int
    var reverse: Bool
    var opening: Int
    var retain: Int

    def __init__(out self):
        self.mode = SpiralMode.EVEN
        self.quarters = 12
        self.reverse = False
        self.opening = 0
        self.retain = 80

    def path(self, cx: Float64, cy: Float64, x: Float64, y: Float64,
             scale: Float64) raises -> BezierPath:
        """Interpolate in angle. Positive rotation winds clockwise in page space."""
        var coil = self.mode == SpiralMode.COIL
        if (not coil and self.mode != SpiralMode.EVEN
                or not 1 <= self.quarters <= MAX_QUARTERS
                or not 0 <= self.opening <= MAX_OPENING
                or not MIN_RETAIN <= self.retain <= MAX_RETAIN
                or not _coord(cx) or not _coord(cy) or not _coord(x) or not _coord(y)
                or not isfinite(scale) or scale <= 0):
            raise Error("Invalid spiral parameters")
        var dx = x-cx
        var dy = y-cy
        var radius = sqrt(dx*dx+dy*dy)
        var path = BezierPath()
        if radius == 0:
            return path^
        var span = Float64(self.quarters)*_QUARTER
        var slope = (1-Float64(self.opening)/100)/span
        var k = -log(Float64(self.retain)/100)/(4*_QUARTER) if coil else Float64(0)
        # For f = r(t) exp(it), bound |f''''| on [-span,0]. The cubic
        # Hermite remainder in any direction is <= max|f''''| h^4 / 384.
        var fourth = (1+k*k)*(1+k*k) if coil else 1+4*slope
        var bound = radius*scale*fourth
        var pieces = 2
        var h = Float64(_QUARTER)/Float64(pieces)
        while bound*h*h*h*h > 0.1*384:
            pieces += 1
            if pieces*self.quarters > MAX_SEGMENTS:
                raise Error("Spiral exceeds the subdivision budget")
            h = Float64(_QUARTER)/Float64(pieces)
        var n = pieces*self.quarters
        var sign = Float64(-1 if self.reverse else 1)
        var out_x = Float64(0)
        var out_y = Float64(0)
        for i in range(n+1):
            var t = Float64(i-n)*h
            var c = cos(t)
            var s = sign*sin(t)
            var u = c*dx-s*dy
            var v = s*dx+c*dy
            var r = exp(k*t) if coil else (Float64(self.opening)/100 if i == 0 else 1+t*slope)
            var dr = k*r if coil else slope
            var px = x if i == n else cx+r*u
            var py = y if i == n else cy+r*v
            var hx = (dr*u-sign*r*v)*(h/3)
            var hy = (dr*v+sign*r*u)*(h/3)
            if i == 0:
                path.append_line(px,py)
            else:
                path.append_cubic(out_x,out_y,px-hx,py-hy,px,py)
            out_x = px+hx
            out_y = py+hy
        return path^
