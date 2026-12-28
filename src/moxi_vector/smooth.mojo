"""Optional non-destructive, capped conversion from dense ink to author knots.

A competing free-control least-squares fit; uses existing curve evaluation,
Bezier author storage and its serialization. Each accepted span is certified
continuously against the original polyline in both directions. The source must
remain immutable while a cursor runs. No topology certificate is implied.
"""
from std.collections import List
from std.math import isfinite, sqrt
from std.sys import size_of
from moxi_vector.ink import InkVertex
from moxi_vector.curve import InkCurveSpan, CurveKind, _line, _distance, _mix
from moxi_vector.bezier import BezierPath, BezierKnot, BezierKind

comptime SMOOTH_MAX_POINTS = 600000
comptime SMOOTH_MAX_KNOTS = 4096
comptime SMOOTH_MAX_WINDOW = 4096
comptime SMOOTH_MAX_WORK = 32000000
comptime SMOOTH_MAX_BURST = 4096
comptime FEATURE_PROBE = 16


@fieldwise_init
struct WidthMode(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime UNIFORM_ONLY = Self(0)
    comptime CENTERLINE_ONLY = Self(1)


@fieldwise_init
struct SmoothState(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime RUNNING = Self(0)
    comptime COMPLETE = Self(1)
    comptime REJECTED = Self(2)
    comptime CANCELLED = Self(3)
    comptime TAKEN = Self(4)


@fieldwise_init
struct SmoothReject(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime SOURCE_CHANGED = Self(1)
    comptime INVALID_POINT = Self(2)
    comptime VARIABLE_WIDTH = Self(3)
    comptime DEGENERATE = Self(4)
    comptime WORK_LIMIT = Self(5)
    comptime KNOT_LIMIT = Self(6)
    comptime NOT_USEFUL = Self(7)
    comptime NUMERIC = Self(8)


struct SmoothOptions(ImplicitlyCopyable):
    var error_px: Float64
    var zoom: Float64
    var max_points: Int
    var max_knots: Int
    var max_window: Int
    var max_total_work: Int
    var min_reduction: Int
    var width_mode: WidthMode
    var centerline_width: Float64

    def __init__(out self, error_px: Float64 = .5, zoom: Float64 = 1,
                 max_points: Int = SMOOTH_MAX_POINTS, max_knots: Int = SMOOTH_MAX_KNOTS,
                 max_window: Int = 2048, max_total_work: Int = 16000000,
                 min_reduction: Int = 4, width_mode: WidthMode = WidthMode.UNIFORM_ONLY,
                 centerline_width: Float64 = 1):
        self.error_px = error_px
        self.zoom = zoom
        self.max_points = max_points
        self.max_knots = max_knots
        self.max_window = max_window
        self.max_total_work = max_total_work
        self.min_reduction = min_reduction
        self.width_mode = width_mode
        self.centerline_width = centerline_width

    def valid(self) -> Bool:
        return (isfinite(self.error_px) and 1e-6<=self.error_px<=4096
                and isfinite(self.zoom) and 1e-6<=self.zoom<=1e6
                and 2<=self.max_points<=SMOOTH_MAX_POINTS
                and 2<=self.max_knots<=SMOOTH_MAX_KNOTS
                and 2<=self.max_window<=SMOOTH_MAX_WINDOW
                and 1<=self.max_total_work<=SMOOTH_MAX_WORK
                and 1<=self.min_reduction<=1024
                and (self.width_mode == WidthMode.UNIFORM_ONLY or self.width_mode == WidthMode.CENTERLINE_ONLY)
                and isfinite(self.centerline_width) and 0.0<=self.centerline_width<=1e6)


@fieldwise_init
struct SmoothedStroke(Movable):
    var path: BezierPath
    var source_indices: List[Int]
    var width: Float64
    var pressure_discarded: Bool
    var geometry_bound: Float64
    var error_px: Float64
    var fit_zoom: Float64
    var source_count: Int
    var work_total: Int
    var candidate_tests: Int
    var cubic_count: Int
    var mandatory_count: Int
    var _fit_path_revision: UInt64
    var _fit_path_owner: Int

    def valid_at_zoom(self, zoom: Float64) -> Bool:
        return (self.path.revision == self._fit_path_revision
                and Int(self.path._knots.unsafe_ptr()) == self._fit_path_owner
                and isfinite(zoom) and zoom>0 and self.geometry_bound*zoom<=self.error_px)

    def retained_bytes(self) -> Int:
        return (self.path._knots.capacity()*size_of[BezierKnot]()
                + self.source_indices.capacity()*size_of[Int]())


@fieldwise_init
struct _Phase(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime VALIDATE = Self(0)
    comptime START = Self(1)
    comptime LINE = Self(2)
    comptime LENGTH = Self(3)
    comptime SOLVE = Self(4)
    comptime CERTIFY = Self(5)


def _stable_corner(points: List[InkVertex], i: Int, min_extent: Float64) -> Bool:
    # Keep an actual sharp sample only when both local directions agree with
    # longer secants. Tiny alternating stylus jitter therefore is not forced
    # to become a handle. Caller-provided anchors remain exact unconditionally.
    var a = points[i-1]
    var b = points[i]
    var c = points[i+1]
    var x0 = b.x-a.x
    var y0 = b.y-a.y
    var x1 = c.x-b.x
    var y1 = c.y-b.y
    var l0 = sqrt(x0*x0+y0*y0)
    var l1 = sqrt(x1*x1+y1*y1)
    if l0<=1e-12 or l1<=1e-12 or (x0*x1+y0*y1)>.8660254037844386*l0*l1:
        return False
    a = points[max(0,i-FEATURE_PROBE)]
    c = points[min(len(points)-1,i+FEATURE_PROBE)]
    var sx0 = b.x-a.x
    var sy0 = b.y-a.y
    var sx1 = c.x-b.x
    var sy1 = c.y-b.y
    var sl0 = sqrt(sx0*sx0+sy0*sy0)
    var sl1 = sqrt(sx1*sx1+sy1*sy1)
    # A truncated probe beside a stroke endpoint must have visible extent;
    # otherwise its one noisy final sample becomes a false hard corner.
    var left_extent = i>=FEATURE_PROBE or sl0>min_extent
    var right_extent = i+FEATURE_PROBE<len(points) or sl1>min_extent
    return (sl0>1e-12 and sl1>1e-12 and left_extent and right_extent
            and x0*sx0+y0*sy0>=.985*l0*sl0
            and x1*sx1+y1*sy1>=.985*l1*sl1)


def _xy(point: InkVertex) -> InkVertex:
    return InkVertex(point.x,point.y,0)


struct SmoothCursor(Movable):
    var state: SmoothState
    var rejection: SmoothReject
    var work_last: Int
    var work_total: Int
    var candidate_tests: Int
    var point_visits: Int
    var mandatory_count: Int
    var geometry_bound: Float64
    var _options: SmoothOptions
    var _revision: UInt64
    var _owner: Int
    var _count: Int
    var _anchors: List[Int]
    var _mandatory: List[Bool]
    var _indices: List[Int]
    var _times: List[Float64]
    var _path: BezierPath
    var _phase: _Phase
    var _index: Int
    var _anchor_next: Int
    var _first: Int
    var _last: Int
    var _search: Int
    var _width: Float64
    var _pressure: Bool
    var _moved: Bool
    var _limit: Float64
    var _margin: Float64
    var _error: Float64
    var _last_bound: Float64
    var _length: Float64
    var _scale: Float64
    var _box_x0: Float64
    var _box_y0: Float64
    var _box_x1: Float64
    var _box_y1: Float64
    var _previous_t: Float64
    var _aa: Float64
    var _ab: Float64
    var _bb: Float64
    var _r1x: Float64
    var _r1y: Float64
    var _r2x: Float64
    var _r2y: Float64
    var _span: InkCurveSpan

    def __init__(out self, points: List[InkVertex], anchors: List[Int],
                 options: SmoothOptions = SmoothOptions(), revision: UInt64 = 0) raises:
        if (not options.valid() or not 2<=len(points)<=options.max_points
                or len(anchors)>options.max_knots):
            raise Error("Invalid smoothing options or input cap")
        self.state = SmoothState.RUNNING
        self.rejection = SmoothReject.NONE
        self.work_last = 0
        self.work_total = 0
        self.candidate_tests = 0
        self.point_visits = 0
        self.mandatory_count = 0
        self.geometry_bound = 0
        self._options = options
        self._revision = revision
        self._owner = Int(points.unsafe_ptr())
        self._count = len(points)
        self._anchors = List[Int]()
        self._anchors.reserve(len(anchors))
        var previous = -1
        for anchor in anchors:
            if anchor<=previous or anchor>=len(points):
                raise Error("Smoothing anchors must be sorted unique source indices")
            self._anchors.append(anchor)
            previous = anchor
        self._mandatory = List[Bool]()
        self._mandatory.reserve(len(points))
        self._indices = List[Int]()
        self._indices.reserve(options.max_knots)
        self._times = List[Float64](length=options.max_window+1,fill=0)
        self._path = BezierPath(options.max_knots)
        self._path._knots.reserve(options.max_knots)
        self._phase = _Phase.VALIDATE
        self._index = 0
        self._anchor_next = 0
        self._first = 0
        self._last = 0
        self._search = 0
        self._width = points[0].width if options.width_mode == WidthMode.UNIFORM_ONLY else options.centerline_width
        self._pressure = False
        self._moved = False
        self._limit = options.error_px/options.zoom
        self._margin = 0
        self._error = 0
        self._last_bound = 0
        self._length = 0
        self._scale = 0
        self._box_x0 = 0
        self._box_y0 = 0
        self._box_x1 = 0
        self._box_y1 = 0
        self._previous_t = 0
        self._aa = 0
        self._ab = 0
        self._bb = 0
        self._r1x = 0
        self._r1y = 0
        self._r2x = 0
        self._r2y = 0
        self._span = _line(InkVertex(0,0,0),InkVertex(0,0,0),0,0)

    def retained_bytes(self) -> Int:
        return (self._anchors.capacity()*size_of[Int]()+self._mandatory.capacity()
                + self._indices.capacity()*size_of[Int]()+self._times.capacity()*size_of[Float64]()
                + self._path._knots.capacity()*size_of[BezierKnot]()+size_of[Self]())

    def cancel(mut self):
        if self.state == SmoothState.RUNNING:
            self.state = SmoothState.CANCELLED

    def _reject(mut self, why: SmoothReject):
        self.rejection = why
        self.state = SmoothState.REJECTED

    def _retry(mut self):
        self._last = self._first+max(1,(self._last-self._first)//2)
        self._phase = _Phase.START
        self._search = self._last

    def _accept(mut self) raises:
        var b = self._span.p3
        var merged = False
        if (self._span.kind == CurveKind.LINE and self._path.count()>=2
                and not self._mandatory[self._first]):
            var a = self._path._knots[self._path.count()-2]
            var mid = self._path._knots[self._path.count()-1]
            var dx = mid.x-a.x
            var dy = mid.y-a.y
            var ex = b.x-mid.x
            var ey = b.y-mid.y
            if (a.outgoing == BezierKind.LINE and dx*ey-dy*ex == 0
                    and dx*ex+dy*ey>=0 and self._margin<=self._limit):
                var bound = max(self._last_bound,self._error)
                if not (a.x == mid.x == b.x or a.y == mid.y == b.y):
                    # A rounded floating determinant can read zero for a very
                    # shallow bend. Bound the old two-line union against the
                    # replacement chord, then use the triangle inequality.
                    var nx = b.x-a.x
                    var ny = b.y-a.y
                    var squared = nx*nx+ny*ny
                    if squared>0:
                        var t = max(0.0,min(1.0,((mid.x-a.x)*nx+(mid.y-a.y)*ny)/squared))
                        var delta = sqrt((mid.x-a.x-t*nx)**2+(mid.y-a.y-t*ny)**2)
                        var margin = 1e-12*(1+max(max(abs(a.x),abs(a.y)),max(abs(b.x),abs(b.y)))+sqrt(squared))
                        bound += delta+margin
                    else:
                        bound = self._limit+1
                if bound<=self._limit:
                    self._path._knots[self._path.count()-1] = BezierKnot.anchor(b.x,b.y)
                    self._indices[len(self._indices)-1] = self._last
                    self._error = bound
                    merged = True
        if not merged:
            if self._path.count()>=self._options.max_knots:
                self._reject(SmoothReject.KNOT_LIMIT)
                return
            if self._span.kind == CurveKind.CUBIC:
                self._path.append_cubic(self._span.p1.x,self._span.p1.y,self._span.p2.x,
                                        self._span.p2.y,b.x,b.y)
            else:
                self._path.append_line(b.x,b.y)
            self._indices.append(self._last)
        self.geometry_bound = max(self.geometry_bound,self._error)
        self._last_bound = self._error
        self._first = self._last
        if self._first == self._count-1:
            if self._path.count()*self._options.min_reduction>self._count:
                self._reject(SmoothReject.NOT_USEFUL)
            else:
                self.state = SmoothState.COMPLETE
            return
        self._last = min(self._count-1,self._first+self._options.max_window)
        self._search = self._first+1
        self._phase = _Phase.START

    def _step(mut self, points: List[InkVertex]) raises:
        if self._phase == _Phase.VALIDATE:
            if self._index == self._count:
                if not self._moved:
                    self._reject(SmoothReject.DEGENERATE)
                    return
                self._path.append_line(points[0].x,points[0].y)
                self._indices.append(0)
                self._first = 0
                self._last = min(self._count-1,self._options.max_window)
                self._search = 1
                self._phase = _Phase.START
                return
            var i = self._index
            var p = points[i]
            self._index += 1
            self.point_visits += 1
            if (not isfinite(p.x) or not isfinite(p.y) or not isfinite(p.width)
                    or abs(p.x)>1e12 or abs(p.y)>1e12 or p.width<0 or p.width>1e6):
                self._reject(SmoothReject.INVALID_POINT)
                return
            self._pressure = self._pressure or p.width != self._width
            if self._pressure and self._options.width_mode == WidthMode.UNIFORM_ONLY:
                self._reject(SmoothReject.VARIABLE_WIDTH)
                return
            self._moved = self._moved or p.x != points[0].x or p.y != points[0].y
            var keep = i == 0 or i == self._count-1
            if self._anchor_next<len(self._anchors) and self._anchors[self._anchor_next] == i:
                keep = True
                self._anchor_next += 1
            elif i>0 and i<self._count-1:
                keep = keep or _stable_corner(points,i,self._limit)
            self._mandatory.append(keep)
            self.mandatory_count += Int(keep)
            return
        if self._phase == _Phase.START:
            if self._search<self._last:
                if self._mandatory[self._search]:
                    self._last = self._search
                self._search += 1
                return
            self.candidate_tests += 1
            var a = _xy(points[self._first])
            var b = _xy(points[self._last])
            self._span = _line(a,b,self._first,self._last)
            self._margin = 1e-12*(1+max(max(abs(a.x),abs(a.y)),max(abs(b.x),abs(b.y)))+_distance(a,b))
            self._error = 0
            self._index = self._first+1
            self._previous_t = 0
            if self._last == self._first+1:
                self._accept()
            else:
                self._phase = _Phase.LINE
            return
        if self._phase == _Phase.LINE:
            if self._index == self._last:
                self._accept()
                return
            var a = self._span.p0
            var b = self._span.p3
            var p = points[self._index]
            self._index += 1
            self.point_visits += 1
            var dx = b.x-a.x
            var dy = b.y-a.y
            var squared = dx*dx+dy*dy
            var valid = squared>1e-24
            var t: Float64 = 0
            if valid:
                t = ((p.x-a.x)*dx+(p.y-a.y)*dy)/squared
                valid = self._previous_t<=t<=1
            if valid:
                var error = sqrt((p.x-a.x-t*dx)**2+(p.y-a.y-t*dy)**2)+self._margin
                self._error = max(self._error,error)
                self._previous_t = t
                valid = error<=self._limit
            if not valid:
                self._index = self._first+1
                self._times[0] = 0
                self._length = 0
                self._scale = max(abs(a.x),abs(a.y))
                self._box_x0 = a.x
                self._box_y0 = a.y
                self._box_x1 = a.x
                self._box_y1 = a.y
                self._phase = _Phase.LENGTH
            return
        if self._phase == _Phase.LENGTH:
            if self._index>self._last:
                self._margin = 1e-12*(1+self._scale+self._length)
                if self._length<=1e-12 or self._margin>self._limit:
                    self._retry()
                    return
                self._aa = 0
                self._ab = 0
                self._bb = 0
                self._r1x = 0
                self._r1y = 0
                self._r2x = 0
                self._r2y = 0
                self._index = self._first+1
                self._phase = _Phase.SOLVE
                return
            var i = self._index
            self._index += 1
            self.point_visits += 1
            var p = points[i]
            self._length += _distance(points[i-1],p)
            self._times[i-self._first] = self._length
            self._scale = max(self._scale,max(abs(p.x),abs(p.y)))
            self._box_x0 = min(self._box_x0,p.x)
            self._box_y0 = min(self._box_y0,p.y)
            self._box_x1 = max(self._box_x1,p.x)
            self._box_y1 = max(self._box_y1,p.y)
            return
        if self._phase == _Phase.SOLVE:
            if self._index == self._last:
                var determinant = self._aa*self._bb-self._ab*self._ab
                if determinant<=1e-15:
                    self._retry()
                    return
                var a = self._span.p0
                var b = self._span.p3
                var c1x = a.x+(self._r1x*self._bb-self._r2x*self._ab)/determinant
                var c1y = a.y+(self._r1y*self._bb-self._r2y*self._ab)/determinant
                var c2x = a.x+(self._r2x*self._aa-self._r1x*self._ab)/determinant
                var c2y = a.y+(self._r2y*self._aa-self._r1y*self._ab)/determinant
                c1x = max(self._box_x0,min(self._box_x1,c1x))
                c1y = max(self._box_y0,min(self._box_y1,c1y))
                c2x = max(self._box_x0,min(self._box_x1,c2x))
                c2y = max(self._box_y0,min(self._box_y1,c2y))
                self._span = InkCurveSpan(CurveKind.CUBIC,self._first,self._last,a,
                    InkVertex(c1x,c1y,0),InkVertex(c2x,c2y,0),b,0,0)
                # Use a longer secant at ordinary joins: a single noisy source
                # edge must not force a microscopic reversal into the result.
                # Exact interior landmarks/corners keep their local guards.
                var first_probe = min(self._last,self._first+FEATURE_PROBE)
                var last_probe = max(self._first,self._last-FEATURE_PROBE)
                if self._first>0 and self._mandatory[self._first]:
                    first_probe = self._first+1
                if self._last<self._count-1 and self._mandatory[self._last]:
                    last_probe = self._last-1
                var ta = points[first_probe]
                var tb = points[last_probe]
                var valid = True
                for control in range(4):
                    var p = a
                    if control == 1:
                        p = self._span.p1
                    elif control == 2:
                        p = self._span.p2
                    elif control == 3:
                        p = b
                    valid = valid and ((p.x-a.x)*(ta.x-a.x)+(p.y-a.y)*(ta.y-a.y)>=0
                        and (p.x-b.x)*(tb.x-b.x)+(p.y-b.y)*(tb.y-b.y)>=0)
                if not valid:
                    self._retry()
                    return
                self._index = self._first
                self._error = 0
                self._phase = _Phase.CERTIFY
                return
            var i = self._index
            self._index += 1
            self.point_visits += 1
            var t = self._times[i-self._first]/self._length
            var s = 1-t
            var b1 = 3*s*s*t
            var b2 = 3*s*t*t
            var b3 = t*t*t
            var a = self._span.p0
            var end = self._span.p3
            var rx = points[i].x-a.x-b3*(end.x-a.x)
            var ry = points[i].y-a.y-b3*(end.y-a.y)
            self._aa += b1*b1
            self._ab += b1*b2
            self._bb += b2*b2
            self._r1x += b1*rx
            self._r1y += b1*ry
            self._r2x += b2*rx
            self._r2y += b2*ry
            return
        if self._index == self._last:
            self._accept()
            return
        var i = self._index
        self._index += 1
        self.point_visits += 1
        var t0 = self._times[i-self._first]/self._length
        var t1 = self._times[i-self._first+1]/self._length
        var dt = (t1-t0)/3
        var q0 = self._span.at(t0)
        var q3 = self._span.at(t1)
        var d0 = self._span.derivative(t0)
        var d1 = self._span.derivative(t1)
        var q1 = InkVertex(q0.x+dt*d0.x,q0.y+dt*d0.y,0)
        var q2 = InkVertex(q3.x-dt*d1.x,q3.y-dt*d1.y,0)
        var p0 = _xy(points[i])
        var p3 = _xy(points[i+1])
        for control in range(4):
            var q = q0
            if control == 1:
                q = q1
            elif control == 2:
                q = q2
            elif control == 3:
                q = q3
            var p = _mix(p0,p3,Float64(control)/3)
            self._error = max(self._error,_distance(q,p)+self._margin)
        if self._error>self._limit:
            self._retry()

    def advance(mut self, points: List[InkVertex], revision: UInt64 = 0,
                max_work: Int = 512) -> Bool:
        """One unit does one sample, interval, or constant-sized transition.

        Nonthrowing; inspect state/rejection on terminal. Input geometry must
        remain immutable; revision/count/owner changes reject the staged result.
        """
        self.work_last = 0
        if self.state == SmoothState.TAKEN:
            return True
        if (len(points) != self._count or Int(points.unsafe_ptr()) != self._owner
                or revision != self._revision):
            self._reject(SmoothReject.SOURCE_CHANGED)
        var budget = max(0,min(SMOOTH_MAX_BURST,max_work))
        while self.state == SmoothState.RUNNING and self.work_last<budget:
            if self.work_total>=self._options.max_total_work:
                self._reject(SmoothReject.WORK_LIMIT)
                break
            self.work_last += 1
            self.work_total += 1
            try:
                self._step(points)
            except:
                self._reject(SmoothReject.NUMERIC)
        return self.state != SmoothState.RUNNING

    def take(mut self) raises -> SmoothedStroke:
        """Publish a compact copy of <=4096 knots; source remains untouched.

        Advance uses a reserved staging capacity to avoid hot-loop growth.
        This bounded final allocation prevents every tiny result retaining
        that worst-case capacity. Destroy the cursor to release its scratch.
        """
        if self.state != SmoothState.COMPLETE:
            raise Error("Smoothing did not complete")
        self.state = SmoothState.TAKEN
        var cubics = 0
        var path = BezierPath(self._options.max_knots)
        path._knots.reserve(self._path.count())
        for knot in self._path._knots:
            cubics += Int(knot.outgoing == BezierKind.CUBIC)
            path._knots.append(knot)
        path.revision = self._path.revision
        self._path = BezierPath(2)
        var indices = List[Int](capacity=len(self._indices))
        for index in self._indices:
            indices.append(index)
        self._indices = List[Int]()
        var path_revision = path.revision
        var path_owner = Int(path._knots.unsafe_ptr())
        return SmoothedStroke(path^,indices^,self._width,self._pressure,
            self.geometry_bound,self._options.error_px,self._options.zoom,self._count,
            self.work_total,self.candidate_tests,cubics,self.mandatory_count,path_revision,path_owner)
