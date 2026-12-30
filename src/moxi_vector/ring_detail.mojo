"""Subdivide projected chords after shaping, without adding input samples."""
from std.math import sqrt
from .ink import InkVertex, LiveInk
from .stroke_ring import StrokeRing


@fieldwise_init
struct _Knot(ImplicitlyCopyable):
    # Insert immediately before this endpoint. Predictions follow actuals.
    var index: Int
    var point: InkVertex


struct RingDetail(Movable):
    comptime CAPACITY = 2048
    comptime MAX_PARTS = 16
    comptime MARGIN = LiveInk.CORRECTION_WINDOW + max(8,LiveInk.STEADY_RADIUS+1)

    var _knots: List[_Knot]
    var actual: Int
    var _seen: Int
    var _disabled: Bool

    def __init__(out self):
        self._knots = List[_Knot]()
        self.actual = 0
        self._seen = 0
        self._disabled = False

    def reset(mut self):
        self._knots.clear()
        self._seen = 0
        self.actual = 0
        self._disabled = False

    def _edge(mut self, ring: StrokeRing, i: Int, a: InkVertex, b: InkVertex, budget: Int):
        var dx = b.x-a.x
        var dy = b.y-a.y
        var shape = ring.shape
        var d2 = shape.dot(dx,dy,dx,dy)
        # A quarter screen point on the enclosing circle. Compression along
        # the minor axis can only decrease the midpoint error.
        var t = ring.dead_zone/8
        var threshold = 4*t*(2*ring.radius-t)
        if d2 <= threshold:
            return
        var rr = ring.radius*ring.radius
        var parts = 1
        while parts < Self.MAX_PARTS and d2 > threshold:
            # Bisect using the half-angle formula without subtracting nearly
            # equal lengths. The projected sweep is at most 90 degrees.
            d2 /= 2*(1+sqrt(max(0.0,1-d2/(4*rr))))
            parts *= 2
        if len(self._knots)+parts-1 > budget:
            return
        var ax = a.x-ring.x
        var ay = a.y-ring.y
        var u = ax*shape.c+ay*shape.s
        var v = (ay*shape.c-ax*shape.s)/shape.ratio
        var c = 1-d2/(2*rr)
        var s = sqrt(max(0.0,d2/rr*(1-d2/(4*rr))))
        if ax*dy < ay*dx:
            s = -s
        for k in range(1,parts):
            var next_u = c*u-s*v
            v = s*u+c*v
            u = next_u
            var x = ring.x+shape.c*u-shape.s*v*shape.ratio
            var y = ring.y+shape.s*u+shape.c*v*shape.ratio
            var w = a.width+(b.width-a.width)*Float64(k)/Float64(parts)
            self._knots.append(_Knot(i,InkVertex(x,y,w)))

    def refresh(mut self, ring: StrokeRing, live: LiveInk, limit: Int) -> Bool:
        """True if the caller must discard its previously painted prefix."""
        var n = len(live.points)
        if self._disabled or not n or not ring.enabled():
            return False
        # Reserve every real point. If earlier detail no longer fits, revert
        # once and keep accepting input until the next stroke.
        if n+self.actual > limit:
            var invalidate = self.actual > 0
            self.reset()
            self._disabled = True
            return invalidate
        var first = max(1,self._seen-Self.MARGIN)
        while len(self._knots) and self._knots[len(self._knots)-1].index >= first:
            _ = self._knots.pop()
        var budget = min(Self.CAPACITY,limit-n)
        for i in range(first,n):
            if len(self._knots) >= budget:
                break
            self._edge(ring,i,live.points[i-1],live.points[i],budget)
        self.actual = len(self._knots)
        self._seen = n
        var previous = live.points[n-1]
        for j in range(len(live.predicted_points)):
            var p = live.predicted_points[j]
            self._edge(ring,n+j,previous,p,Self.CAPACITY)
            previous = p
        return False

    def _lower(self, index: Int) -> Int:
        var lo = 0
        var hi = len(self._knots)
        while lo < hi:
            var mid = (lo+hi)//2
            if self._knots[mid].index < index:
                lo = mid+1
            else:
                hi = mid
        return lo

    def collect(self, live: LiveInk, first: Int, stop: Int,
                predictions: Bool = False) -> List[InkVertex]:
        """Merge just this span. Empty means reuse the original vertices/quads."""
        var end = stop+len(live.predicted_points) if predictions else stop
        var j = self._lower(first+1)
        var last = self._lower(end)
        if j >= last:
            return List[InkVertex]()
        var result = List[InkVertex](capacity=end-first+last-j)
        for i in range(first,end):
            while j < last and self._knots[j].index == i:
                result.append(self._knots[j].point)
                j += 1
            result.append(live.points[i] if i < stop else live.predicted_points[i-stop])
        return result^
