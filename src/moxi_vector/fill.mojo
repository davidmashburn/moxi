"""Portable nonzero closed freehand fill queries, without Studio dependencies.

Every path implicitly closes last->first; author order and all samples survive.
Widths are ignored. Interior uses nonzero winding to match the native host;
lasso input uses even-odd. Boundary contact includes traced edges, even when
retraces cancel adjacent interiors (the same explicit convention as Lasso).
This is a geometric touch contract, not an antialiased pixel coverage query.

All helpers validate the complete source before reporting a hit. Invalid x/y,
coordinates outside +/-1e12, >1048576 points, invalid queries or offsets fail
closed. No allocation or author mutation. fill_valid requires >=3 points and a
noncollinear triple, not nonzero signed area. fill_bounds and nearest_node also
support finite degenerate paths for node editing. Empty/invalid bounds are
InkBounds.empty(); callers must reject invalid author data before indexing it.

fill_lasso_hit takes a borrowed world-space List[InkVertex] (3..2048 points),
compatible with the existing Lasso's retained outline, without importing it.
Only the fill is translated; lasso/query coordinates are already world-space.
Nearest-node ties choose the earliest original index. A repeated closing node
is retained, and the first duplicate wins. Inputs must not mutate during a call.

Validation, bounds, winding, sweep and nearest are O(points), constant scratch.
Lasso overlap is O(fill points * lasso points) worst case, with bounding-box
rejection and containment shortcuts. These are synchronous helpers: use the
existing visibility index and per-mark app scheduling for large documents.
Filtered expansion orientation is shared in algorithm with Lasso; it is copied
here because importing Lasso would introduce a Studio->fill->Lasso->Studio
cycle. Floating distance comparisons use a small outward roundoff guard at
ambiguous tangencies; no formal all-Float64 predicate proof is claimed.
"""
from std.collections import List
from std.math import fma, isfinite, sqrt
from .ink import InkVertex
from .visibility import InkBounds

comptime FILL_MAX_POINTS = 1048576
comptime FILL_MAX_LASSO_POINTS = 2048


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


