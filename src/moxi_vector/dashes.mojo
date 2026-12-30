"""Measure a single guide once and expand a dash pattern in paint order."""
from std.math import sqrt
from .bezier import BezierKind, BezierPath, BezierFlattenCursor, BezierSegment
from .guide import Direction, GUIDE_POINTS, PathMeasure
from .ink import InkVertex
from .outline import OUTLINE_POINTS, stroke_outline
from .parallel import JoinStyle
from .curve_mix import PAIR_LIMIT
from .stroke_style import CapStyle, StrokeStyle, expand_uniform, _box
from .studio import MAX_PATH_KNOTS

comptime DASH_LIMIT = 256


comptime DASH_LENGTHS = 8


struct DashPattern(ImplicitlyCopyable):
    """Store an odd SVG list once. Its second pass swaps ink and space."""
    var lengths: SIMD[DType.float64,DASH_LENGTHS]
    var count: Int
    var phase: Float64  # Fraction of the complete cycle already consumed.
    var fit: Bool

    def __init__(out self, dash: Float64, gap: Float64, phase: Float64, fit: Bool):
        self.lengths = 0
        self.lengths[0] = dash
        self.lengths[1] = gap
        self.count = 2
        self.phase = phase
        self.fit = fit

    def pairs(self) -> Int:
        return self.count if self.count%2 else self.count//2

    def period(self) -> Float64:
        var total = Float64(0)
        for i in range(self.count):
            total += self.lengths[i]
        return total*2 if self.count%2 else total

    def spaced(self) -> Bool:
        for i in range(self.pairs()):
            if self.lengths[(2*i+1)%self.count] > 0:
                return True
        return False

    def validate(self) raises:
        if not (1 <= self.count <= DASH_LENGTHS and 0.0 <= self.phase < 1):
            raise Error("Invalid dash settings")
        for i in range(self.count):
            var length = self.lengths[i]
            if not (length == 0 or 0.001 <= length <= 1e6):
                raise Error("Invalid dash interval")
        if not self.spaced():
            raise Error("No gaps in pattern")


@fieldwise_init
struct _Run(ImplicitlyCopyable):
    var start: Float64
    var end: Float64


def _add(mut runs: List[_Run], a: Float64, b: Float64) raises:
    if len(runs) and runs[len(runs)-1].end == a:
        runs[len(runs)-1].end = b
    else:
        if len(runs) >= DASH_LIMIT+1:
            raise Error("Use a longer period")
        runs.append(_Run(a,b))


def _interval(mut runs: List[_Run], a: Float64, b: Float64, pattern: DashPattern) raises:
    var period = pattern.period()
    var cycles = (b-a)/period
    if cycles > DASH_LIMIT+1:
        raise Error("Too many dashes")
    # Fit whole cycles, centering the FIRST mark at both ends. Adjacent
    # polygon sides share that mark even when their scales differ.
    var n = max(1,Int(cycles+0.5)) if pattern.fit else Int(cycles)+1
    var spacing = (b-a)/Float64(n) if pattern.fit else period
    var scale = spacing/period
    var shift = pattern.lengths[0]*0.5 if pattern.fit else period*pattern.phase
    var epsilon = 4e-15*(b+spacing)
    for i in range(n+1):
        var origin = a+Float64(i)*spacing
        var offset = -shift
        for j in range(pattern.pairs()):
            var start = origin+offset*scale
            offset += pattern.lengths[(2*j)%pattern.count]
            var end = origin+offset*scale
            offset += pattern.lengths[(2*j+1)%pattern.count]
            if start > b+epsilon:
                return
            if end < a-epsilon:
                continue
            # Exact contacts can land a few ulps either side of a knot.
            # Do not feed the fitter a microscopic line or cut a zero gap.
            start = a if start <= a+epsilon else b if start >= b-epsilon else start
            end = b if end >= b-epsilon else a if end <= a+epsilon else end
            if len(runs) and abs(runs[len(runs)-1].end-start) <= epsilon:
                start = runs[len(runs)-1].end
            _add(runs,start,max(start,end))


def _trace(guide: PathMeasure, span: _Run, width: Float64,
           mut cursor: Int, mut points: List[InkVertex]) raises:
    if not len(points):
        var p = guide.at(span.start)
        points.append(InkVertex(p.x,p.y,width))
    if span.start == span.end:
        return
    while cursor < len(guide._samples):
        var p = guide._samples[cursor]
        if p.distance >= span.end:
            break
        cursor += 1
        if p.distance <= span.start+1e-6 or p.distance >= span.end-1e-6:
            continue
        if len(points) >= OUTLINE_POINTS-1:
            raise Error("Use a shorter dash")
        points.append(InkVertex(p.x,p.y,width))
    var q = guide.at(span.end)
    points.append(InkVertex(q.x,q.y,width))


@fieldwise_init
struct _Axis(ImplicitlyCopyable):
    var distance: Float64
    var along: Direction


def _tangent(s: BezierSegment, end: Bool) -> Direction:
    var a = s.p3 if end else s.p0
    var b = s.p0 if end else s.p3
    if s.kind == BezierKind.CUBIC:
        var c = s.p2 if end else s.p1
        if c.x == a.x and c.y == a.y:
            c = s.p1 if end else s.p2
        if c.x != a.x or c.y != a.y:
            b = c
    var x = b.x-a.x
    var y = b.y-a.y
    var size = sqrt(x*x+y*y)
    if not size:
        return Direction(0,0)
    return Direction(x/size,y/size)


