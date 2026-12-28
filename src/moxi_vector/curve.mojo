"""Bounded, derived cubic centerlines with continuous polyline error bounds.

The caller keeps author points. Spans retain original endpoint indices and
exact endpoint values. Error is measured at a specified zoom, over whole
source edges, not only samples. Sharp features and pressure extrema are
anchors. Topology within the allowed error distance is not certified.
"""
from std.collections import List
from std.math import isfinite, sqrt
from std.sys import size_of
from .ink import InkVertex
from .svg_ink import SvgInkWriter, SVG_INK_MAX_BYTES


@fieldwise_init
struct CurveKind(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime DOT = Self(0)
    comptime LINE = Self(1)
    comptime CUBIC = Self(2)


struct InkCurveOptions(ImplicitlyCopyable):
    var error_px: Float64
    var width_error_px: Float64
    var zoom: Float64
    var max_window: Int
    var max_segments: Int
    var corner_cosine: Float64

    def __init__(out self, error_px: Float64 = 0.25, width_error_px: Float64 = 0.1,
                 zoom: Float64 = 1, max_window: Int = 64,
                 max_segments: Int = 100_000,
                 corner_cosine: Float64 = 0.8660254037844386):
        self.error_px = error_px
        self.width_error_px = width_error_px
        self.zoom = zoom
        self.max_window = max_window
        self.max_segments = max_segments
        self.corner_cosine = corner_cosine

    def valid(self) -> Bool:
        return (isfinite(self.error_px) and self.error_px >= 0
                and isfinite(self.width_error_px) and self.width_error_px >= 0
                and isfinite(self.zoom) and self.zoom >= 1e-6 and self.zoom <= 1e6
                and isfinite(self.error_px/self.zoom)
                and isfinite(self.width_error_px/self.zoom)
                and self.max_window >= 1 and self.max_window <= 128
                and self.max_segments >= 1 and self.max_segments <= 100_000
                and isfinite(self.corner_cosine)
                and self.corner_cosine >= -1 and self.corner_cosine <= 1)


def _mix(a: InkVertex, b: InkVertex, t: Float64) -> InkVertex:
    return InkVertex(a.x+(b.x-a.x)*t, a.y+(b.y-a.y)*t,
                     a.width+(b.width-a.width)*t)


@fieldwise_init
struct InkCurveSpan(ImplicitlyCopyable):
    var kind: CurveKind
    var first: Int
    var last: Int
    var p0: InkVertex
    var p1: InkVertex
    var p2: InkVertex
    var p3: InkVertex
    var geometry_bound: Float64
    var width_bound: Float64

    def at(self, t: Float64) -> InkVertex:
        if t <= 0:
            return self.p0
        if t >= 1:
            return self.p3
        if self.kind != CurveKind.CUBIC:
            return _mix(self.p0, self.p3, t)
        return _mix(_mix(_mix(self.p0, self.p1, t), _mix(self.p1, self.p2, t), t),
                    _mix(_mix(self.p1, self.p2, t), _mix(self.p2, self.p3, t), t), t)

    def derivative(self, t: Float64) -> InkVertex:
        var a = InkVertex(3*(self.p1.x-self.p0.x), 3*(self.p1.y-self.p0.y), 3*(self.p1.width-self.p0.width))
        var b = InkVertex(3*(self.p2.x-self.p1.x), 3*(self.p2.y-self.p1.y), 3*(self.p2.width-self.p1.width))
        var c = InkVertex(3*(self.p3.x-self.p2.x), 3*(self.p3.y-self.p2.y), 3*(self.p3.width-self.p2.width))
        return _mix(_mix(a, b, t), _mix(b, c, t), t)


struct CurvedInk(Movable):
    var spans: List[InkCurveSpan]
    var source_count: Int
    var mandatory_count: Int
    var candidate_tests: Int
    var point_visits: Int
    var max_candidate_span: Int
    var max_geometry_error: Float64
    var max_width_error: Float64
    var uniform_width: Bool
    var error_px: Float64
    var width_error_px: Float64
    var fit_zoom: Float64

    def __init__(out self):
        self.spans = List[InkCurveSpan]()
        self.source_count = 0
        self.mandatory_count = 0
        self.candidate_tests = 0
        self.point_visits = 0
        self.max_candidate_span = 0
        self.max_geometry_error = 0
        self.max_width_error = 0
        self.uniform_width = True
        self.error_px = 0
        self.width_error_px = 0
        self.fit_zoom = 1

    def valid_at_zoom(self, zoom: Float64) -> Bool:
        return (isfinite(zoom) and zoom>0
                and self.max_geometry_error*zoom <= self.error_px
                and self.max_width_error*zoom <= self.width_error_px)

    def control_count(self) -> Int:
        var count = Int(self.source_count != 0)
        for span in self.spans:
            if span.kind == CurveKind.CUBIC:
                count += 3
            elif span.kind == CurveKind.LINE:
                count += 1
        return count

    def retained_bytes(self) -> Int:
        return self.spans.capacity()*size_of[InkCurveSpan]()


def _line(a: InkVertex, b: InkVertex, first: Int, last: Int) -> InkCurveSpan:
    var kind = CurveKind.LINE
    if first == last:
        kind = CurveKind.DOT
    return InkCurveSpan(kind, first, last, a, _mix(a,b,1.0/3), _mix(a,b,2.0/3), b, 0, 0)


def _distance(a: InkVertex, b: InkVertex) -> Float64:
    var dx = b.x-a.x
    var dy = b.y-a.y
    return sqrt(dx*dx+dy*dy)


def _mandatory(a: InkVertex, b: InkVertex, c: InkVertex, cosine: Float64) -> Bool:
    var l0 = _distance(a,b)
    var l1 = _distance(b,c)
    if l0 <= 1e-12 or l1 <= 1e-12:
        return True
    var dot = ((b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y))/(l0*l1)
    var before = b.width-a.width
    var after = c.width-b.width
    return (dot <= 0 or dot <= cosine
            or (before > 0 and after <= 0) or (before < 0 and after >= 0)
            or (before == 0 and after != 0))


@fieldwise_init
struct _Trial(ImplicitlyCopyable):
    var fits: Bool
    var span: InkCurveSpan
    var visits: Int


def _try_span(points: List[InkVertex], first: Int, last: Int,
              mut times: List[Float64], options: InkCurveOptions,
              allow_cubic: Bool = True) -> _Trial:
    var a = points[first]
    var b = points[last]
    var trial = _Trial(True, _line(a,b,first,last), 0)
    if last-first == 1:
        return trial
    var count = last-first
    times[0] = 0
    var scale = max(max(abs(a.x),abs(a.y)), a.width)
    var min_x = a.x
    var max_x = a.x
    var min_y = a.y
    var max_y = a.y
    for i in range(1,count+1):
        var p = points[first+i]
        times[i] = times[i-1]+_distance(points[first+i-1],p)
        scale = max(scale,max(max(abs(p.x),abs(p.y)),p.width))
        min_x = min(min_x,p.x)
        max_x = max(max_x,p.x)
        min_y = min(min_y,p.y)
        max_y = max(max_y,p.y)
        trial.visits += 1
    var length = times[count]
    var margin = 1e-12*(1+scale+length)
    var geometry_limit = options.error_px/options.zoom
    var width_limit = options.width_error_px/options.zoom
    if length <= 1e-12 or margin > min(geometry_limit,width_limit):
        trial.fits = False
        return trial
    var line_fits = True
    for i in range(1,count):
        times[i] /= length
        var value = _mix(a,b,times[i])
        var p = points[first+i]
        trial.span.geometry_bound = max(trial.span.geometry_bound,_distance(value,p)+margin)
        trial.span.width_bound = max(trial.span.width_bound,abs(value.width-p.width)+margin)
        trial.visits += 1
        line_fits = line_fits and trial.span.geometry_bound <= geometry_limit and trial.span.width_bound <= width_limit
    times[count] = 1
    var l0 = _distance(a,points[first+1])
    var l1 = _distance(b,points[last-1])
    if l0 <= 1e-12 or l1 <= 1e-12:
        trial.fits = False
        return trial
    var tx0 = (points[first+1].x-a.x)/l0
    var ty0 = (points[first+1].y-a.y)/l0
    var tx1 = (points[last-1].x-b.x)/l1
    var ty1 = (points[last-1].y-b.y)/l1
    line_fits = (line_fits and (b.x-a.x)*tx0+(b.y-a.y)*ty0 >= 0
                  and (a.x-b.x)*tx1+(a.y-b.y)*ty1 >= 0)
    if line_fits:
        return trial
    trial.fits = False
    if count < 4 or not allow_cubic:
        return trial
    var aa: Float64 = 0
    var bb: Float64 = 0
    var cross: Float64 = 0
    var ra: Float64 = 0
    var rb: Float64 = 0
    var wa: Float64 = 0
    var wb: Float64 = 0
    for i in range(1,count):
        var t = times[i]
        var s = 1-t
        var b0 = s*s*s
        var b1 = 3*s*s*t
        var b2 = 3*s*t*t
        var b3 = t*t*t
        var p = points[first+i]
        var rx = p.x-a.x*(b0+b1)-b.x*(b2+b3)
        var ry = p.y-a.y*(b0+b1)-b.y*(b2+b3)
        aa += b1*b1
        bb += b2*b2
        cross += b1*b2
        ra += b1*(tx0*rx+ty0*ry)
        rb += b2*(tx1*rx+ty1*ry)
        var rw = p.width-b0*a.width-b3*b.width
        wa += b1*rw
        wb += b2*rw
        trial.visits += 1
    var ab = cross*(tx0*tx1+ty0*ty1)
    var determinant = aa*bb-ab*ab
    var width_determinant = aa*bb-cross*cross
    if determinant <= 1e-15 or width_determinant <= 1e-15:
        return trial
    var alpha = (ra*bb-rb*ab)/determinant
    var beta = (rb*aa-ra*ab)/determinant
    if alpha <= 1e-12 or beta <= 1e-12 or alpha > 2*length or beta > 2*length:
        return trial
    var w1 = (wa*bb-wb*cross)/width_determinant
    var w2 = (wb*aa-wa*cross)/width_determinant
    if a.width <= b.width:
        w1 = max(a.width,min(b.width,w1))
        w2 = max(w1,min(b.width,w2))
    else:
        w1 = min(a.width,max(b.width,w1))
        w2 = min(w1,max(b.width,w2))
    trial.span = InkCurveSpan(CurveKind.CUBIC,first,last,a,
        InkVertex(a.x+alpha*tx0,a.y+alpha*ty0,w1),
        InkVertex(b.x+beta*tx1,b.y+beta*ty1,w2),b,0,0)
    # Convex-hull constraints prohibit axis-aligned bbox overshoot and travel
    # beyond either endpoint's source tangent plane, including sharp joins.
    for control in range(4):
        var p = trial.span.p0
        if control == 1:
            p = trial.span.p1
        elif control == 2:
            p = trial.span.p2
        elif control == 3:
            p = trial.span.p3
        if (p.x < min_x or p.x > max_x or p.y < min_y or p.y > max_y
                or (p.x-a.x)*tx0+(p.y-a.y)*ty0 < 0
                or (p.x-b.x)*tx1+(p.y-b.y)*ty1 < 0):
            return trial
    # Restrict C(t) to each source interval; subtract its degree-elevated
    # source line. The four difference controls bound the complete interval.
    for i in range(count):
        var t0 = times[i]
        var t1 = times[i+1]
        var dt = (t1-t0)/3
        var q0 = trial.span.at(t0)
        var q3 = trial.span.at(t1)
        var d0 = trial.span.derivative(t0)
        var d1 = trial.span.derivative(t1)
        var q1 = InkVertex(q0.x+dt*d0.x,q0.y+dt*d0.y,q0.width+dt*d0.width)
        var q2 = InkVertex(q3.x-dt*d1.x,q3.y-dt*d1.y,q3.width-dt*d1.width)
        var p0 = points[first+i]
        var p3 = points[first+i+1]
        for control in range(4):
            var q = q0
            if control == 1:
                q = q1
            elif control == 2:
                q = q2
            elif control == 3:
                q = q3
            var p = _mix(p0,p3,Float64(control)/3)
            trial.span.geometry_bound = max(trial.span.geometry_bound,_distance(q,p)+margin)
            trial.span.width_bound = max(trial.span.width_bound,abs(q.width-p.width)+margin)
        trial.visits += 1
        if trial.span.geometry_bound > geometry_limit or trial.span.width_bound > width_limit:
            return trial
    trial.fits = True
    return trial


def fit_ink_curves(points: List[InkVertex], anchors: List[Int],
                   options: InkCurveOptions = InkCurveOptions()) raises -> CurvedInk:
    """Derived spans, capped work; errors are screen pixels at options.zoom.

    Farthest candidate, then halve until certified; no recursive subdivision.
    <=10*N*max_window source visits, <=8*N candidate tests, O(N) anchor mask
    plus <=max_segments output spans and <=129 temporary knot parameters.
    Source input is capped at one million vertices. Failure returns no result.
    No topology proof: preserve crossing landmarks with explicit anchors, or
    use lossless raw lines when separations smaller than tolerance matter.
    """
    if not options.valid() or len(points) > 1_000_000:
        raise Error("Invalid curve options or source size")
    var result = CurvedInk()
    result.source_count = len(points)
    result.error_px = options.error_px
    result.width_error_px = options.width_error_px
    result.fit_zoom = options.zoom
    var mandatory = List[Bool](length=len(points),fill=False)
    var previous = -1
    for anchor in anchors:
        if anchor < 0 or anchor >= len(points) or anchor <= previous:
            raise Error("Curve anchors must be sorted unique indices")
        mandatory[anchor] = True
        previous = anchor
    for i in range(len(points)):
        var p = points[i]
        if (not isfinite(p.x) or not isfinite(p.y) or not isfinite(p.width)
                or abs(p.x)>1e12 or abs(p.y)>1e12 or p.width<0 or p.width>1e6):
            raise Error("Invalid curve source vertex")
        result.uniform_width = result.uniform_width and p.width == points[0].width
        if i == 0 or i == len(points)-1:
            mandatory[i] = True
        elif _mandatory(points[i-1],p,points[i+1],options.corner_cosine):
            mandatory[i] = True
        if mandatory[i]:
            result.mandatory_count += 1
    if len(points) == 0:
        return result^
    if len(points) == 1:
        result.spans.append(_line(points[0],points[0],0,0))
        return result^
    if options.error_px == 0 and options.width_error_px == 0:
        # Exact retention needs no speculative fitting or knot work.
        if len(points)-1 > options.max_segments:
            raise Error("Curve segment bound exceeded")
        for i in range(len(points)-1):
            result.spans.append(_line(points[i],points[i+1],i,i+1))
        result.max_candidate_span = 1
        return result^
    var times = List[Float64](length=options.max_window+1,fill=0)
    var first = 0
    while first < len(points)-1:
        if len(result.spans) == options.max_segments:
            raise Error("Curve segment bound exceeded")
        var last = min(len(points)-1,first+options.max_window)
        for i in range(first+1,last+1):
            if mandatory[i]:
                last = i
                break
        while True:
            result.candidate_tests += 1
            result.max_candidate_span = max(result.max_candidate_span,last-first)
            var trial = _try_span(points,first,last,times,options)
            result.point_visits += trial.visits
            if trial.fits:
                # Two certified lines use fewer editable controls than one
                # cubic. A bounded lookahead avoids curving a near-flat span.
                if trial.span.kind == CurveKind.CUBIC:
                    var middle = first+(last-first)//2
                    var left = _try_span(points,first,middle,times,options,False)
                    var right = _try_span(points,middle,last,times,options,False)
                    result.candidate_tests += 2
                    result.point_visits += left.visits+right.visits
                    if left.fits and right.fits:
                        if len(result.spans)+2 > options.max_segments:
                            raise Error("Curve segment bound exceeded")
                        result.max_geometry_error = max(result.max_geometry_error,max(left.span.geometry_bound,right.span.geometry_bound))
                        result.max_width_error = max(result.max_width_error,max(left.span.width_bound,right.span.width_bound))
                        result.spans.append(left.span)
                        result.spans.append(right.span)
                        break
                result.max_geometry_error = max(result.max_geometry_error,trial.span.geometry_bound)
                result.max_width_error = max(result.max_width_error,trial.span.width_bound)
                result.spans.append(trial.span)
                break
            last = first+max(1,(last-first)//2)
        first = last
    return result^


def curve_svg_ink(curved: CurvedInk, color: UInt32,
                  max_bytes: Int = SVG_INK_MAX_BYTES) raises -> String:
    """Native editable C/L SVG for uniform width only; no numeric rounding.

    Editing controls invalidates the stored certificates. Variable-width
    expansion is deliberately rejected: original pressure
    vertices still own its preview shape. Tolerance must be re-evaluated when
    zoom increases. This fragment has round caps/joins and retains RGBA.
    """
    if not curved.uniform_width or len(curved.spans) == 0:
        raise Error("Cubic SVG requires nonempty uniform-width ink")
    var writer = SvgInkWriter(max_bytes)
    var p = curved.spans[0].p0
    writer.write(String('<path fill="none" stroke="rgb(',color>>24,',',(color>>16)&255,',',(color>>8)&255,
                        ')" stroke-width="',p.width,'" stroke-linecap="round" stroke-linejoin="round"'))
    if (color&255) != 255:
        writer.write(String(' opacity="',Float64(color&255)/255,'"'))
    writer.write(String(' d="M',p.x,' ',p.y))
    for span in curved.spans:
        if span.kind == CurveKind.CUBIC:
            writer.write(String('C',span.p1.x,' ',span.p1.y,' ',span.p2.x,' ',span.p2.y,' ',span.p3.x,' ',span.p3.y))
        elif span.kind == CurveKind.LINE:
            writer.write(String('L',span.p3.x,' ',span.p3.y))
        else:
            writer.write('l0 0')
    writer.write('"/>\n')
    return writer.take()
