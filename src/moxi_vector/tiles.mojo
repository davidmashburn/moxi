"""Regular or staggered artwork covering a page-space rectangle."""
from std.math import ceil, floor
from .affine import Affine
from .visibility import InkBounds


@fieldwise_init
struct TileCenter(ImplicitlyCopyable):
    var x: Float64
    var y: Float64


def _range(low: Float64, high: Float64, size: Float64, step: Float64, limit: Int) raises -> Tuple[Int,Int]:
    # Strict overlap only. Suppress contact through a culling guard or
    # roundoff at an exact edge. Reject remote indices that lose precision.
    var a = (low-size/2)/step
    var b = (high+size/2)/step
    if not -1e10 <= a < b <= 1e10:
        raise Error("Move the pattern closer")
    var start = Int(floor(a+1e-9))+1
    var stop = Int(ceil(b-1e-9))
    if stop-start > limit:
        raise Error("Increase size or spacing")
    return start,stop


def tile_centers(box: InkBounds, x: Float64, y: Float64, width: Float64, height: Float64,
                 angle: Float64, gap: Int, brick: Bool, limit: Int) raises -> List[TileCenter]:
    """Anchor one tile at (x,y). Rotate both axes and the half-row offset."""
    if (not box.valid() or not abs(x) <= 1e12 or not abs(y) <= 1e12
            or not 1e-6 <= width <= 4e12 or not 1e-6 <= height <= 4e12
            or not 0 <= gap <= 200 or not 1 <= limit <= 64):
        raise Error("Use a simpler, wider tile")
    var fwd = Affine(angle)
    var inv = Affine(-angle)
    var center = inv.vector((box.x0+box.x1)/2-x,(box.y0+box.y1)/2-y)
    var a = inv.vector((box.x1-box.x0)/2,0)
    var b = inv.vector(0,(box.y1-box.y0)/2)
    var rx = abs(a.x)+abs(b.x)
    var ry = abs(a.y)+abs(b.y)
    var dx = width*(1+Float64(gap)/100)
    var dy = height*(1+Float64(gap)/100)
    var first, end = _range(center.y-ry,center.y+ry,height,dy,limit)
    var result = List[TileCenter]()
    # The local ranges test both rotated axes. Also check the two page
    # axes so a diagonal grid does not charge every corner of its bounds.
    var u = fwd.vector(width/2,0)
    var v = fwd.vector(0,height/2)
    var hx = abs(u.x)+abs(v.x)
    var hy = abs(u.y)+abs(v.y)
    for row in range(first,end):
        var shift = dx/2 if brick and (row & 1) else Float64(0)
        var left, right = _range(center.x-rx-shift,center.x+rx-shift,width,dx,limit)
        for col in range(left,right):
            var p = fwd.vector(Float64(col)*dx+shift,Float64(row)*dy)
            var cx = x+p.x
            var cy = y+p.y
            if cx+hx <= box.x0 or cx-hx >= box.x1 or cy+hy <= box.y0 or cy-hy >= box.y1:
                continue
            if len(result) >= limit:
                raise Error("Increase size or spacing")
            result.append(TileCenter(cx,cy))
    if not len(result):
        raise Error("Tap inside the shape")
    return result^
