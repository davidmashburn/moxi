"""Freeze an editable path as an antialiased page-space pixel selection."""
from std.collections import List
from moxi.pixel_lasso import MAX_LASSO_POINTS, PixelVertex
from moxi.pixel_marquee import PixelMarquee
from .bezier import BezierPath, flatten_bezier


def _append(path: BezierPath, dx: Float64, dy: Float64,
            mut points: List[PixelVertex], mut ends: List[Int]) raises:
    # One extra sample for the repeated closing anchor. The polygon
    # supplies the final straight edge for open guides as well.
    var remaining = MAX_LASSO_POINTS-len(points)
    var flat = flatten_bezier(path,error_px=0.125,max_points=remaining+1)
    var n = len(flat)
    if n > 1 and flat[0].x == flat[n-1].x and flat[0].y == flat[n-1].y:
        n -= 1
    if n > remaining:
        raise Error("Too many selection points")
    if n < 3:
        return
    for i in range(n):
        points.append(PixelVertex(flat[i].x+dx,flat[i].y+dy))
    ends.append(len(points))


def path_selection(path: BezierPath, dx: Float64 = 0, dy: Float64 = 0) raises -> PixelMarquee:
    """Use the interior only, independent of appearance, stroke width and view zoom."""
    if path.count() > MAX_LASSO_POINTS:
        raise Error("Too many selection nodes")
    path.validate_loops()
    var points = List[PixelVertex]()
    var ends = List[Int]()
    if path.compound():
        var start = 0
        while start < path.count():
            var loop = path.contour(start)
            _append(loop,dx,dy,points,ends)
            start += loop.count()
    else:
        _append(path,dx,dy,points,ends)
    if not len(ends):
        raise Error("Choose a path with an interior")
    return PixelMarquee.polygon(points,ends=ends,even_odd=path.even_odd)
