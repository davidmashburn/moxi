"""Bounded, page-space arc length and tangent lookup for path followers."""
from std.math import sqrt
from .bezier import BezierPath, flatten_bezier
from .ink import InkVertex
from .studio import MAX_PATH_KNOTS

comptime GUIDE_POINTS = 16384


@fieldwise_init
struct GuidePoint(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var distance: Float64


@fieldwise_init
struct Direction(ImplicitlyCopyable):
    var x: Float64
    var y: Float64


struct PathMeasure(Movable):
    var _samples: List[GuidePoint]
    var length: Float64
    var closed: Bool

    def __init__(out self):
        self._samples = List[GuidePoint]()
        self.closed = False
        self.length = 0

    def push(mut self, x: Float64, y: Float64) raises:
        """Record one distinct point of a freehand guide."""
        if self.closed or not (abs(x) <= 1e12 and abs(y) <= 1e12):
            raise Error("Invalid guide point")
        var d = self.length
        if len(self._samples):
            var q = self._samples[len(self._samples)-1]
            d += sqrt((x-q.x)**2+(y-q.y)**2)
            if d <= self.length:
                return
        if len(self._samples) >= GUIDE_POINTS:
            raise Error("Guide is too long")
        self.length = d
        self._samples.append(GuidePoint(x,y,d))

    def close(mut self) raises:
        if self.closed:
            return
        if len(self._samples) < 3:
            raise Error("Select a continuous outline")
        var start = self._samples[0]
        self.push(start.x,start.y)
        self.closed = True

    def __init__(out self, path: BezierPath, dx: Float64 = 0, dy: Float64 = 0, tolerance: Float64 = 0.005) raises:
        if path.compound() or not 2 <= path.count() <= MAX_PATH_KNOTS:
            raise Error("Use one continuous guide")
        var points = flatten_bezier(path,tolerance,max_points=GUIDE_POINTS)
        self._samples = List[GuidePoint](capacity=len(points))
        self.length = 0
        self.closed = path.closed
        for i in range(len(points)):
            var p = points[i]
            if i:
                var q = points[i-1]
                var length = self.length+sqrt((p.x-q.x)**2+(p.y-q.y)**2)
                if length <= self.length:
                    continue
                self.length = length
            self._samples.append(GuidePoint(dx+p.x,dy+p.y,self.length))
        if self.length <= 0:
            raise Error("Guide has no length")

    def _segment(self, distance: Float64) -> Int:
        var lo = 0
        var hi = len(self._samples)-1
        while hi-lo > 1:
            var mid = (lo+hi)//2
            if self._samples[mid].distance < distance:
                lo = mid
            else:
                hi = mid
        return lo

    def at(self, distance: Float64) -> GuidePoint:
        if distance <= 0:
            return self._samples[0]
        if distance >= self.length:
            return self._samples[len(self._samples)-1]
        var lo = self._segment(distance)
        var hi = lo+1
        var a = self._samples[lo]
        var b = self._samples[hi]
        var t = max(Float64(0),min(Float64(1),(distance-a.distance)/(b.distance-a.distance)))
        return GuidePoint(a.x+t*(b.x-a.x),a.y+t*(b.y-a.y),distance)

    def nearest(self, x: Float64, y: Float64) raises -> GuidePoint:
        """Closest point on the measured polyline. Ties use the first segment."""
        if not len(self._samples) or not (abs(x) <= 1e12 and abs(y) <= 1e12):
            raise Error("Invalid guide projection")
        var best = self._samples[0]
        var error = (best.x-x)**2+(best.y-y)**2
        for i in range(1,len(self._samples)):
            var a = self._samples[i-1]
            var b = self._samples[i]
            var dx = b.x-a.x
            var dy = b.y-a.y
            var norm = dx*dx+dy*dy
            if norm == 0:
                continue
            var t = max(0.0,min(1.0,((x-a.x)*dx+(y-a.y)*dy)/norm))
            var px = a.x+t*dx
            var py = a.y+t*dy
            var cost = (px-x)**2+(py-y)**2
            if cost < error:
                best = GuidePoint(px,py,a.distance+t*(b.distance-a.distance))
                error = cost
        return best

    def heading(self, d: Float64, radius: Float64) raises -> Direction:
        """Follow a trail through cusps. A single dab faces right."""
        if not len(self._samples) or not (d >= 0 and d <= self.length and radius > 0):
            raise Error("Invalid trail")
        if self.length == 0:
            return Direction(1,0)
        try:
            return self.direction(d,radius)
        except:
            var i = self._segment(d)
            if i+2 < len(self._samples) and self._samples[i+1].distance <= d:
                i += 1
            var a = self._samples[i]
            var b = self._samples[i+1]
            var x = b.x-a.x
            var y = b.y-a.y
            var norm = sqrt(x*x+y*y)
            return Direction(x/norm,y/norm)

    def stroke(self, width: Float64) raises -> List[InkVertex]:
        """Keep every bend and add 128 arc intervals for sparse width profiles."""
        if self.closed or not (width > 0 and width <= 1e6):
            raise Error("Choose an open stroke")
        comptime INTERVALS = 128
        var points = List[InkVertex](capacity=len(self._samples)+INTERVALS-1)
        var step = 1
        for p in self._samples:
            while step < INTERVALS:
                var d = self.length*(Float64(step)/INTERVALS)
                if d > p.distance:
                    break
                if d < p.distance:
                    var q = self.at(d)
                    if q.x != p.x or q.y != p.y:
                        if not len(points) or q.x != points[len(points)-1].x or q.y != points[len(points)-1].y:
                            points.append(InkVertex(q.x,q.y,width))
                step += 1
            points.append(InkVertex(p.x,p.y,width))
        return points^

    def direction(self, d: Float64, radius: Float64) raises -> Direction:
        """Smooth flattening seams. Wrap closed seams, clamp open endpoints."""
        if not (radius > 0 and d >= 0 and d <= self.length):
            raise Error("Invalid tangent range")
        var r = min(radius,self.length/4)
        var start = d-r
        var end = d+r
        if self.closed:
            if start < 0:
                start += self.length
            if end > self.length:
                end -= self.length
        var a = self.at(start)
        var b = self.at(end)
        var x = b.x-a.x
        var y = b.y-a.y
        var norm = sqrt(x*x+y*y)
        if not norm > r*1e-6:
            raise Error("Guide reverses at placement")
        return Direction(x/norm,y/norm)
