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


@fieldwise_init
struct Bearing(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime LEFT = Self(0)
    comptime RIGHT = Self(1)
    comptime UP = Self(2)


comptime FOCUS_GAP = 24


struct Perspective(ImplicitlyCopyable):
    """Two ordered horizon points and optional convergence for verticals."""
    var left: Float64
    var right: Float64
    var horizon: Float64
    var third_x: Float64
    var third_y: Float64
    var three_point: Bool
    var bearing: Bearing

    def __init__(out self, width: Float64 = 0, height: Float64 = 0):
        self.left = width/4
        self.right = width*0.75
        self.horizon = height/2
        self.third_x = width/2
        self.third_y = height/4
        self.three_point = False
        self.bearing = Bearing.LEFT

    def verticals(mut self, converge: Bool):
        self.bearing = Bearing.UP
        self.three_point = converge
        # A hidden point does not constrain a two-point horizon. Only
        # displace it on return if the two coincide.
        if converge and self.third_y == self.horizon:
            self.third_y = self.horizon-FOCUS_GAP if self.horizon >= 0 else self.horizon+FOCUS_GAP

    def parallel_up(self) -> Bool:
        return self.bearing == Bearing.UP and not self.three_point

    def focus(self, side: Bearing) -> InkSample:
        if side == Bearing.UP:
            return InkSample(0,self.third_x,self.third_y)
        return InkSample(0,self.left if side == Bearing.LEFT else self.right,self.horizon)

    def moved(self, p: InkSample, scale: Float64) -> Self:
        var pair = self
        if (self.parallel_up() or not p.valid() or not 1e-6 <= scale <= 1e6
                or not self.left < self.right):
            return pair
        if self.three_point:
            # Moving either target may cross the other. Within the dead
            # zone the handle stops just short, on the pointer's side.
            var up = self.bearing == Bearing.UP
            var fixed = self.horizon if up else self.third_y
            var old = self.third_y if up else self.horizon
            var clearance = min(abs(old-fixed),FOCUS_GAP/scale)
            var y = p.y
            if abs(y-fixed) < clearance:
                var above = y < fixed or (y == fixed and old < fixed)
                y = fixed-clearance if above else fixed+clearance
                if not InkSample(0,p.x,y).valid() or y == fixed:
                    y = old
            if up:
                pair.third_x = p.x
                pair.third_y = y
                return pair
            pair.horizon = y
        else:
            pair.horizon = p.y
        # Keep the handles ordered. Zooming away from a close pair must
        # not move the other point or force a jump on the next drag.
        var gap = min(self.right-self.left,FOCUS_GAP/scale)
        if self.bearing == Bearing.LEFT:
            pair.left = min(self.right-gap,p.x)
        else:
            pair.right = max(self.left+gap,p.x)
        return pair

    def axis(self, contact: InkSample, scale: Float64) -> StrokeAxis:
        if self.parallel_up():
            return StrokeAxis.parallel(contact,90)
        return StrokeAxis.toward(contact,self.focus(self.bearing),scale)
