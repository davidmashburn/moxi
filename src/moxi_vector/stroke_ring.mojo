"""A contact-sized brush guide with no mutable history of its own."""
from std.math import sqrt
from .ink import InkSample, LiveInk
from .stroke_axis import StrokeAxis


comptime MIN_RATIO = 25


struct RingShape(ImplicitlyCopyable):
    """Major axis and minor/major ratio for both projection and display."""
    var c: Float64
    var s: Float64
    var ratio: Float64

    def __init__(out self, percent: Int = 100, tall: Bool = False, degrees: Int = 0):
        self.ratio = Float64(max(MIN_RATIO,min(100,percent)))/100
        var axis = StrokeAxis.parallel(InkSample(0,0,0),degrees)
        self.c = -axis.dy if tall else axis.dx
        self.s = axis.dx if tall else axis.dy

    def distance(self, dx: Float64, dy: Float64) -> Float64:
        if self.ratio == 1:
            return sqrt(dx*dx+dy*dy)
        var u = dx*self.c+dy*self.s
        var v = (dy*self.c-dx*self.s)/self.ratio
        return sqrt(u*u+v*v)

    def dot(self, ax: Float64, ay: Float64, bx: Float64, by: Float64) -> Float64:
        # Stretch the minor direction to a circle before comparing bearings.
        var result = ax*bx+ay*by
        if self.ratio != 1:
            var v = ay*self.c-ax*self.s
            var w = by*self.c-bx*self.s
            result += v*w*(1/(self.ratio*self.ratio)-1)
        return result


struct StrokeRing(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var radius: Float64
    var dead_zone: Float64
    var shape: RingShape

    def __init__(out self):
        self.x = 0
        self.y = 0
        self.radius = 0
        self.dead_zone = 0
        self.shape = RingShape()

    @staticmethod
    def through(contact: InkSample, center: InkSample, scale: Float64,
                shape: RingShape = RingShape()) -> Self:
        var ring = Self()
        if not contact.valid() or not center.valid() or not 1e-6 <= scale <= 1e6:
            return ring
        var dx = contact.x-center.x
        var dy = contact.y-center.y
        # The crosshair dead zone is circular in the view, even for a flat oval.
        if (dx*dx+dy*dy)*scale*scale >= 4:
            ring.shape = shape
            ring.x = center.x
            ring.y = center.y
            ring.radius = shape.distance(dx,dy)
            ring.dead_zone = 2/scale
        return ring

    def enabled(self) -> Bool:
        return self.radius > 0

    def _compatible(self, sample: InkSample, prior: InkSample) -> Bool:
        # There is no reliable direction across the center. Accept up to
        # a quarter turn between events, including an exact quadrant.
        return (self.shape.dot(sample.x-self.x,sample.y-self.y,prior.x-self.x,prior.y-self.y)
                >= -1e-12*self.radius*self.radius)

    def project(self, var sample: InkSample, ink: LiveInk, predicted: Bool = False) -> InkSample:
        var n = len(ink.samples)
        if not self.enabled() or n == 0 or not sample.valid():
            return sample
        var prior = ink.samples[n-1]
        var fallback = prior
        var next = n
        if predicted:
            if len(ink.predictions):
                prior = ink.predictions[len(ink.predictions)-1]
                fallback = prior
        elif sample.id <= prior.id:
            # LiveInk rejects unknown and expired corrections. Keep the
            # original contact fixed and protect both adjacent chords.
            for i in range(max(0,n-LiveInk.CORRECTION_WINDOW),n):
                if ink.samples[i].id == sample.id:
                    if i == 0:
                        sample.x = ink.samples[0].x
                        sample.y = ink.samples[0].y
                        return sample
                    fallback = ink.samples[i]
                    prior = ink.samples[i-1]
                    next = i+1
                    break
        var dx = sample.x-self.x
        var dy = sample.y-self.y
        if dx*dx+dy*dy >= self.dead_zone*self.dead_zone:
            # Projection is radial. Normalization changes the scale along
            # this ray, so no inverse rotation of the direction is needed.
            var distance = self.shape.distance(dx,dy)
            sample.x = self.x+dx*(self.radius/distance)
            sample.y = self.y+dy*(self.radius/distance)
            if (self._compatible(sample,prior)
                    and (next >= n or self._compatible(sample,ink.samples[next]))):
                return sample
        sample.x = fallback.x
        sample.y = fallback.y
        return sample
