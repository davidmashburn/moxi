"""Resolve a fixed, direction-following or pen-driven pixel tip in layer coordinates."""
from std.math import atan2, cos, sin
from moxi.pixel_nib import PixelNib
from .tilt import PI, TiltNib


comptime ROUND = 0
comptime FIXED = 1
comptime PEN = 2
comptime FOLLOW = 3
comptime MIN_ROUNDNESS = 20
comptime MAX_ROUNDNESS = 100
comptime MAX_ANGLE = 180


struct NibSettings(ImplicitlyCopyable):
    var mode: Int
    var roundness: Int
    var angle: Int

    def __init__(out self, mode: Int = ROUND, roundness: Int = 40, angle: Int = 45):
        self.mode = mode
        self.roundness = roundness
        self.angle = angle

    def valid(self) -> Bool:
        return (ROUND <= self.mode <= FOLLOW and MIN_ROUNDNESS <= self.roundness <= MAX_ROUNDNESS
                and 0 <= self.angle <= MAX_ANGLE)

    def active(self, directed: Bool = False) -> Bool:
        return self.mode != ROUND and (directed or self.roundness < MAX_ROUNDNESS)

    def resolve(self, pen: TiltNib, directed: Bool = False) -> PixelNib:
        if not self.active(directed):
            return PixelNib()
        var aspect = Float64(self.roundness)/100
        if self.mode == FIXED or self.mode == FOLLOW:
            # Keep fixed sampled tips exactly on the scanline fast path.
            if directed and self.mode == FIXED:
                if self.angle == 90:
                    return PixelNib(0,1,aspect)
                if self.angle == 180:
                    return PixelNib(-1,0,aspect)
            var radians = Float64(self.angle)*PI/180
            return PixelNib(cos(radians),sin(radians),aspect)
        if not (pen.weight > 0 and pen.weight <= 1):
            return PixelNib()
        var nib = PixelNib(pen.axis_x,pen.axis_y,aspect+(1-aspect)*(1-pen.weight))
        return nib if nib.valid() else PixelNib()


def interpolate(a: PixelNib, b: PixelNib, t: Float64, directed: Bool = False) -> PixelNib:
    """Turn along the shorter arc. Only ellipses identify opposite axes."""
    if t <= 0:
        return a
    if t >= 1:
        return b
    var aspect = a.aspect+(b.aspect-a.aspect)*t
    if not directed and a.aspect == 1:
        return PixelNib(b.x,b.y,aspect)
    if (not directed and b.aspect == 1) or (a.x == b.x and a.y == b.y):
        return PixelNib(a.x,a.y,aspect)
    var dot = a.x*b.x+a.y*b.y
    var cross = a.x*b.y-a.y*b.x
    if not directed and dot < 0:
        dot = -dot
        cross = -cross
    var theta = t*atan2(cross,dot)
    var c = cos(theta)
    var s = sin(theta)
    return PixelNib(c*a.x-s*a.y,s*a.x+c*a.y,aspect)
