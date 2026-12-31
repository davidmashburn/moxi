"""Shared simple-ring checks for line path operations."""
from .bezier import BezierPath, BezierKind
from .predicates import orientation_sign, segments_intersect
from .ink import InkVertex

comptime _MIN_EDGE = 1e-7
comptime _MAX_COORD = 1e6


def _turn(a: InkVertex, b: InkVertex, c: InkVertex) -> Int:
    return orientation_sign(a.x,a.y,b.x,b.y,c.x,c.y)


def _same(a: InkVertex, b: InkVertex) -> Bool:
    return a.x == b.x and a.y == b.y


def _validate(points: List[InkVertex]) raises -> Int:
    """Reject self-contact and backtracking. Return the winding sign."""
    var n = len(points)
    if n < 3:
        raise Error("Need at least three corners")
    var first = 0
    for i in range(n):
        var a = points[i]
        var b = points[(i+1)%n]
        if max(abs(a.x-b.x),abs(a.y-b.y)) <= _MIN_EDGE:
            raise Error("Tiny or repeated polygon edge")
        var c = points[(i+2)%n]
        if _turn(a,b,c) == 0 and (b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y) <= 0:
            raise Error("Reversing polygon edge")
        if a.x < points[first].x or (a.x == points[first].x and a.y < points[first].y):
            first = i
        for j in range(i+2,n):
            if (j+1)%n != i and segments_intersect(a,b,points[j],points[(j+1)%n]):
                raise Error("Polygon touches itself")
    var sign = _turn(points[(first+n-1)%n],points[first],points[(first+1)%n])
    if not sign:
        raise Error("Polygon has no area")
    return sign


def polygon_points(path: BezierPath, dx: Float64, dy: Float64) raises -> List[InkVertex]:
    if path.compound() or not path.closed or path.count() < 3:
        raise Error("Choose a closed polygon")
    var result = List[InkVertex](capacity=path.count())
    for k in path._knots:
        if k.outgoing != BezierKind.LINE:
            raise Error("Only line segments are supported")
        var point = InkVertex(k.x+dx,k.y+dy,0)
        if not (abs(point.x) <= _MAX_COORD and abs(point.y) <= _MAX_COORD):
            raise Error("Polygon coordinate out of range")
        result.append(point)
    var n = len(result)
    if _same(result[0],result[n-1]):
        _ = result.pop()
    return result^
