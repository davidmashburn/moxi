"""A page-space drawing constraint fixed at contact for one live stroke."""
from std.math import cos, sin, sqrt
from .ink import InkSample


struct StrokeAxis(ImplicitlyCopyable):
    var enabled: Bool
    var x: Float64
    var y: Float64
    var dx: Float64
    var dy: Float64

    def __init__(out self):
        self.enabled = False
        self.x = 0
        self.y = 0
        self.dx = 1
        self.dy = 0

    @staticmethod
    def parallel(contact: InkSample, degrees: Int) -> Self:
        var line = Self()
        line.x = contact.x
        line.y = contact.y
        line.enabled = contact.valid()
        var angle = max(-90,min(90,degrees))
        if abs(angle) == 90:
            line.dx = 0
            line.dy = -1 if angle < 0 else 1
        elif angle != 0:
            var t = Float64(angle)*0.017453292519943295
            line.dx = cos(t)
            line.dy = sin(t)
        return line

    @staticmethod
    def toward(contact: InkSample, focus: InkSample, scale: Float64) -> Self:
        var line = Self()
        if not contact.valid() or not focus.valid() or not 1e-6 <= scale <= 1e6:
            return line
        var dx = focus.x-contact.x
        var dy = focus.y-contact.y
        var length = sqrt(dx*dx+dy*dy)
        # There is no reliable bearing when the starting point is inside
        # the crosshair. Keep this entire stroke unassisted in that case.
        if length*scale < 2:
            return line
        line.enabled = True
        line.x = contact.x
        line.y = contact.y
        line.dx = dx/length
        line.dy = dy/length
        return line

    def project(self, var sample: InkSample) -> InkSample:
        # Preserve invalid samples for the input boundary to reject, including
        # coordinates that a perfectly vertical or horizontal line would hide.
        if not self.enabled or not sample.valid():
            return sample
        if self.dy == 0:
            sample.y = self.y
        elif self.dx == 0:
            sample.x = self.x
        else:
            var u = (sample.x-self.x)*self.dx+(sample.y-self.y)*self.dy
            sample.x = self.x+u*self.dx
            sample.y = self.y+u*self.dy
        return sample
