"""Bend editable artwork across an arc-length sampled guide."""
from std.math import sqrt
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, _subdivide, _mix, _extreme
from .guide import PathMeasure
from .ink import InkVertex
from .visibility import InkBounds

comptime MAX_FRAMES = 129
comptime MAX_WORK = 65536
comptime MAX_DEPTH = 18


@fieldwise_init
struct TileFit(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime SINGLE = Self(0)
    comptime STRETCH = Self(1)
    comptime SPACE = Self(2)


def automatic_tiles(fit: TileFit, length: Float64, width: Float64, limit: Int) -> Int:
    # One sentinel above the cap leaves Fewer available after a failed preview.
    var rounded = length/width+(0.5 if fit == TileFit.STRETCH else 1e-12)
    return limit+1 if rounded >= Float64(limit+1) else max(1,Int(rounded))


struct Tiles(ImplicitlyCopyable):
    """Arc-length fractions for adjacent or evenly spaced brush motifs."""
    var count: Int
    var span: Float64
    var closed: Bool

    def __init__(out self, fit: TileFit, requested: Int, length: Float64,
                 width: Float64, limit: Int, closed: Bool = False) raises:
        if (not 0.0 < length <= 1e18 or not 0.0 < width <= 4e12 or
                not 1 <= limit <= 64 or not 0 <= requested <= limit):
            raise Error("Reduce the pattern count")
        self.closed = closed
        self.count = 1
        self.span = 1
        if fit == TileFit.SINGLE:
            return
        if fit != TileFit.STRETCH and fit != TileFit.SPACE:
            raise Error("Unknown pattern fit")
        var n = requested
        if n == 0:
            n = automatic_tiles(fit,length,width,limit)
            if n > limit:
                raise Error("Reduce count or increase width")
        self.count = n
        self.span = 1/Float64(n)
        if fit == TileFit.SPACE:
            if n > 1 and width*Float64(n) > length*(1+1e-12):
                raise Error("Reduce count or width for gaps")
            self.span = min(self.span,width/length)

    def interval(self, index: Int) raises -> Tuple[Float64, Float64]:
        if not 0 <= index < self.count:
            raise Error("Invalid tile index")
        var n = Float64(self.count)
        if self.span == 1/n:
            # Compute both sides of each shared edge identically.
            return Float64(index)/n,Float64(index+1)/n
        if self.closed:
            # Divide spare space across all joins, including the seam.
            var center = (Float64(index)+0.5)/n
            return max(0.0,center-self.span/2),min(1.0,center+self.span/2)
        var x = (1-self.span)/2 if self.count == 1 else Float64(index)*(1-self.span)/(n-1)
        return x,min(1.0,x+self.span)


@fieldwise_init
struct _Frame(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var dx: Float64
    var dy: Float64
    var size: Float64


@fieldwise_init
struct _Node(ImplicitlyCopyable):
    var s: BezierSegment
    var depth: Int
    var w0: Float64
    var w1: Float64


def _control(a: Float64, b: Float64, c: Float64, d: Float64) -> Float64:
    # First cubic control through four samples at thirds. Work locally.
    return a+3*(b-a)-1.5*(c-a)+(d-a)/3


def _close(a: InkVertex, b: InkVertex, tolerance: Float64) -> Bool:
    return (a.x-b.x)**2+(a.y-b.y)**2 <= tolerance*tolerance


@fieldwise_init
struct Ends(ImplicitlyCopyable):
    """Percent of the original span to keep at each side before reversing."""
    var left: Int
    var right: Int

    def fits(self, source: Float64, length: Float64, size: Float64) -> Bool:
        return (0 <= self.left <= 45 and 0 <= self.right <= 45
                and length-source*size*(Float64(self.left+self.right)/100) > 1e-6)


def _break(s: BezierSegment, x: Float64, epsilon: Float64) -> Float64:
    # A hull can straddle a guide even when the ends agree. Bisect until
    # crossings separate or the hull falls on one side of the guide.
    if (min(s.p0.x,s.p1.x,s.p2.x,s.p3.x) >= x-epsilon or
            max(s.p0.x,s.p1.x,s.p2.x,s.p3.x) <= x+epsilon):
        return 0
    if not min(s.p0.x,s.p3.x) < x < max(s.p0.x,s.p3.x):
        # Split a single turn exactly. Repeated bisection alone can
        # exhaust the depth limit at a tangent to the protected end.
        var turn = _extreme(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
        return turn if turn else 0.5
    if s.kind == BezierKind.LINE:
        return (x-s.p0.x)/(s.p3.x-s.p0.x)
    var lo: Float64 = 0
    var hi: Float64 = 1
    for _ in range(48):
        var mid = (lo+hi)/2
        if (s.at(mid).x < x) == (s.p0.x < x):
            lo = mid
        else:
            hi = mid
    return (lo+hi)/2


struct Ribbon(Movable):
    var frames: List[_Frame]
    var bounds: InkBounds
    var cy: Float64
    var reverse: Bool
    var flip: Bool
    var tolerance: Float64
    var step: Float64
    var work: Int
    var varying: Bool
    var left: Float64
    var right: Float64
    var start: Float64
    var finish: Float64
    var full_ratio: Float64
    var ratio: Float64

    def __init__(out self, guide: PathMeasure, bounds: InkBounds, scale: Float64,
                 zoom: Float64 = 1, reverse: Bool = False, flip: Bool = False,
                 pressure: List[Float32] = List[Float32](), ends: Ends = Ends(0,0)) raises:
        if (not 1e-6 <= zoom <= 1e6 or not 0.25 <= scale <= 2
                or not 0.5 <= guide.length*zoom <= 1e12
                or not 1e-6 < bounds.x1-bounds.x0 <= 2e12 or not 0.0 <= bounds.y1-bounds.y0 <= 2e12
                or (len(pressure) and len(pressure) != len(guide._samples))):
            raise Error("Choose horizontal art and draw a longer trail")
        for force in pressure:
            if not (force >= 0 and force <= 1):
                raise Error("Invalid ribbon pressure")
        var span = bounds.x1-bounds.x0
        if not ends.fits(span,guide.length,scale):
            raise Error("Trail shorter than protected ends")
        self.bounds = bounds
        self.left = bounds.x0+span*(Float64(ends.left)/100)
        self.right = bounds.x1-span*(Float64(ends.right)/100)
        self.full_ratio = scale/guide.length
        self.ratio = self.full_ratio
        self.start = 0
        self.finish = 1
        self.cy = (bounds.y0+bounds.y1)/2
        self.reverse = reverse
        self.flip = flip
        self.tolerance = 0.10/zoom
        self.work = 0
        self.varying = False
        var intervals = min(MAX_FRAMES-1,max(2,Int(guide.length*zoom/8+0.5)))
        if guide.closed:
            # Even a small outline needs distinct neighbors at the seam.
            intervals = max(8,((intervals+2)//4)*4)
        self.step = guide.length/Float64(intervals)
        self.frames = List[_Frame](capacity=intervals+1)
        var straight = True
        for i in range(intervals+1):
            var d = guide.length if i == intervals else self.step*Float64(i)
            var p = guide.at(d)
            var a = guide.at(guide.length-self.step if guide.closed and i == 0 else d-self.step)
            var b = guide.at(self.step if guide.closed and i == intervals else d+self.step)
            var dx = b.x-a.x
            var dy = b.y-a.y
            var norm = sqrt(dx*dx+dy*dy)
            if not norm > self.step*1e-4:
                raise Error("Guide doubles back")
            dx /= norm
            dy /= norm
            var size = scale
            if len(pressure):
                var j = guide._segment(d)
                var start = guide._samples[j].distance
                var t = (d-start)/(guide._samples[j+1].distance-start)
                var base = Float64(pressure[j])
                size *= 0.25+0.75*(base+t*(Float64(pressure[j+1])-base))
            if i:
                var last = self.frames[i-1]
                self.varying |= size != last.size
                if last.dx*dx+last.dy*dy < -0.95:
                    raise Error("Guide reverses too sharply")
                var first = self.frames[0]
                if (max(abs(p.x-first.x-d*first.dx),abs(p.y-first.y-d*first.dy)) > 1e-8/zoom
                        or max(abs(first.dx-dx),abs(first.dy-dy)) > 1e-12):
                    straight = False
            if guide.closed and i == intervals:
                self.frames.append(self.frames[0])
            else:
                self.frames.append(_Frame(p.x,p.y,dx,dy,size))
        straight &= not guide.closed
        if straight and self.varying:
            # A linear pressure ramp on a straight trail needs only two
            # frames, even when the device delivered thousands of samples.
            var left = self.frames[0].size
            var delta = self.frames[intervals].size-left
            for j in range(1,intervals):
                if abs(self.frames[j].size-(left+delta*Float64(j)/Float64(intervals))) > 1e-14:
                    straight = False
                    break
        if straight:
            self.frames[1] = self.frames[intervals]
            while len(self.frames) > 2:
                _ = self.frames.pop()
            self.step = guide.length

    def tile(mut self, tiles: Tiles, index: Int) raises:
        var interval = tiles.interval(index)
        var span = interval[1]-interval[0]
        var fixed = self.left-self.bounds.x0+(self.bounds.x1-self.right)
        if not span > fixed*self.full_ratio:
            raise Error("Shorten the protected ends")
        self.start = interval[0]
        self.finish = interval[1]
        self.ratio = self.full_ratio/span

    def fraction(self, x: Float64) -> Float64:
        if x <= self.left:
            return max(0.0,(x-self.bounds.x0)*self.ratio)
        if x >= self.right:
            return min(1.0,1-(self.bounds.x1-x)*self.ratio)
        var start = (self.left-self.bounds.x0)*self.ratio
        var end = 1-(self.bounds.x1-self.right)*self.ratio
        return start+(end-start)*((x-self.left)/(self.right-self.left))

    def map(self, p: InkVertex, width: Float64 = 0) -> InkVertex:
        var n = len(self.frames)-1
        var u = self.fraction(p.x)
        u = max(0.0,min(1.0,1-u if self.reverse else u))
        var v = Float64(n)*(self.finish if u == 1 else self.start+(self.finish-self.start)*u)
        var i = min(n-1,Int(v))
        var t = v-Float64(i)
        var a = self.frames[i]
        var b = self.frames[i+1]
        # Hermite interpolation passes through each location. Its endpoint
        # slopes use the same unit tangents as the transverse offsets.
        var x = a.x+t*(b.x-a.x)
        var y = a.y+t*(b.y-a.y)
        if n > 1:
            var s = t*t*(3-2*t)
            var left = self.step*t*(1-t)*(1-t)
            var right = -self.step*t*t*(1-t)
            x = a.x+s*(b.x-a.x)+left*a.dx+right*b.dx
            y = a.y+s*(b.y-a.y)+left*a.dy+right*b.dy
        var offset = self.cy-p.y if self.flip else p.y-self.cy
        var l = (1-t)*a.size
        var r = t*b.size
        return InkVertex(x-offset*(l*a.dy+r*b.dy),y+offset*(l*a.dx+r*b.dx),width*(l+r))

    def _fit(self, node: _Node, ink: Bool) -> Optional[BezierSegment]:
        var s = node.s
        var span = self.fraction(max(s.p0.x,s.p1.x,s.p2.x,s.p3.x))-self.fraction(min(s.p0.x,s.p1.x,s.p2.x,s.p3.x))
        if len(self.frames) > 2 and span*(self.finish-self.start)*Float64(len(self.frames)-1) > 1.5:
            return None
        var a = self.map(s.p0,node.w0)
        var d = self.map(s.p3,node.w1)
        var fit = BezierSegment(a,a,d,d,BezierKind.LINE)
        if not ink:
            var b = self.map(s.at(1.0/3))
            var c = self.map(s.at(2.0/3))
            if (s.kind == BezierKind.CUBIC or not _close(b,_mix(a,d,1.0/3),self.tolerance/8)
                    or not _close(c,_mix(a,d,2.0/3),self.tolerance/8)):
                fit = BezierSegment(a,
                    InkVertex(_control(a.x,b.x,c.x,d.x),_control(a.y,b.y,c.y,d.y),0),
                    InkVertex(_control(d.x,c.x,b.x,a.x),_control(d.y,c.y,b.y,a.y),0),d,BezierKind.CUBIC)
        for j in range(1,8):
            var t = Float64(j)/8
            var sample = self.map(s.at(t),node.w0+t*(node.w1-node.w0))
            if (not _close(sample,fit.at(t),self.tolerance)
                    or (ink and abs(sample.width-(a.width+t*(d.width-a.width))) > self.tolerance)):
                return None
        return fit

    def _bend(mut self, s: BezierSegment, mut pending: List[_Node], mut pieces: List[BezierSegment],
              ink: Bool, limit: Int) raises:
        var root = s
        if s.kind == BezierKind.LINE:
            root.p1 = _mix(s.p0,s.p3,1.0/3)
            root.p2 = _mix(s.p3,s.p0,1.0/3)
        pending.append(_Node(root,0,s.p0.width,s.p3.width))
        while len(pending):
            self.work += 1
            if self.work > MAX_WORK or len(pieces) >= limit:
                raise Error("Too much brush detail")
            var node = pending.pop()
            var t: Float64 = 0
            var epsilon = (self.bounds.x1-self.bounds.x0)*1e-12
            if self.left > self.bounds.x0:
                t = _break(node.s,self.left,epsilon)
            if not t and self.right < self.bounds.x1:
                t = _break(node.s,self.right,epsilon)
            if not t:
                var fit = self._fit(node,ink)
                if fit:
                    pieces.append(fit.value())
                    continue
                t = 0.5
            if node.depth >= MAX_DEPTH:
                raise Error("Brush subdivision limit")
            var halves = _subdivide(node.s,t)
            var mid = node.w0+t*(node.w1-node.w0)
            pending.append(_Node(halves[1],node.depth+1,mid,node.w1))
            pending.append(_Node(halves[0],node.depth+1,node.w0,mid))

    def path(mut self, path: BezierPath, limit: Int = 4096) raises -> BezierPath:
        path.validate_loops()
        if not 2 <= path.count() <= limit:
            raise Error("Invalid brush path")
        var stack = List[_Node](capacity=MAX_DEPTH+1)
        var pieces = List[BezierSegment]()
        var result = BezierPath(limit)
        result.even_odd = path.even_odd
        var first = 0
        var previous = BezierKnot.anchor(0,0)
        for i in range(path.segment_count()):
            pieces.clear()
            self._bend(path._segment(i),stack,pieces,False,limit-result.count())
            for item in pieces:
                if result.count() == first:
                    previous = BezierKnot.anchor(item.p0.x,item.p0.y)
                previous.outgoing = item.kind
                previous.out_x = item.p1.x
                previous.out_y = item.p1.y
                result.append_knot(previous)
                previous = BezierKnot(item.p3.x,item.p3.y,item.p2.x,item.p2.y,item.p3.x,item.p3.y)
            if path.closed and (path._knots[i].loop or i+1 == path.count()):
                var knot = result._knots[first]
                knot.in_x = previous.in_x
                knot.in_y = previous.in_y
                result.set_knot(first,knot)
                if path.compound():
                    result.close_loop(first)
                first = result.count()
        if path.closed:
            result.set_closed(True)
        else:
            result.append_knot(previous)
        return result^

    def pen_stroke(mut self, path: BezierPath, width: Float64, limit: Int) raises -> List[InkVertex]:
        # Sample in destination space. A source-space flattening error can
        # grow arbitrarily when a narrow motif is pulled over a long trail.
        if path.compound() or path.count() < 2 or limit < 2:
            raise Error("Use a continuous Pen stroke")
        var result = List[InkVertex]()
        var stack = List[_Node](capacity=MAX_DEPTH+1)
        var pieces = List[BezierSegment]()
        for i in range(path.segment_count()):
            var s = path._segment(i)
            s.p0.width = width
            s.p3.width = width
            if not i:
                result.append(self.map(s.p0,width))
            pieces.clear()
            self._bend(s,stack,pieces,True,limit-len(result))
            for item in pieces:
                result.append(item.p3)
        return result^

    def stroke(mut self, points: List[InkVertex], closed: Bool, limit: Int) raises -> List[InkVertex]:
        if not 1 <= len(points) <= limit:
            raise Error("Invalid brush stroke")
        var result = List[InkVertex]()
        result.append(self.map(points[0],points[0].width))
        var stack = List[_Node](capacity=MAX_DEPTH+1)
        var pieces = List[BezierSegment]()
        for i in range(1,len(points)+Int(closed)):
            var a = points[i-1]
            var b = points[i%len(points)]
            pieces.clear()
            self._bend(BezierSegment(a,a,b,b,BezierKind.LINE),stack,pieces,True,limit-len(result)+Int(i == len(points)))
            for j in range(len(pieces)-Int(i == len(points))):
                result.append(pieces[j].p3)
        return result^
