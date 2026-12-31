"""Mitered parallel contours that keep every edge of a simple ring."""
from std.math import sqrt
from .bezier import BezierPath
from .predicates import segments_intersect
from .ink import InkVertex
from .polygon import _validate, polygon_points, _MIN_EDGE, _MAX_COORD

comptime MAX_OFFSET_KNOTS = 256
comptime MAX_OFFSET = 128
comptime MITER_LIMIT = 8


def parallel_path(path: BezierPath, distance: Int, capacity: Int,
                  dx: Float64 = 0, dy: Float64 = 0) raises -> BezierPath:
    """Positive expands, negative contracts. Translation follows construction."""
    if (path.count() > MAX_OFFSET_KNOTS or distance == 0
            or not -MAX_OFFSET <= distance <= MAX_OFFSET):
        raise Error("Invalid path offset")
    var src = polygon_points(path,0,0)
    var sign = _validate(src)
    var n = len(src)
    var normals = List[InkVertex](capacity=n)
    for i in range(n):
        var a = src[i]
        var b = src[(i+1)%n]
        var ux = b.x-a.x
        var uy = b.y-a.y
        var scale = Float64(sign)/sqrt(ux*ux+uy*uy)
        normals.append(InkVertex(uy*scale,-ux*scale,0))
    var dst = List[InkVertex](capacity=n)
    for i in range(n):
        var u = normals[(i+n-1)%n]
        var v = normals[i]
        # The displacement has dot product distance with both normals.
        # Its squared length divided by distance squared is 2/denom.
        var denom = 1+u.x*v.x+u.y*v.y
        if denom < 2.0/Float64(MITER_LIMIT*MITER_LIMIT):
            raise Error("Offset corner too sharp")
        var factor = Float64(distance)/denom
        var p = InkVertex(src[i].x+(u.x+v.x)*factor,src[i].y+(u.y+v.y)*factor,0)
        if not (abs(p.x) <= _MAX_COORD and abs(p.y) <= _MAX_COORD):
            raise Error("Offset out of range")
        dst.append(p)
    # A large inset may form a simple ring again *after* collapsing.
    # Check each edge orientation plus nonlocal contact with the source.
    for i in range(n):
        var a = dst[i]
        var b = dst[(i+1)%n]
        var v = normals[i]
        if Float64(sign)*((b.y-a.y)*v.x-(b.x-a.x)*v.y) <= _MIN_EDGE:
            raise Error("Offset collapses an edge")
        for j in range(n):
            if segments_intersect(a,b,src[j],src[(j+1)%n]):
                raise Error("Offset crosses the original")
    if _validate(dst) != sign:
        raise Error("Offset reverses the polygon")
    if dx != 0 or dy != 0:
        # Baking a large placement into a copy can merge tiny edges.
        for i in range(n):
            dst[i].x += dx
            dst[i].y += dy
        if _validate(dst) != sign:
            raise Error("Offset loses precision at this placement")
    var result = BezierPath(capacity)
    for p in dst:
        result.append_line(p.x,p.y)
    result.set_closed(True)
    result.even_odd = path.even_odd
    return result^
