"""Derived pressure centerlines and explicit simplification masks.

The reduce_ink API produces a conservative, bounded-window preview.

simplify_ink instead selects original samples for an undoable author edit.

For the preview API, the caller retains canonical
actual samples separately. Source vertices are never modified. Each output
vertex has its original source index, so anchors and later edits retain
provenance. It does not fit Beziers, denoise input, or preserve topology as a
Boolean outline would.
"""
from std.collections import List
from std.math import isfinite, sqrt
from std.sys import size_of
from .widths import WIDTH_LIMIT
from .ink import InkVertex


struct InkReductionOptions(ImplicitlyCopyable):
    var geometry_error: Float64
    var width_error: Float64
    var max_window: Int
    var corner_cosine: Float64

    def __init__(out self, geometry_error: Float64 = 0.5,
                 width_error: Float64 = 0.1, max_window: Int = 64,
                 corner_cosine: Float64 = 0.8660254037844386):
        self.geometry_error = geometry_error
        self.width_error = width_error
        self.max_window = max_window
        self.corner_cosine = corner_cosine

    def valid(self) -> Bool:
        return (isfinite(self.geometry_error) and self.geometry_error >= 0
                and isfinite(self.width_error) and self.width_error >= 0
                and self.max_window >= 1 and self.max_window <= 256
                and isfinite(self.corner_cosine)
                and self.corner_cosine >= -1 and self.corner_cosine <= 1)


struct ReducedInk(Movable):
    var points: List[InkVertex]
    var source_indices: List[Int]
    var source_count: Int
    var mandatory_count: Int
    var candidate_tests: Int
    var distance_checks: Int
    var max_candidate_span: Int
    var max_geometry_error: Float64
    var max_width_error: Float64
    var scratch_mask_bytes: Int

    def __init__(out self):
        self.points = List[InkVertex]()
        self.source_indices = List[Int]()
        self.source_count = 0
        self.mandatory_count = 0
        self.candidate_tests = 0
        self.distance_checks = 0
        self.max_candidate_span = 0
        self.max_geometry_error = 0
        self.max_width_error = 0
        self.scratch_mask_bytes = 0

    def retained_bytes(self) -> Int:
        """Allocated vertex/index payload; excludes allocator bookkeeping."""
        return (self.points.capacity()*size_of[InkVertex]()
                + self.source_indices.capacity()*size_of[Int]())

    def useful(self) -> Bool:
        """Adopt only when capacity bytes beat the full source vertex payload."""
        return self.retained_bytes() < self.source_count*size_of[InkVertex]()


@fieldwise_init
struct _SegmentCheck(ImplicitlyCopyable):
    var fits: Bool
    var checks: Int
    var geometry_error: Float64
    var width_error: Float64


def _gap(a: InkVertex, b: InkVertex) -> Float64:
    # Continuously sweeping discs gives the convex hull of the two end
    # discs. The painted strip and its caps sit inside that hull. Bound
    # the small crescent between the hull and the actual tapered strip.
    var dr = abs(a.width-b.width)/2
    if dr == 0:
        return 0
    var x = b.x-a.x
    var y = b.y-a.y
    var d2 = x*x+y*y
    if d2 <= 4*dr*dr:
        # The strip contains a capsule of the smaller radius.
        return dr
    # For radius slope s < 1/2, the excess relative to the local radius
    # is <= sqrt(1+s²)-1 inside the strip's length, and <= 1/sqrt(1-s²)-1
    # over either cap. Both are <= s².
    return min(dr,0.5*max(a.width,b.width)*dr*dr/d2)


