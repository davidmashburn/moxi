"""Borrow local vector paint, independent of layer effects and placement."""
from .gradient import Gradient
from .bezier import bezier_bounds
from .visibility import InkBounds
from .studio import Studio, PathPaint, measure_curve


def borrow_paint(book: Studio, source: Int, target: Int) raises -> PathPaint:
    if (book.active or not book.can_touch(target) or book.marks[target].curve < 0
            or not 0 <= source < len(book.marks) or book.marks[source].hidden
            or book.marks[source].curve < 0 or not book.layers[book.marks[source].layer].style.visible):
        raise Error("Choose a visible vector path")
    var paint = book.path_paint(source)
    if source == target:
        return paint
    return capture_style(book,source,paint).fit(book,target)


def capture_style(book: Studio, slot: Int, paint: PathPaint) raises -> SavedStyle:
    if (not 0 <= slot < len(book.marks) or book.marks[slot].curve < 0):
        raise Error("Style needs a vector path")
    var box = InkBounds(0,0,1,1)
    if paint.ramp.end:
        box = bezier_bounds(book.curves[Int(book.marks[slot].curve)])
    var style = SavedStyle(paint,box)
    if not style.valid():
        raise Error("Invalid path style")
    return style


@fieldwise_init
struct SavedStyle(ImplicitlyCopyable, Equatable):
    """Geometry-free reusable paint. Only gradients need a source frame."""
    var paint: PathPaint
    var frame: InkBounds

    def valid(self) -> Bool:
        var p = self.paint
        if (not (p.width > 0 and p.width <= 1e6)
                or (p.outline and (not p.filled or (p.outline & 255) == 0))):
            return False
        if not p.ramp.end:
            return p.ramp == Gradient() and self.frame == InkBounds(0,0,1,1)
        var a = self.frame
        return (p.filled and p.ramp.valid() and a.valid() and a.x1 > a.x0 and a.y1 > a.y0
                and max(abs(a.x0),abs(a.x1),abs(a.y0),abs(a.y1)) <= 2e12)

    def fit(self, book: Studio, target: Int) raises -> PathPaint:
        if (not self.valid() or book.active or not book.can_touch(target) or book.marks[target].curve < 0):
            raise Error("Choose an editable vector path")
        var paint = self.paint
        ref path = book.curves[Int(book.marks[target].curve)]
        if paint.filled and not path.closed:
            raise Error("Close the target before copying a fill")
        # Reject an invalid component of a compound before showing the preview.
        _ = measure_curve(path,paint.width,paint.filled,paint.outline)
        if paint.ramp.end:
            # Ignore both stroke extents and layer offsets. A gradient and its
            # path share a local coordinate space even after a move.
            var a = self.frame
            var b = bezier_bounds(path)
            if not (a.x1 > a.x0 and a.y1 > a.y0 and b.x1 > b.x0 and b.y1 > b.y0):
                raise Error("Gradient needs an area")
            if a == b:
                return paint
            var sx = (b.x1-b.x0)/(a.x1-a.x0)
            var sy = (b.y1-b.y0)/(a.y1-a.y0)
            var x = b.x0+(paint.ramp.x-a.x0)*sx
            var y = b.y0+(paint.ramp.y-a.y0)*sy
            paint.ramp = paint.ramp.mapped(x,y,sx,0,0,sy)
            if not paint.ramp.valid():
                raise Error("Gradient outside supported range")
        return paint
