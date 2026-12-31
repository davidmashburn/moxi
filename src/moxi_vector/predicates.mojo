"""Robust orientation and boundary contact for bounded, finite ink geometry."""
from std.math import fma
from .ink import InkVertex


def _grow(mut values: SIMD[DType.float64,32], mut count: Int, value: Float64):
    # Zero-eliminating expansion addition: bounded 16 product components.
    var q = value
    var target = 0
    for i in range(count):
        var b = values[i]
        var total = q+b
        var bv = total-q
        var tail = (q-(total-bv))+(b-bv)
        if tail != 0:
            values[target] = tail
            target += 1
        q = total
    if q != 0 or target == 0:
        values[target] = q
        target += 1
    count = target


def _product(mut values: SIMD[DType.float64,32], mut count: Int,
             a: Float64, b: Float64, sign: Float64):
    var product = a*b
    var ac = 134217729.0*a
    var ah = ac-(ac-a)
    var al = a-ah
    var bc = 134217729.0*b
    var bh = bc-(bc-b)
    var bl = b-bh
    var error = ((ah*bh-product)+ah*bl+al*bh)+al*bl
    _grow(values,count,error*sign)
    _grow(values,count,product*sign)


@always_inline
def _difference_tail(a: Float64, b: Float64, result: Float64) -> Float64:
    var bv = a-result
    return (a-(result+bv))+(bv-b)


def orientation_sign(ax: Float64, ay: Float64, bx: Float64, by: Float64,
            cx: Float64, cy: Float64) -> Int:
    """Filtered exact sign for finite bounded Float64 input; no heap scratch."""
    if ax == bx == cx or ay == by == cy:
        return 0
    var x = ax-cx
    var y = by-cy
    var u = ay-cy
    var v = bx-cx
    var left = x*y
    var right = u*v
    var det = left-right
    if abs(left)+abs(right)>1e-280 and abs(det)>3.3306690738754716e-16*(abs(left)+abs(right)):
        return 1 if det>0 else -1
    var xt = _difference_tail(ax,cx,x)
    var yt = _difference_tail(by,cy,y)
    var ut = _difference_tail(ay,cy,u)
    var vt = _difference_tail(bx,cx,v)
    # Certify the common exact-zero case without constructing an expansion.
    # Equal rounded products AND equal exact FMA residuals prove equality when
    # all four input differences are exact. The normal-product floor excludes
    # an underflowed residual. A near-collinear determinant of +/-1 cannot pass.
    if (left == right and abs(left)>1e-280 and xt == 0 and yt == 0
            and ut == 0 and vt == 0 and fma(x,y,-left) == fma(u,v,-right)):
        return 0
    # Positive exact powers of two keep tiny-coordinate products representable.
    # The fallback is only used after the ordinary roundoff filter is uncertain.
    var magnitude = max(max(abs(x),abs(y)),max(abs(u),abs(v)))
    for _ in range(2):
        if magnitude>0 and magnitude<1e-100:
            var scale: Float64 = 1.3407807929942597e154
            x *= scale
            y *= scale
            u *= scale
            v *= scale
            xt *= scale
            yt *= scale
            ut *= scale
            vt *= scale
            magnitude *= scale
    var values = SIMD[DType.float64,32](0)
    var count = 0
    _product(values,count,x,y,1)
    _product(values,count,x,yt,1)
    _product(values,count,xt,y,1)
    _product(values,count,xt,yt,1)
    _product(values,count,u,v,-1)
    _product(values,count,u,vt,-1)
    _product(values,count,ut,v,-1)
    _product(values,count,ut,vt,-1)
    var last = values[count-1]
    return 1 if last>0 else (-1 if last<0 else 0)


@always_inline
def point_on_segment(ax: Float64, ay: Float64, bx: Float64, by: Float64,
                px: Float64, py: Float64) -> Bool:
    return (min(ax,bx)<=px<=max(ax,bx) and min(ay,by)<=py<=max(ay,by)
            and orientation_sign(ax,ay,bx,by,px,py) == 0)


def segments_intersect(a: InkVertex, b: InkVertex, c: InkVertex, d: InkVertex) -> Bool:
    if (max(a.x,b.x)<min(c.x,d.x) or max(c.x,d.x)<min(a.x,b.x)
            or max(a.y,b.y)<min(c.y,d.y) or max(c.y,d.y)<min(a.y,b.y)):
        return False
    var abc = orientation_sign(a.x,a.y,b.x,b.y,c.x,c.y)
    var abd = orientation_sign(a.x,a.y,b.x,b.y,d.x,d.y)
    var cda = orientation_sign(c.x,c.y,d.x,d.y,a.x,a.y)
    var cdb = orientation_sign(c.x,c.y,d.x,d.y,b.x,b.y)
    return (abc*abd<0 and cda*cdb<0
            or abc == 0 and point_on_segment(a.x,a.y,b.x,b.y,c.x,c.y)
            or abd == 0 and point_on_segment(a.x,a.y,b.x,b.y,d.x,d.y)
            or cda == 0 and point_on_segment(c.x,c.y,d.x,d.y,a.x,a.y)
            or cdb == 0 and point_on_segment(c.x,c.y,d.x,d.y,b.x,b.y))


def disc_intersects_segment(center: InkVertex, radius: Float64, a: InkVertex, b: InkVertex) -> Bool:
    if (center.x+radius<min(a.x,b.x) or center.x-radius>max(a.x,b.x)
            or center.y+radius<min(a.y,b.y) or center.y-radius>max(a.y,b.y)):
        return False
    var dx = b.x-a.x
    var dy = b.y-a.y
    var px = center.x-a.x
    var py = center.y-a.y
    var direction_scale = max(abs(dx),abs(dy))
    var t: Float64 = 0
    if direction_scale>0:
        var ux = dx/direction_scale
        var uy = dy/direction_scale
        t = max(0.0,min(1.0,((px*ux+py*uy)/direction_scale)/(ux*ux+uy*uy)))
    var ex = px-t*dx
    var ey = py-t*dy
    # Bound cancellation in the projected vector, not in its squared norm.
    # This avoids sqrt(epsilon)*edge-length hit slop on very long edges.
    var guard = 2e-15*(abs(px)+abs(py)+abs(dx)+abs(dy)+radius)
    var scale = max(max(abs(ex),abs(ey)),radius+guard)
    if scale == 0:
        return True
    var nx = ex/scale
    var ny = ey/scale
    var nr = (radius+guard)/scale
    return nx*nx+ny*ny<=nr*nr
