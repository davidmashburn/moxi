"""A contact-sized brush guide with no mutable history of its own."""
from std.math import sqrt
from .ink import InkSample, LiveInk


struct StrokeRing(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var radius: Float64
    var dead_zone: Float64

    def __init__(out self):
        self.x = 0
        self.y = 0
        self.radius = 0
        self.dead_zone = 0

    @staticmethod
    def through(contact: InkSample, center: InkSample, scale: Float64) -> Self:
        var ring = Self()
        if not contact.valid() or not center.valid() or not 1e-6 <= scale <= 1e6:
            return ring
        var dx = contact.x-center.x
        var dy = contact.y-center.y
        var radius = sqrt(dx*dx+dy*dy)
        if radius*scale >= 2:
            ring.x = center.x
            ring.y = center.y
            ring.radius = radius
            ring.dead_zone = 2/scale
        return ring

    def enabled(self) -> Bool:
        return self.radius > 0

    def _compatible(self, sample: InkSample, prior: InkSample) -> Bool:
        # There is no reliable direction across the center. Accept up to
        # a quarter turn between events, including an exact quadrant.
        return ((sample.x-self.x)*(prior.x-self.x)+(sample.y-self.y)*(prior.y-self.y)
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
        var distance = sqrt(dx*dx+dy*dy)
        if distance >= self.dead_zone:
            sample.x = self.x+dx*(self.radius/distance)
            sample.y = self.y+dy*(self.radius/distance)
            if (self._compatible(sample,prior)
                    and (next >= n or self._compatible(sample,ink.samples[next]))):
                return sample
        sample.x = fallback.x
        sample.y = fallback.y
        return sample