def _orient(ax: Float64, ay: Float64, bx: Float64, by: Float64,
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
def _on_segment(ax: Float64, ay: Float64, bx: Float64, by: Float64,
                px: Float64, py: Float64) -> Bool:
    return (min(ax,bx)<=px<=max(ax,bx) and min(ay,by)<=py<=max(ay,by)
            and _orient(ax,ay,bx,by,px,py) == 0)


def _intersects(a: InkVertex, b: InkVertex, c: InkVertex, d: InkVertex) -> Bool:
    if (max(a.x,b.x)<min(c.x,d.x) or max(c.x,d.x)<min(a.x,b.x)
            or max(a.y,b.y)<min(c.y,d.y) or max(c.y,d.y)<min(a.y,b.y)):
        return False
    var abc = _orient(a.x,a.y,b.x,b.y,c.x,c.y)
    var abd = _orient(a.x,a.y,b.x,b.y,d.x,d.y)
    var cda = _orient(c.x,c.y,d.x,d.y,a.x,a.y)
    var cdb = _orient(c.x,c.y,d.x,d.y,b.x,b.y)
    return (abc*abd<0 and cda*cdb<0
            or abc == 0 and _on_segment(a.x,a.y,b.x,b.y,c.x,c.y)
            or abd == 0 and _on_segment(a.x,a.y,b.x,b.y,d.x,d.y)
            or cda == 0 and _on_segment(c.x,c.y,d.x,d.y,a.x,a.y)
            or cdb == 0 and _on_segment(c.x,c.y,d.x,d.y,b.x,b.y))


def _disc_edge(center: InkVertex, radius: Float64, a: InkVertex, b: InkVertex) -> Bool:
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


@fieldwise_init
struct _Info(ImplicitlyCopyable):
    var bounds: InkBounds
    var finite: Bool
    var area: Bool


@always_inline
def _coordinate(value: Float64) -> Bool:
    return isfinite(value) and abs(value)<=1e12


def _info(points: List[InkVertex], cap: Int = FILL_MAX_POINTS,
          check_area: Bool = True) -> _Info:
    var bounds = InkBounds.empty()
    if len(points)>cap:
        return _Info(bounds,False,False)
    var area = False
    var distinct = -1
    for i in range(len(points)):
        var p = points[i]
        if not _coordinate(p.x) or not _coordinate(p.y):
            return _Info(InkBounds.empty(),False,False)
        bounds = bounds.union(InkBounds(p.x,p.y,p.x,p.y))
        if check_area and i>0 and not area:
            var a = points[0]
            if distinct<0:
                if p.x != a.x or p.y != a.y:
                    distinct = i
            else:
                var b = points[distinct]
                area = _orient(a.x,a.y,b.x,b.y,p.x,p.y) != 0
    return _Info(bounds,True,area and len(points)>=3)


def fill_valid(points: List[InkVertex]) -> Bool:
    """Finite bounded xy and a noncollinear triple; widths have no role."""
    var info = _info(points)
    return info.finite and info.area


def fill_bounds(points: List[InkVertex], offset_x: Float64 = 0,
                offset_y: Float64 = 0) -> InkBounds:
    """Tight world-coordinate vertex AABB; valid for finite degenerates too."""
    var info = _info(points,FILL_MAX_POINTS,False)
    if not info.finite or info.bounds.is_empty() or not _coordinate(offset_x) or not _coordinate(offset_y):
        return InkBounds.empty()
    return InkBounds(info.bounds.x0+offset_x,info.bounds.y0+offset_y,
                     info.bounds.x1+offset_x,info.bounds.y1+offset_y)


def _location(points: List[InkVertex], x: Float64, y: Float64,
              even_odd: Bool = False, offset_x: Float64 = 0,
              offset_y: Float64 = 0) -> Bool:
    var winding, boundary = contour_winding(points,x,y,offset_x,offset_y)
    return boundary or ((winding%2 != 0) if even_odd else (winding != 0))


def contour_winding(points: List[InkVertex], var x: Float64, var y: Float64,
                    offset_x: Float64 = 0, offset_y: Float64 = 0) -> Tuple[Int,Bool]:
    if not len(points):
        return (0,False)
    # Prevalidated path. Translate the query, never materialize translated points.
    x -= offset_x
    y -= offset_y
    var winding = 0
    var a = points[len(points)-1]
    for b in points:
        if _on_segment(a.x,a.y,b.x,b.y,x,y):
            return (0,True)
        if a.y<=y<b.y:
            if _orient(a.x,a.y,b.x,b.y,x,y)>0:
                winding += 1
        elif b.y<=y<a.y:
            if _orient(a.x,a.y,b.x,b.y,x,y)<0:
                winding -= 1
        a = b
    return (winding,False)


def fill_contains(points: List[InkVertex], x: Float64, y: Float64,
                  offset_x: Float64 = 0, offset_y: Float64 = 0) -> Bool:
    var info = _info(points)
    if (not info.finite or not info.area or not _coordinate(x) or not _coordinate(y)
            or not _coordinate(offset_x) or not _coordinate(offset_y)):
        return False
    var qx = x-offset_x
    var qy = y-offset_y
    if not (info.bounds.x0<=qx<=info.bounds.x1 and info.bounds.y0<=qy<=info.bounds.y1):
        return False
    return _location(points,x,y,False,offset_x,offset_y)


def _capsule_edge(a: InkVertex, b: InkVertex, c: InkVertex, d: InkVertex,
                  radius: Float64) -> Bool:
    if (max(a.x,b.x)+radius<min(c.x,d.x) or max(c.x,d.x)+radius<min(a.x,b.x)
            or max(a.y,b.y)+radius<min(c.y,d.y) or max(c.y,d.y)+radius<min(a.y,b.y)):
        return False
    if _intersects(a,b,c,d):
        return True
    if radius == 0:
        return False
    return (_disc_edge(a,radius,c,d) or _disc_edge(b,radius,c,d)
            or _disc_edge(c,radius,a,b) or _disc_edge(d,radius,a,b))


def fill_sweep_hit(points: List[InkVertex], x0: Float64, y0: Float64,
                   x1: Float64, y1: Float64, radius: Float64,
                   offset_x: Float64 = 0, offset_y: Float64 = 0, edges_only: Bool = False,
                   even_odd: Bool = False) -> Bool:
    """Closed fill vs swept round eraser, including the implicit closing edge."""
    var info = _info(points)
    if (not info.finite or not info.area or not _coordinate(x0) or not _coordinate(y0)
            or not _coordinate(x1) or not _coordinate(y1) or not _coordinate(radius)
            or radius<0 or not _coordinate(offset_x) or not _coordinate(offset_y)):
        return False
    var a = InkVertex(x0-offset_x,y0-offset_y,0)
    var b = InkVertex(x1-offset_x,y1-offset_y,0)
    if not info.bounds.overlaps(InkBounds(min(a.x,b.x)-radius,min(a.y,b.y)-radius,
                                         max(a.x,b.x)+radius,max(a.y,b.y)+radius)):
        return False
    if (not edges_only and info.bounds.x0<=a.x<=info.bounds.x1 and info.bounds.y0<=a.y<=info.bounds.y1
            and _location(points,a.x,a.y,even_odd)):
        return True
    if (not edges_only and (a.x != b.x or a.y != b.y) and info.bounds.x0<=b.x<=info.bounds.x1
            and info.bounds.y0<=b.y<=info.bounds.y1 and _location(points,b.x,b.y,even_odd)):
        return True
    var c = points[len(points)-1]
    for d in points:
        if _capsule_edge(a,b,c,d,radius):
            return True
        c = d
    return False


@always_inline
def _distance(x: Float64, y: Float64, px: Float64, py: Float64) -> Float64:
    var dx = abs(px-x)
    var dy = abs(py-y)
    var scale = max(dx,dy)
    if scale == 0:
        return 0
    dx /= scale
    dy /= scale
    return sqrt(dx*dx+dy*dy)*scale


def fill_nearest_node(points: List[InkVertex], var x: Float64, var y: Float64,
                      radius: Float64, offset_x: Float64 = 0,
                      offset_y: Float64 = 0) -> Int:
    var info = _info(points,FILL_MAX_POINTS,False)
    if (not info.finite or not _coordinate(x) or not _coordinate(y)
            or not _coordinate(radius) or radius<0 or not _coordinate(offset_x)
            or not _coordinate(offset_y)):
        return -1
    x -= offset_x
    y -= offset_y
    var best = -1
    var distance = radius
    for i in range(len(points)):
        var d = _distance(x,y,points[i].x,points[i].y)
        if d<distance or (best<0 and d<=distance):
            best = i
            distance = d
    return best


def fill_lasso_hit(points: List[InkVertex], lasso_points: List[InkVertex],
                   offset_x: Float64 = 0, offset_y: Float64 = 0, edges_only: Bool = False,
                   even_odd: Bool = False) -> Bool:
    """Path fill vs closed even-odd lasso: crossings OR either containment."""
    var info = _info(points)
    var outline = _info(lasso_points,FILL_MAX_LASSO_POINTS)
    if (not info.finite or not info.area or not outline.finite or not outline.area
            or not _coordinate(offset_x) or not _coordinate(offset_y)):
        return False
    var local_lasso = InkBounds(outline.bounds.x0-offset_x,outline.bounds.y0-offset_y,
                                outline.bounds.x1-offset_x,outline.bounds.y1-offset_y)
    if not info.bounds.overlaps(local_lasso):
        return False
    var p = lasso_points[0]
    if not edges_only and _location(points,p.x,p.y,even_odd,offset_x,offset_y):
        return True
    p = points[0]
    if _location(lasso_points,p.x+offset_x,p.y+offset_y,True):
        return True
    var a = points[len(points)-1]
    for b in points:
        if (max(a.x,b.x)<local_lasso.x0 or min(a.x,b.x)>local_lasso.x1
                or max(a.y,b.y)<local_lasso.y0 or min(a.y,b.y)>local_lasso.y1):
            a = b
            continue
        var c = InkVertex(lasso_points[len(lasso_points)-1].x-offset_x,
                          lasso_points[len(lasso_points)-1].y-offset_y,0)
        for original in lasso_points:
            var d = InkVertex(original.x-offset_x,original.y-offset_y,0)
            if _intersects(a,b,c,d):
                return True
            c = d
        a = b
    return False