def _joint_axis(a: Direction, b: Direction) -> Direction:
    # A right turn gives the same square from either side. Defer a
    # refusal until a square dot actually lands on an ambiguous corner.
    if min(abs(a.x*b.y-a.y*b.x),abs(a.x*b.x+a.y*b.y)) > 1e-9:
        return Direction(0,0)
    return a


struct DashGuide(Movable):
    var measure: PathMeasure
    var polygon: Bool
    var _axes: List[_Axis]

    def __init__(out self, path: BezierPath) raises:
        if path.compound() or not 2 <= path.count() <= MAX_PATH_KNOTS:
            raise Error("Use one continuous guide")
        self.measure = PathMeasure()
        self.polygon = True
        self._axes = List[_Axis]()
        var cursor = BezierFlattenCursor(path,0.03,max_points=GUIDE_POINTS)
        var first = path._knots[0]
        self.measure.push(first.x,first.y)
        var previous = Direction(0,0)
        var index = 1
        for i in range(path.segment_count()):
            var s = path._segment(i)
            self.polygon = self.polygon and s.kind == BezierKind.LINE
            var start = self.measure.length
            while True:
                _ = cursor.advance(path,stop_at_knot=True)
                while index < cursor.point_count():
                    var p = cursor._points[index]
                    self.measure.push(p.x,p.y)
                    index += 1
                if not len(cursor._stack):
                    break
            if self.measure.length == start:
                continue
            var axis = _tangent(s,False)
            self._axes.append(_Axis(start,_joint_axis(previous,axis) if start else axis))
            previous = _tangent(s,True)
        if not len(self._axes):
            raise Error("Guide has no length")
        self.measure.closed = path.closed
        if path.closed:
            previous = _joint_axis(previous,self._axes[0].along)
            self._axes[0].along = previous
        self._axes.append(_Axis(self.measure.length,previous))

    def _square_dot(self, distance: Float64, width: Float64) raises -> BezierPath:
        ref guide = self.measure
        var lo = 0
        var hi = len(self._axes)-1
        while hi-lo > 1:
            var mid = (lo+hi)//2
            if self._axes[mid].distance < distance:
                lo = mid
            else:
                hi = mid
        var axis: Direction
        var epsilon = 4e-15*guide.length
        if distance-self._axes[lo].distance <= epsilon:
            axis = self._axes[lo].along
        elif self._axes[hi].distance-distance <= epsilon:
            axis = self._axes[hi].along
        else:
            # Only span samples may be smoothed. Never reach across an
            # authored corner to choose a dot's orientation.
            var radius = min(distance-self._axes[lo].distance,self._axes[hi].distance-distance)
            axis = guide.direction(distance,min(0.1,radius))
        if not axis.x and not axis.y:
            raise Error("Square dot on a corner")
        var p = guide.at(distance)
        var q = InkVertex(p.x,p.y,width)
        return _box(q,q,axis.x*width/2,axis.y*width/2,True,4)

    def expand(self, width: Float64, pattern: DashPattern,
               style: StrokeStyle = StrokeStyle(CapStyle.ROUND,JoinStyle.ROUND,4)) raises -> BezierPath:
        var budget = 4*PAIR_LIMIT
        return self.expand_budget(width,pattern,style,budget)

    def expand_budget(self, width: Float64, pattern: DashPattern, style: StrokeStyle,
                      mut budget: Int) raises -> BezierPath:
        pattern.validate()
        if not style.valid() or not 0.001 <= width <= 256:
            raise Error("Invalid dash settings")
        ref guide = self.measure
        var runs = List[_Run]()
        if self.polygon and pattern.fit:
            for i in range(1,len(guide._samples)):
                _interval(runs,guide._samples[i-1].distance,guide._samples[i].distance,pattern)
        else:
            _interval(runs,0,guide.length,pattern)
        if not len(runs):
            raise Error("The path is entirely in the gap")
        var last = len(runs)-1
        var wrap = guide.closed and runs[0].start == 0 and runs[last].end == guide.length
        var total = len(runs)-Int(wrap)
        if not 1 <= total <= DASH_LIMIT:
            raise Error("Adjust the period")
        var visible = total
        if style.cap == CapStyle.BUTT:
            for i in range(total):
                if runs[i].end == runs[i].start and not (i == 0 and wrap and runs[last].end > runs[last].start):
                    visible -= 1
            if not visible:
                raise Error("No visible dashes")
        var result = BezierPath(MAX_PATH_KNOTS)
        var cursor = 1
        for i in range(total):
            var start = result.count()
            var points = List[InkVertex]()
            if i == 0 and wrap:
                var tail = 1
                _trace(guide,runs[last],width,tail,points)
            _trace(guide,runs[i],width,cursor,points)
            if len(points) == 1 and style.cap == CapStyle.BUTT:
                continue
            var dash: BezierPath
            if len(points) == 1 and style.cap == CapStyle.SQUARE:
                dash = self._square_dot(runs[i].start,width)
            elif style.cap == CapStyle.ROUND and (style.join == JoinStyle.ROUND or len(points) == 1):
                budget -= len(points)*len(points)
                if budget < 0:
                    raise Error("Too many dash samples")
                dash = stroke_outline(points,MAX_PATH_KNOTS-start)
            else:
                var span = BezierPath(OUTLINE_POINTS)
                for p in points:
                    span.append_line(p.x,p.y)
                dash = expand_uniform(span,width,style,MAX_PATH_KNOTS-start,budget)
            for knot in dash._knots:
                result.append_knot(knot)
            if visible > 1 and not dash.compound():
                result.close_loop(start)
        result.set_closed(True)
        return result^
