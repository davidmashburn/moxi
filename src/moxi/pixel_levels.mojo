"""Build channel curves for straight, encoded 8-bit sRGB levels."""
from std.math import log, pow


comptime RGB = 0
comptime RED = 1
comptime GREEN = 2
comptime BLUE = 3
comptime CHANNELS = BLUE+1
comptime MIN_GAMMA = 10
comptime MAX_GAMMA = 1000


@fieldwise_init
struct LevelPoint(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime BLACK = Self(0)
    comptime GRAY = Self(1)
    comptime WHITE = Self(2)


struct LevelRange(ImplicitlyCopyable, Equatable):
    """Input endpoints are ordered. Crossing the output endpoints inverts."""
    var black: Int
    var white: Int
    var gamma: Int
    var low: Int
    var high: Int

    def __init__(out self, black: Int = 0, white: Int = 255, gamma: Int = 100,
                 low: Int = 0, high: Int = 255):
        self.black = black
        self.white = white
        self.gamma = gamma
        self.low = low
        self.high = high

    def valid(self) -> Bool:
        return (0 <= self.black < self.white <= 255 and MIN_GAMMA <= self.gamma <= MAX_GAMMA
                and 0 <= self.low <= 255 and 0 <= self.high <= 255)

    def map(self, sample: Float64) -> Float64:
        if sample <= Float64(self.black):
            return Float64(self.low)
        if sample >= Float64(self.white):
            return Float64(self.high)
        var v = (sample-Float64(self.black))/Float64(self.white-self.black)
        if self.gamma != 100:
            v = pow(v,100.0/Float64(self.gamma))
        return Float64(self.low)+v*Float64(self.high-self.low)


struct PixelLevels(ImplicitlyCopyable, Equatable):
    var rgb: LevelRange
    var red: LevelRange
    var green: LevelRange
    var blue: LevelRange

    def __init__(out self):
        self.rgb = LevelRange()
        self.red = LevelRange()
        self.green = LevelRange()
        self.blue = LevelRange()

    def __getitem__(self, i: Int) -> LevelRange:
        assert 0 <= i < CHANNELS
        if i == RED:
            return self.red
        if i == GREEN:
            return self.green
        if i == BLUE:
            return self.blue
        return self.rgb

    def __setitem__(mut self, i: Int, value: LevelRange):
        assert 0 <= i < CHANNELS
        if i == RED:
            self.red = value
        elif i == GREEN:
            self.green = value
        elif i == BLUE:
            self.blue = value
        else:
            self.rgb = value

    def pick(mut self, point: LevelPoint, color: UInt32) -> Bool:
        """Set all three inputs from one straight, unadjusted RGBA sample.

        Reject the whole pick if any component would cross an endpoint
        or require an unsupported gamma. Preserve output ranges and the
        master curve. A valid pick can leave the settings unchanged.
        """
        if not (color & 255):
            return False
        var updated = self
        for channel in range(RED,CHANNELS):
            var curve = self[channel]
            var sample = Int((color >> UInt32(8*(CHANNELS-channel))) & 255)
            if point == LevelPoint.BLACK:
                curve.black = sample
            elif point == LevelPoint.WHITE:
                curve.white = sample
            elif point == LevelPoint.GRAY:
                if not curve.black < sample < curve.white:
                    return False
                # Solve x^(100/gamma) = 128/255 before output mapping.
                var x = Float64(sample-curve.black)/Float64(curve.white-curve.black)
                var gamma = 100.0*log(x)/log(Float64(128)/255)
                curve.gamma = Int(gamma+0.5)
            else:
                return False
            if not curve.valid():
                return False
            updated[channel] = curve
        self = updated
        return True

    def append_curves(self, mut table: List[Int]) raises:
        """Apply the individual curve before the combined one, rounding once.

        Store blue first to match the channel order above packed alpha.
        """
        for i in range(CHANNELS):
            if not self[i].valid():
                raise Error("Invalid levels range")
        for c in range(3):
            for value in range(256):
                var mapped = self[BLUE-c].map(Float64(value))
                table.append(Int(self.rgb.map(mapped)+0.5))
