"""Length-based taper for a finished variable-width centerline."""
from std.math import isfinite, sqrt
from .ink import InkVertex


def _distance(a: InkVertex, b: InkVertex) -> Float64:
    var dx = b.x-a.x
    var dy = b.y-a.y
    return sqrt(dx*dx+dy*dy)


struct Taper(ImplicitlyCopyable):
    var start: Int
    var end: Int

    def __init__(out self, start: Int = 0, end: Int = 0):
        self.start = start
        self.end = end

    def valid(self) -> Bool:
        return 0 <= self.start <= 50 and 0 <= self.end <= 50

    def enabled(self) -> Bool:
        return self.valid() and (self.start > 0 or self.end > 0)

    def factor(self, fraction: Float64) -> Float64:
        var t = max(0.0,min(1.0,fraction))
        var amount: Float64 = 1
        if self.start:
            amount = min(amount,t*100/Float64(self.start))
        if self.end:
            amount = min(amount,(1-t)*100/Float64(self.end))
        return 0.1+0.9*amount

    def apply(self, mut points: List[InkVertex], limit: Int) -> Bool:
        """Consume the real centerline after corrections. Never use for a live append.

        Interpolate pressure at the two shoulders before narrowing each vertex.
        A full buffer still permits width edits. Never remove original samples.
        """
        if not self.enabled() or len(points) < 2:
            return False
        var length: Float64 = 0
        for i in range(1,len(points)):
            length += _distance(points[i-1],points[i])
        if not isfinite(length) or length <= 1e-9:
            return False
        var capacity = min(limit,len(points)+2)
        var tolerance = max(1e-9,1e-11*length)
        var a = points[0]
        points[0].width *= self.factor(0)
        var at: Float64 = 0
        var i = 1
        while i < len(points):
            var b = points[i]
            var step = _distance(a,b)
            var stop = at+step
            # At most two insertions in the entire stroke. When the ramps
            # meet, they share one shoulder at the midpoint.
            for side in range(2):
                var percent = self.start if not side else 100-self.end
                if not 0 < percent < 100 or (side and percent == self.start):
                    continue
                var d = length*(Float64(percent)/100)
                if len(points) < limit and at+tolerance < d < stop-tolerance:
                    var t = (d-at)/step
                    var shoulder = InkVertex(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.width+(b.width-a.width)*t)
                    # Do not double a long stroke's storage for two more vertices.
                    if points.capacity() < capacity:
                        points.reserve(capacity)
                    var last = points[len(points)-1]
                    points.append(last)
                    for j in range(len(points)-2,i,-1):
                        points[j] = points[j-1]
                    points[i] = shoulder
                    i += 1
            points[i].width = b.width*self.factor(stop/length)
            a = b
            at = stop
            i += 1
        return True
