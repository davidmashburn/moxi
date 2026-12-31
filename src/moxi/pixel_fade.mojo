"""Distance dynamics for brush dabs, measured in layer pixels."""
from std.math import floor

comptime MAX_LENGTH = 4096

# Keep target and repeat IDs separate from the host's control numbers.
comptime OFF = 0
comptime OPACITY = 1
comptime SIZE = 2
comptime BOTH = OPACITY | SIZE

comptime ONCE = 0
comptime REPEAT = 1
comptime TRIANGLE = 2


struct BrushFade(ImplicitlyCopyable):
    var target: Int
    var length: Int
    var repeat: Int
    var reverse: Bool

    def __init__(out self, target: Int = OFF, length: Int = 256, repeat: Int = ONCE,
                 reverse: Bool = False):
        self.target = target
        self.length = length
        self.repeat = repeat
        self.reverse = reverse

    def active(self) -> Bool:
        return self.target != OFF

    def valid(self) -> Bool:
        return (OFF <= self.target <= BOTH and 1 <= self.length <= MAX_LENGTH
                and ONCE <= self.repeat <= TRIANGLE)

    def fraction(self, distance: Float64) -> Float64:
        """Input is the traveled distance along the stabilized centerline."""
        var span = Float64(self.length)
        var at = max(0.0,distance)
        if self.repeat != ONCE:
            # A fractional spacing interval can put an exact reset a few
            # ulps early. Use the same subpixel tolerance as dab placement.
            var period = span if self.repeat == REPEAT else 2*span
            at = max(0.0,at-period*floor((at+1e-8)/period))
            if self.repeat == TRIANGLE and at>span:
                at = period-at
        var t = min(1.0,at/span)
        return 1-t if self.reverse else t

    def apply(self, distance: Float64, size: Float64, opacity: UInt8) -> Tuple[Float64,UInt8]:
        """Multiply the tip after pressure response, before coverage and spray flow."""
        if not self.active():
            return size,opacity
        var t = self.fraction(distance)
        var width = size*t if (self.target & SIZE) else size
        var strength = opacity
        if self.target & OPACITY:
            strength = UInt8(Int(Float64(opacity)*t+0.5+1e-9))
        return width,strength
