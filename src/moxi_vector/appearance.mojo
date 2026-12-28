"""Borrow local vector paint, independent of layer effects and placement."""
from .bezier import bezier_bounds
from .studio import Studio, PathPaint, measure_curve


def borrow_paint(book: Studio, source: Int, target: Int) raises -> PathPaint:
    if (book.active or not book.can_touch(target) or book.marks[target].curve < 0
            or not 0 <= source < len(book.marks) or book.marks[source].hidden
            or book.marks[source].curve < 0 or not book.layers[book.marks[source].layer].style.visible):
        raise Error("Choose a visible vector path")
    var paint = book.path_paint(source)
    if source == target:
        return paint
    ref path = book.curves[Int(book.marks[target].curve)]
    if paint.filled and not path.closed:
        raise Error("Close the target before copying a fill")
    # Reject an invalid component of a compound before showing the preview.
    _ = measure_curve(path,paint.width,paint.filled,paint.outline)
    if paint.ramp.end:
        # Ignore both stroke extents and layer offsets. A gradient and its
        # path share a local coordinate space even after a move.
        var a = bezier_bounds(book.curves[Int(book.marks[source].curve)])
        var b = bezier_bounds(path)
        if not (a.x1 > a.x0 and a.y1 > a.y0 and b.x1 > b.x0 and b.y1 > b.y0):
            raise Error("Gradient needs an area")
        var sx = (b.x1-b.x0)/(a.x1-a.x0)
        var sy = (b.y1-b.y0)/(a.y1-a.y0)
        var x = b.x0+(paint.ramp.x-a.x0)*sx
        var y = b.y0+(paint.ramp.y-a.y0)*sy
        paint.ramp = paint.ramp.mapped(x,y,sx,0,0,sy)
        if not paint.ramp.valid():
            raise Error("Gradient outside supported range")
    return paint
