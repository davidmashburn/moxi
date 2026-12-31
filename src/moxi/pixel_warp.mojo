"""Map a pixel rectangle to an ordered quad in source-layer coordinates."""
from std.math import ceil, floor
from .pixel_lasso import PixelVertex
from .pixel_perspective import PlaneWeights
from .pixel_tiles import MAX_SIDE, TileBounds


comptime CORNER_LIMIT = 2*MAX_SIDE
comptime PHASE = 1 << 14


@fieldwise_init
struct WarpPoint(ImplicitlyCopyable, Equatable):
    var x: Int
    var y: Int

    def vertex(self) raises -> PixelVertex:
        if not (-CORNER_LIMIT <= self.x <= CORNER_LIMIT and -CORNER_LIMIT <= self.y <= CORNER_LIMIT):
            raise Error("Perspective corner outside the working area")
        return PixelVertex(Float64(self.x),Float64(self.y))


@fieldwise_init
struct WarpCorners(ImplicitlyCopyable, Equatable):
    var a: WarpPoint
    var b: WarpPoint
    var c: WarpPoint
    var d: WarpPoint

    @staticmethod
    def rectangle(width: Int, height: Int) -> Self:
        return Self(WarpPoint(0,0),WarpPoint(width,0),WarpPoint(width,height),WarpPoint(0,height))

    def corner(self, i: Int) -> WarpPoint:
        return self.a if i == 0 else self.b if i == 1 else self.c if i == 2 else self.d


def _side(a: WarpPoint, b: WarpPoint, x: Int, y: Int) -> Int:
    # Twice the signed area at the pixel center. Exact on shared edges.
    return (b.x-a.x)*(2*(y-a.y)+1)-(b.y-a.y)*(2*(x-a.x)+1)


def _tap(left: Int, right: Int, ratio: Float64, extent: Int, nearest: Bool) -> Int:
    # A vanishing line outside the surface must never wrap into the layer.
    # Compare signs before dividing, and bound the result before Int conversion.
    if not left:
        return 0 if right > 0 else -PHASE
    var divisor = 1+(Float64(right)/Float64(left))/ratio
    if not (divisor > 0 if left > 0 else divisor < 0):
        return -PHASE
    var position = Float64(extent)/divisor
    if not (-0.5 < position < Float64(extent)+0.5):
        return -PHASE
    if nearest:
        # Resolve a gridline tie toward the next cell without rounding
        # other samples to the (coarser) smooth interpolation grid.
        return Int(floor(position+1e-9))*PHASE
    return Int(floor(position*PHASE+0.5))


struct PixelWarp(ImplicitlyCopyable):
    """Forward support bounds and inverse pixel centers for one layer.

    The source spans [0,w] x [0,h]. Destination pixel indices start at
    the upper left of the smallest rectangle enclosing the four corners.
    """
    var corners: WarpCorners
    var dx: Int
    var dy: Int
    var width: Int
    var height: Int
    var _w: Int
    var _h: Int
    var _weights: PlaneWeights
    var _u: Float64
    var _v: Float64
    var _sign: Int

    def __init__(out self, width: Int, height: Int, frame: WarpCorners) raises:
        if not (0 < width <= MAX_SIDE and 0 < height <= MAX_SIDE):
            raise Error("Invalid perspective source dimensions")
        var weights = PlaneWeights(frame.a.vertex(),frame.b.vertex(),frame.c.vertex(),frame.d.vertex())
        var x = frame.a.x
        var y = frame.a.y
        var right = x
        var bottom = y
        for i in range(1,4):
            var p = frame.corner(i)
            x = min(x,p.x)
            y = min(y,p.y)
            right = max(right,p.x)
            bottom = max(bottom,p.y)
        if right-x > MAX_SIDE or bottom-y > MAX_SIDE:
            raise Error("Perspective result exceeds the layer size limit")
        self.dx = x
        self.dy = y
        self.width = right-x
        self.height = bottom-y
        self.corners = frame
        self._w = width
        self._h = height
        self._weights = weights
        self._sign = 1 if weights.c > 0 else -1
        # After weighting opposite edges, the two signed distances
        # across a point have ratio u:(1-u), and likewise for v.
        self._u = (weights.a*weights.d)/(weights.b*weights.c)
        self._v = (weights.a*weights.b)/(weights.d*weights.c)

    def taps(self, x: Int, y: Int, nearest: Bool = False) -> Tuple[Int,Int]:
        """Source coordinates in PHASE units. -PHASE has no filter support."""
        ref p = self.corners
        var px = x+self.dx
        var py = y+self.dy
        var left = self._sign*_side(p.d,p.a,px,py)
        var right = self._sign*_side(p.b,p.c,px,py)
        var top = self._sign*_side(p.a,p.b,px,py)
        var bottom = self._sign*_side(p.c,p.d,px,py)
        return _tap(left,right,self._u,self._w,nearest),_tap(top,bottom,self._v,self._h,nearest)

    def forward(self, x: Float64, y: Float64) raises -> PixelVertex:
        """The weighted bilinear terms cancel to a homography."""
        var u = x/Float64(self._w)
        var v = y/Float64(self._h)
        var a = (1-u)*(1-v)*self._weights.a
        var b = u*(1-v)*self._weights.b
        var c = u*v*self._weights.c
        var d = (1-u)*v*self._weights.d
        var denom = a+b+c+d
        if not (denom*Float64(self._sign) > (abs(a)+abs(b)+abs(c)+abs(d))*1e-8):
            raise Error("Perspective horizon too close to the layer")
        ref f = self.corners
        var px = a*Float64(f.a.x-self.dx)+b*Float64(f.b.x-self.dx)
        var py = a*Float64(f.a.y-self.dy)+b*Float64(f.b.y-self.dy)
        px += c*Float64(f.c.x-self.dx)+d*Float64(f.d.x-self.dx)
        py += c*Float64(f.c.y-self.dy)+d*Float64(f.d.y-self.dy)
        return PixelVertex(px/denom,py/denom)

    def project(self, box: TileBounds) raises -> TileBounds:
        # Extend support through the half-pixel fringe, including outside
        # the source. A pole there would make a finite bound unreliable.
        var left = Float64(box.x)-0.5
        var top = Float64(box.y)-0.5
        var right = Float64(box.right)+0.5
        var bottom = Float64(box.bottom)+0.5
        var area = TileBounds(self.width,self.height,0,0)
        for i in range(4):
            var x = left if i%2 == 0 else right
            var y = top if i < 2 else bottom
            var p: PixelVertex
            try:
                p = self.forward(x,y)
            except:
                # Only the fringe crosses a pole. The finite output
                # still bounds all samples, subject to the job limit.
                return TileBounds(0,0,self.width,self.height)
            area.x = min(area.x,max(0,Int(floor(p.x))-1))
            area.y = min(area.y,max(0,Int(floor(p.y))-1))
            area.right = max(area.right,min(self.width,Int(ceil(p.x))+1))
            area.bottom = max(area.bottom,min(self.height,Int(ceil(p.y))+1))
        return area
