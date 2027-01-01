"""Page-space affine mapping shared by previews, editing and repeat tools."""
from std.math import cos, sin, floor, isfinite, sqrt, tan
from .ink import InkVertex
from .visibility import InkBounds


@fieldwise_init
struct Pivot(ImplicitlyCopyable, Equatable):
    var x: Float64
    var y: Float64

    @staticmethod
    def center(box: InkBounds) -> Self:
        return Self((box.x0+box.x1)/2,(box.y0+box.y1)/2)

    def valid(self) -> Bool:
        return isfinite(self.x) and isfinite(self.y) and abs(self.x) <= 1e12 and abs(self.y) <= 1e12


@fieldwise_init
struct WidthPolicy(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime SCALE = Self(0)
    comptime KEEP = Self(1)


@fieldwise_init
struct Axes(ImplicitlyCopyable, Equatable):
    """Signed independent scale factors, then shear along one axis."""
    var x: Float64
    var y: Float64
    var shear: Float64
    var vertical: Bool

    def valid(self) -> Bool:
        return (0.25 <= abs(self.x) <= 2 and 0.25 <= abs(self.y) <= 2
                and abs(self.shear) <= 60)

    def identity(self) -> Bool:
        return self.x == 1 and self.y == 1 and self.shear == 0


struct Affine(ImplicitlyCopyable):
    var angle: Float64
    var scale: Float64
    var pivot_x: Float64
    var pivot_y: Float64
    var width_policy: WidthPolicy
    var translate_x: Float64
    var translate_y: Float64
    var axes: Axes
    var _slope: Float64
    var _weight: Float64
    var _cos: Float64
    var _sin: Float64

    def __init__(out self, angle_degrees: Float64, scale: Float64 = 1,
                 pivot_x: Float64 = 0, pivot_y: Float64 = 0,
                 width_policy: WidthPolicy = WidthPolicy.SCALE,
                 translate_x: Float64 = 0, translate_y: Float64 = 0,
                 axes: Axes = Axes(1,1,0,False)) raises:
        if (not axes.valid() or not isfinite(angle_degrees) or abs(angle_degrees) > 360000
                or not isfinite(scale) or not 1e-6 <= scale <= 1e6
                or not Pivot(pivot_x,pivot_y).valid()
                or not isfinite(translate_x) or abs(translate_x) > 1e12
                or not isfinite(translate_y) or abs(translate_y) > 1e12
                or (width_policy != WidthPolicy.SCALE and width_policy != WidthPolicy.KEEP)):
            raise Error("Invalid affine transform")
        self.axes = axes
        self._slope = tan(axes.shear*(3.14159265358979323846/180))
        self._weight = scale*sqrt(abs(axes.x*axes.y))
        self.angle = angle_degrees-floor(angle_degrees/360)*360
        self.scale = scale
        self.pivot_x = pivot_x
        self.pivot_y = pivot_y
        self.translate_x = translate_x
        self.translate_y = translate_y
        self.width_policy = width_policy
        # Keep integer-coordinate quarter turns free of trigonometric noise.
        if self.angle == 0:
            self._cos, self._sin = 1, 0
        elif self.angle == 90:
            self._cos, self._sin = 0, 1
        elif self.angle == 180:
            self._cos, self._sin = -1, 0
        elif self.angle == 270:
            self._cos, self._sin = 0, -1
        else:
            var radians = self.angle*(3.14159265358979323846/180)
            self._cos, self._sin = cos(radians), sin(radians)

    def around(self, pivot: Pivot) raises -> Self:
        """Reuse the linear part and width policy at a new page point."""
        if not pivot.valid():
            raise Error("Invalid affine pivot")
        var local = self
        local.pivot_x = pivot.x
        local.pivot_y = pivot.y
        return local

    @staticmethod
    def reflection(x: Float64, y: Float64, degrees: Float64) raises -> Self:
        """Reflect across a line measured clockwise from the page X axis."""
        # R(theta) diag(1,-1) R(-theta) = R(2 theta) diag(1,-1).
        # Keep this decomposed form for the ordinary affine history record.
        return Self(2*degrees,1,x,y,WidthPolicy.KEEP,axes=Axes(1,-1,0,False))

    def identity(self) -> Bool:
        return (self.axes.identity() and self.angle == 0 and self.scale == 1
                and self.translate_x == 0 and self.translate_y == 0)

    def width(self, value: Float64) -> Float64:
        return value*self._weight if self.width_policy == WidthPolicy.SCALE else value

    def point(self, x: Float64, y: Float64) -> InkVertex:
        var p = self.vector(x-self.pivot_x,y-self.pivot_y)
        return InkVertex(self.translate_x+self.pivot_x+p.x,self.translate_y+self.pivot_y+p.y,0)

    def vector(self, var dx: Float64, var dy: Float64) -> InkVertex:
        if not self.axes.identity():
            dx *= self.axes.x
            dy *= self.axes.y
            if self.axes.vertical:
                dy += self._slope*dx
            else:
                dx += self._slope*dy
        return InkVertex(self.scale*(self._cos*dx-self._sin*dy),
                         self.scale*(self._sin*dx+self._cos*dy),0)

    def inverse(self, x: Float64, y: Float64) -> InkVertex:
        var dx = (x-self.translate_x-self.pivot_x)/self.scale
        var dy = (y-self.translate_y-self.pivot_y)/self.scale
        if not self.axes.identity():
            var u = self._cos*dx+self._sin*dy
            var v = -self._sin*dx+self._cos*dy
            if self.axes.vertical:
                v -= self._slope*u
            else:
                u -= self._slope*v
            return InkVertex(self.pivot_x+u/self.axes.x,self.pivot_y+v/self.axes.y,0)
        return InkVertex(self.pivot_x+self._cos*dx+self._sin*dy,
                         self.pivot_y-self._sin*dx+self._cos*dy,0)
