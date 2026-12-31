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
from std.math import isfinite, sqrt
from .ink import InkVertex
from .predicates import orientation_sign, point_on_segment, segments_intersect, disc_intersects_segment
from .visibility import InkBounds

comptime FILL_MAX_POINTS = 1048576
comptime FILL_MAX_LASSO_POINTS = 2048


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
                area = orientation_sign(a.x,a.y,b.x,b.y,p.x,p.y) != 0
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
        if point_on_segment(a.x,a.y,b.x,b.y,x,y):
            return (0,True)
        if a.y<=y<b.y:
            if orientation_sign(a.x,a.y,b.x,b.y,x,y)>0:
                winding += 1
        elif b.y<=y<a.y:
            if orientation_sign(a.x,a.y,b.x,b.y,x,y)<0:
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
    if segments_intersect(a,b,c,d):
        return True
    if radius == 0:
        return False
    return (disc_intersects_segment(a,radius,c,d) or disc_intersects_segment(b,radius,c,d)
            or disc_intersects_segment(c,radius,a,b) or disc_intersects_segment(d,radius,a,b))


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
            if segments_intersect(a,b,c,d):
                return True
            c = d
        a = b
    return False