def _check_segment(points: List[InkVertex], start: Int, end: Int,
                   options: InkReductionOptions, edge_error: Float64 = 0) -> _SegmentCheck:
    var result = _SegmentCheck(True, 0, 0, 0)
    if end == start+1:
        return result
    var a = points[start]
    var b = points[end]
    var dx = b.x-a.x
    var dy = b.y-a.y
    var squared_length = dx*dx+dy*dy
    if squared_length <= 1e-24:
        result.fits = False
        return result
    var gap = Float64(0)
    var deviation = Float64(0)
    if edge_error:
        gap = max(_gap(a,b),_gap(points[end-1],b))
        if points[end-1].x == b.x and points[end-1].y == b.y and points[end-1].width != b.width:
            result.fits = False
            return result
    var previous_t: Float64 = 0
    for i in range(start+1, end):
        result.checks += 1
        var p = points[i]
        var t = ((p.x-a.x)*dx+(p.y-a.y)*dy)/squared_length
        # Monotone projection forbids shortcuts over travel reversals.
        if t < previous_t-1e-12 or t > 1+1e-12:
            result.fits = False
            return result
        t = max(0.0, min(1.0, t))
        previous_t = t
        var ex = p.x-(a.x+t*dx)
        var ey = p.y-(a.y+t*dy)
        var squared_error = ex*ex+ey*ey
        var width_error = abs(p.width-(a.width+t*(b.width-a.width)))
        if squared_error > options.geometry_error*options.geometry_error or width_error > options.width_error:
            result.fits = False
            return result
        if edge_error:
            var prev = points[i-1]
            if ((prev.x == p.x and prev.y == p.y and prev.width != p.width)
                    or width_error > 0.1*p.width):
                result.fits = False
                return result
            gap = max(gap,_gap(prev,p))
            deviation = max(deviation,sqrt(squared_error)+0.5*width_error)
            if deviation+gap > edge_error:
                result.fits = False
                return result
        result.geometry_error = max(result.geometry_error, sqrt(squared_error))
        result.width_error = max(result.width_error, width_error)
    return result


def _mandatory_corner(a: InkVertex, b: InkVertex, c: InkVertex,
                      cosine: Float64) -> Bool:
    var dx0 = b.x-a.x
    var dy0 = b.y-a.y
    var dx1 = c.x-b.x
    var dy1 = c.y-b.y
    var length0 = sqrt(dx0*dx0+dy0*dy0)
    var length1 = sqrt(dx1*dx1+dy1*dy1)
    # Stationary contact and its pressure transitions remain explicit.
    if length0 <= 1e-12 or length1 <= 1e-12:
        return True
    var dot = (dx0*dx1+dy0*dy1)/(length0*length1)
    return dot <= 0 or dot <= cosine


def _width_extremum(a: Float64, b: Float64, c: Float64) -> Bool:
    var before = b-a
    var after = c-b
    # Strict extrema and the edges of a flat pressure plateau are anchors.
    return ((before > 0 and after <= 0) or (before < 0 and after >= 0)
            or (before == 0 and after != 0))


def _validate(point: InkVertex) raises:
    if (not isfinite(point.x) or not isfinite(point.y)
            or not isfinite(point.width) or point.width < 0 or point.width > 1e6
            or abs(point.x) > 1e12 or abs(point.y) > 1e12):
        raise Error("Invalid ink vertex")


