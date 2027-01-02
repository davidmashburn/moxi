"""Bounded conversion on Pencil lift. The caller still owns the live mark."""
from .sketch_shape import recognize
from .ink import InkSample, InkVertex
from .bezier import BezierPath, bezier_fill_valid
from .fill import fill_valid
from .smooth import SmoothCursor, SmoothOptions, SmoothState, SMOOTH_MAX_BURST
from .studio import MAX_PATH_KNOTS

comptime PENCIL_FIT_WORK = 32768


@fieldwise_init
struct PencilMode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime OPEN = Self(0)
    comptime LOOP = Self(1)
    comptime SOLID = Self(2)


@fieldwise_init
struct PencilClosure(ImplicitlyCopyable):
    var mode: PencilMode
    var radius: Int

    @staticmethod
    def disabled() -> Self:
        return Self(PencilMode.OPEN,12)

    def target(self, points: List[InkVertex]) -> Bool:
        return self.mode != PencilMode.OPEN and 1 <= len(points) <= MAX_PATH_KNOTS

    def near(self, points: List[InkVertex], scale: Float64) -> Bool:
        if not self.target(points) or len(points) < 3:
            return False
        var start = points[0]
        var last = points[len(points)-1]
        var r = Float64(self.radius)/scale
        if (last.x-start.x)**2+(last.y-start.y)**2 > r*r:
            return False
        # Require the tip to have left the closing target. A dot or a
        # short flick wholly inside the target should never turn into a loop.
        var far = Float64(0)
        var axis = start
        for p in points:
            var d = (p.x-start.x)**2+(p.y-start.y)**2
            if d > far:
                far = d
                axis = p
        if far <= r*r:
            return False
        # Ignore sub-point wobble on an out-and-back flick. Compare the
        # perpendicular departure in screen space without normalizing.
        for p in points:
            var cross = (axis.x-start.x)*(p.y-start.y)-(axis.y-start.y)*(p.x-start.x)
            if (cross*scale)**2 >= far:
                return fill_valid(points)
        return False


def _seal(mut path: BezierPath) -> Bool:
    if path.count() < 2:
        return False
    var last = path._knots[path.count()-1]
    if last.x == path._knots[0].x and last.y == path._knots[0].y:
        if path.count() == 2:
            return False
        _ = path._knots.pop()
        path._knots[0].in_x = last.in_x
        path._knots[0].in_y = last.in_y
    path.set_closed(True)
    return bezier_fill_valid(path)


def pencil_path(points: List[InkVertex], scale: Float64, smooth: Float64,
                work: Int = PENCIL_FIT_WORK,
                closure: PencilClosure = PencilClosure.disabled(), shapes: Bool = False,
                samples: List[InkSample] = List[InkSample]()) raises -> BezierPath:
    """One uniform stroke to editable nodes. Empty asks to keep the original.

    Tolerance applies to the locally filtered live centerline in screen points.
    Without shape correction, zero smoothing retains all distinct consecutive positions.
    A fit which runs out of work uses the same exact polyline fallback.
    """
    var path = BezierPath(MAX_PATH_KNOTS)
    if not 2 <= len(points) <= MAX_PATH_KNOTS:
        return path^
    if not (0.0 <= smooth <= 1.0 and 1e-6 <= scale <= 1e6 and 0 < work <= PENCIL_FIT_WORK):
        raise Error("Invalid Pencil settings")
    if not (0 <= closure.mode.value <= PencilMode.SOLID.value and 1 <= closure.radius <= 32):
        raise Error("Invalid Pencil closure")
    var close = closure.near(points,scale)
    if shapes:
        try:
            var cleaned = recognize(points,scale,close,samples)
            if cleaned.count():
                return cleaned^
        except:
            # A fit can move a handle outside the authoring range. Keep
            # the exact same freehand fallback as a recognition miss.
            pass
    if smooth > 0 and len(points) > 2:
        var options = SmoothOptions(error_px=0.1+2.9*smooth*smooth,zoom=scale,
                                    max_knots=len(points),max_window=min(512,len(points)),
                                    max_total_work=work,min_reduction=1)
        var fit = SmoothCursor(points,List[Int](),options)
        while not fit.advance(points,0,SMOOTH_MAX_BURST):
            pass
        if fit.state == SmoothState.COMPLETE:
            var result = fit.take()
            swap(path,result.path)
            # The fitting cap limits scratch, not future Node edits.
            path.max_knots = MAX_PATH_KNOTS
            if not close or _seal(path):
                return path^
            # At high smoothing, two coincident anchors or a straight fit
            # may erase a valid loop. Preserve the measured silhouette.
            path = BezierPath(MAX_PATH_KNOTS)
    for p in points:
        if p.width != points[0].width:
            raise Error("Pencil requires uniform width")
        if path.count():
            var last = path._knots[path.count()-1]
            if p.x == last.x and p.y == last.y:
                continue
        path.append_line(p.x,p.y)
    if path.count() < 2 or (close and not _seal(path)):
        return BezierPath(MAX_PATH_KNOTS)
    return path^
