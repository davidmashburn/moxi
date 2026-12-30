"""Width grips at fractional stroke positions. Lengths are in author space."""
from .ink import InkVertex
from .trim import project_ink
from .widths import WIDTH_LIMIT, WidthSplit, _measure, local_width
from std.math import sqrt


def pick_width(points: List[InkVertex], x: Float64, y: Float64, scale: Float64) -> Float64:
    """Use the same 22-point target as Trim. Snap along the chosen edge."""
    var u = project_ink(points,x,y,scale)
    if u < 0 or u == Float64(Int(u)):
        return u
    var i = Int(u)
    var t = u-Float64(i)
    var dx = points[i+1].x-points[i].x
    var dy = points[i+1].y-points[i].y
    if min(t,1-t)*sqrt(dx*dx+dy*dy)*scale <= 5:
        return Float64(i if t <= 0.5 else i+1)
    return u


def between_widths(points: List[InkVertex], center: Float64, reach: Int, percent: Int,
                   mut splits: List[WidthSplit]) raises -> List[Float64]:
    """Insert a peak and up to two shoulders. Existing coordinates never move."""
    var n = len(points)
    if (not (center > 0 and center < Float64(n-1)) or center == Float64(Int(center))
            or not 1 <= reach <= 100 or not 1 <= percent <= 400 or n >= WIDTH_LIMIT):
        raise Error("Invalid width grip")
    var distances = List[Float64]()
    _ = _measure(points,distances)
    var total = distances[n-1]
    var edge = Int(center)
    var fraction = center-Float64(edge)
    var origin = distances[edge]+fraction*(distances[edge+1]-distances[edge])
    var radius = total*Float64(reach)/100
    if not distances[edge] < origin < distances[edge+1] or not radius > 0:
        raise Error("Width position too close")
    var values = List[Float64](capacity=min(WIDTH_LIMIT,n+3))
    var added = List[WidthSplit](capacity=3)
    var j = 0
    for k in range(3):
        var position = origin+Float64(k-1)*radius
        if position <= 0 or position >= total:
            continue
        while j < n and distances[j] <= position:
            values.append(local_width(points[j].width,distances[j]-origin,radius,percent))
            j += 1
        var left = distances[j-1]
        var right = distances[j]
        # A coincident reach limit already has an unmodified sample.
        if k != 1 and min(position-left,right-position) <= total*1e-14:
            continue
        if n+len(added) >= WIDTH_LIMIT:
            raise Error("No room for new width points")
        var t = fraction if k == 1 else (position-left)/(right-left)
        var width = (1-t)*points[j-1].width+t*points[j].width
        if k == 1:
            width = local_width(width,0,radius,percent)
        added.append(WidthSplit(len(values),t))
        values.append(width)
    for i in range(j,n):
        values.append(local_width(points[i].width,distances[i]-origin,radius,percent))
    splits = added^
    return values^
