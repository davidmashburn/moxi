"""Four-corner projective geometry and clone sampling."""
from .pixel_lasso import PixelVertex
from .pixel_tiles import MAX_SIDE, PixelPlane
from .pixel_scale import blend_four


comptime _LIMIT = MAX_SIDE*16
comptime _NEAR = 1e-6


def _inside(p: PixelVertex) -> Bool:
    return abs(p.x) <= _LIMIT and abs(p.y) <= _LIMIT


@fieldwise_init
struct CloneShift(ImplicitlyCopyable):
    """Destination and source centers, and the horizon relative to the destination."""
    var dest: PixelVertex
    var source: PixelVertex
    var gx: Float64
    var gy: Float64
    var scale: Float64

    def map(self, x: Float64, y: Float64) -> Tuple[Bool,Float64,Float64]:
        """Return false for either side of the stroke crossing the horizon."""
        var u = x-self.dest.x
        var v = y-self.dest.y
        var q = self.gx*u+self.gy*v
        var w = 1+(1-self.scale)*q
        if not (1+q > _NEAR and w > _NEAR):
            return False,0,0
        # In homogeneous coordinates divide each point by its horizon
        # value, add the source minus destination, then project back.
        # Subtract the anchor first to keep large coordinates local.
        var k = self.scale/w
        var sx = self.source.x+k*(u+(self.source.x-self.dest.x)*q)
        var sy = self.source.y+k*(v+(self.source.y-self.dest.y)*q)
        if not (abs(sx) <= _LIMIT and abs(sy) <= _LIMIT):
            return False,0,0
        return True,sx,sy


def _turn(a: PixelVertex, b: PixelVertex, c: PixelVertex) raises -> Float64:
    # Area alone admits million-pixel edges only a millionth of a pixel
    # apart. Require each triangle to span at least 1/16 pixel across
    # its longest axis-aligned extent to bound cancellation at the grid.
    var dx = b.x-a.x
    var dy = b.y-a.y
    var ex = c.x-a.x
    var ey = c.y-a.y
    var span = max(max(abs(dx),abs(dy)),max(abs(ex),abs(ey)))
    span = max(span,max(abs(dx-ex),abs(dy-ey)))
    var det = dx*ey-dy*ex
    if abs(det) < max(1.0,span/16):
        raise Error("Spread the perspective corners apart")
    return det


struct PlaneWeights(ImplicitlyCopyable):
    """Signed homogeneous weights, each the turn opposite its corner."""
    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64

    def __init__(out self, a: PixelVertex, b: PixelVertex, c: PixelVertex, d: PixelVertex) raises:
        if not (_inside(a) and _inside(b) and _inside(c) and _inside(d)):
            raise Error("Choose four corners on the page")
        self.a = _turn(b,c,d)
        self.b = _turn(c,d,a)
        self.c = _turn(d,a,b)
        self.d = _turn(a,b,c)
        if not (self.b/self.c > _NEAR and self.d/self.c > _NEAR and self.a/self.c > _NEAR):
            raise Error("Choose a convex surface in order around its edge")


struct ClonePlane(ImplicitlyCopyable):
    """A perspective grid needs only its horizon to translate a texture.

    Pick consecutive corners of a projected rectangle, in either winding.
    Use one coordinate system throughout, including the pixel centers.
    """
    var _a: PixelVertex
    var _gx: Float64
    var _gy: Float64

    def __init__(out self, a: PixelVertex, b: PixelVertex, c: PixelVertex, d: PixelVertex) raises:
        var weights = PlaneWeights(a,b,c,d)
        var ux = b.x-a.x
        var uy = b.y-a.y
        var vx = d.x-a.x
        var vy = d.y-a.y
        var det = weights.c
        # Write C-A = r(B-A) + s(D-A). The homogeneous corners
        # form a parallelogram after dividing by their horizon values.
        var r = weights.b/det
        var s = weights.d/det
        var along = (s-1)/r
        var across = (r-1)/s
        self._a = a
        self._gx = (along*vy-across*uy)/det
        self._gy = (ux*across-vx*along)/det

    def depth(self, point: PixelVertex) -> Float64:
        return 1+self._gx*(point.x-self._a.x)+self._gy*(point.y-self._a.y)

    def shift(self, source: PixelVertex, dest: PixelVertex) raises -> CloneShift:
        if not (_inside(source) and _inside(dest)):
            raise Error("Choose a source and destination on the page")
        var src = self.depth(source)
        var dst = self.depth(dest)
        if not (src > _NEAR and dst > _NEAR):
            raise Error("Choose both points on the visible side of the surface")
        return CloneShift(dest,source,self._gx/dst,self._gy/dst,src/dst)


comptime _PHASE = 1 << 14


def clone_sample(plane: PixelPlane, shift: CloneShift, x: Int, y: Int,
                 dx: Int = 0, dy: Int = 0) raises -> UInt32:
    """Read only pre-stroke pixels. Ignore projected centers outside the layer.

    Coordinates follow the page convention: the first pixel spans [0,1)
    with center 0.5. At the edges extend the last half-cell to the border.
    """
    var ok,u,v = shift.map(Float64(x)+0.5,Float64(y)+0.5)
    # Change layer origins only after projection. Translating the source
    # anchor alone would also change the slope across a receding surface.
    u += Float64(dx)
    v += Float64(dy)
    if not ok or u < 0 or v < 0 or u >= Float64(plane.width) or v >= Float64(plane.height):
        return 0
    var px = max(0.0,u-0.5)
    var py = max(0.0,v-0.5)
    var i = Int(px)
    var j = Int(py)
    var p = plane.sample(i,j,False)
    var fx = Int((px-Float64(i))*_PHASE+0.5)
    var fy = Int((py-Float64(j))*_PHASE+0.5)
    if not fx and not fy:
        return p
    var right = min(plane.width-1,i+1)
    var bottom = min(plane.height-1,j+1)
    return blend_four(p,plane.sample(right,j,False),plane.sample(i,bottom,False),
                      plane.sample(right,bottom,False),(_PHASE-fx)*(_PHASE-fy),
                      fx*(_PHASE-fy),(_PHASE-fx)*fy,fx*fy,_PHASE*_PHASE,0)