def reduce_ink(points: List[InkVertex], anchors: List[Int],
               options: InkReductionOptions = InkReductionOptions()) raises -> ReducedInk:
    """Reduce within explicit position/width gates, never across an anchor.

    anchors must be sorted, unique source indices. Endpoints, turns of at
    least 30 degrees by default, all reversals and all width extrema are
    added automatically. Candidate spans are capped at max_window <= 256.
    Try the farthest endpoint, then halve until valid: this sacrifices global
    minimality for bounded work. At most 2*N*max_window point checks and O(N)
    memory; there is no recursion or work proportional to N squared.

    Geometry is measured in source/document units; the caller chooses the
    desired zoom-dependent tolerance. Width error is full diameter error.
    Monotone projection and checked linear width at each source vertex also
    bound errors between source vertices under linear interpolation. This
    does not promise preservation of crossings closer than the tolerance.
    """
    if not options.valid():
        raise Error("Invalid ink reduction options")
    var count = len(points)
    var mandatory = List[Bool](length=count, fill=False)
    var previous_anchor = -1
    for anchor in anchors:
        if anchor < 0 or anchor >= count or anchor <= previous_anchor:
            raise Error("Ink anchors must be sorted unique source indices")
        mandatory[anchor] = True
        previous_anchor = anchor
    var result = ReducedInk()
    result.source_count = count
    result.scratch_mask_bytes = mandatory.capacity()*size_of[Bool]()
    for i in range(count):
        var point = points[i]
        _validate(point)
        if i == 0 or i == count-1:
            mandatory[i] = True
        elif (_mandatory_corner(points[i-1], point, points[i+1], options.corner_cosine)
              or _width_extremum(points[i-1].width, point.width, points[i+1].width)):
            mandatory[i] = True
        if mandatory[i]:
            result.mandatory_count += 1
    if count == 0:
        return result^
    result.points.append(points[0])
    result.source_indices.append(0)
    var start = 0
    while start < count-1:
        var end = min(count-1, start+options.max_window)
        for i in range(start+1, end+1):
            if mandatory[i]:
                end = i
                break
        while True:
            result.candidate_tests += 1
            result.max_candidate_span = max(result.max_candidate_span, end-start)
            var check = _check_segment(points, start, end, options)
            result.distance_checks += check.checks
            if check.fits:
                result.max_geometry_error = max(result.max_geometry_error, check.geometry_error)
                result.max_width_error = max(result.max_width_error, check.width_error)
                break
            end = start+max(1, (end-start)//2)
        result.points.append(points[end])
        result.source_indices.append(end)
        start = end
    return result^


def _keep(mut mask: List[UInt8], i: Int):
    mask[i//8] |= UInt8(1 << (i%8))


def _selected(mask: List[UInt8], i: Int) -> Bool:
    return (mask[i//8] & UInt8(1 << (i%8))) != 0


def _reduce(mut mask: List[UInt8], source: List[InkVertex], first: Int, last: Int, tolerance: Float64):
    var options = InkReductionOptions(tolerance,2*tolerance)
    var lo = first
    while lo < last:
        var best = lo+1
        # All attempts through the first rejection together scan fewer
        # than four times the number of samples by which we advance.
        while best < last:
            var target = min(last,lo+2*(best-lo))
            if not _check_segment(source,lo,target,options,tolerance).fits:
                break
            best = target
        _keep(mask,best)
        lo = best


def simplify_ink(source: List[InkVertex], tolerance: Float64,
                 selected: List[Bool] = List[Bool]()) raises -> List[UInt8]:
    var n = len(source)
    if not 3 <= n <= WIDTH_LIMIT or not 0.0 < tolerance <= 3e6:
        raise Error("Invalid pressure reduction")
    if len(selected) and len(selected) != n:
        raise Error("Stale pressure selection")
    var mask = List[UInt8](length=(n+7)//8,fill=0)
    _keep(mask,0)
    # Protect an interior control for Both tips, even on a straight line.
    var middle = n//2
    var best = n
    _validate(source[0])
    _validate(source[n-1])
    for i in range(1,n-1):
        var p = source[i]
        _validate(p)
        if ((p.x != source[0].x or p.y != source[0].y)
                and (p.x != source[n-1].x or p.y != source[n-1].y)
                and abs(i-n//2) < best):
            middle = i
            best = abs(i-n//2)
    var start = 0
    for i in range(1,n):
        if i == middle or i == n-1 or (len(selected) and not selected[i]):
            if i == start+1:
                _keep(mask,i)
            else:
                _reduce(mask,source,start,i,tolerance)
            start = i
    return mask^


def selected_ink(source: List[InkVertex], mask: List[UInt8]) raises -> List[InkVertex]:
    var n = len(source)
    if (not 3 <= n <= WIDTH_LIMIT or len(mask) != (n+7)//8
            or not _selected(mask,0) or not _selected(mask,n-1)
            or (n%8 and Int(mask[len(mask)-1]) >> (n%8) != 0)):
        raise Error("Invalid pressure mask")
    var count = 0
    for i in range(n):
        count += Int(_selected(mask,i))
    if count < 3:
        raise Error("Missing interior control")
    var kept = List[InkVertex](capacity=count)
    for i in range(n):
        if _selected(mask,i):
            kept.append(source[i])
    return kept^
