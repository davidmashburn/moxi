"""Remix the three original color channels in straight, linear sRGB."""
from std.math import abs
from .pixel_levels import RED, GREEN, BLUE
from .srgb import LinearSRGB


comptime UNITY = 100
comptime LIMIT = 2*UNITY


@fieldwise_init
struct MixRow(ImplicitlyCopyable, Equatable):
    """Signed contributions from red, green and blue in percent."""
    var red: Int
    var green: Int
    var blue: Int

    def valid(self) -> Bool:
        return (-LIMIT <= self.red <= LIMIT and -LIMIT <= self.green <= LIMIT
                and -LIMIT <= self.blue <= LIMIT)

    def divisor(self, preserve: Bool) -> Int:
        var total = self.red+self.green+self.blue
        return abs(total) if preserve and total else UNITY


struct PixelMixer(ImplicitlyCopyable, Equatable):
    var red: MixRow
    var green: MixRow
    var blue: MixRow
    var preserve: Bool

    def __init__(out self):
        self.red = MixRow(UNITY,0,0)
        self.green = MixRow(0,UNITY,0)
        self.blue = MixRow(0,0,UNITY)
        self.preserve = False

    def valid(self) -> Bool:
        return self.red.valid() and self.green.valid() and self.blue.valid()

    def __getitem__(self, channel: Int) -> MixRow:
        assert RED <= channel <= BLUE
        return self.red if channel == RED else self.green if channel == GREEN else self.blue

    def __setitem__(mut self, channel: Int, row: MixRow):
        assert RED <= channel <= BLUE
        if channel == RED:
            self.red = row
        elif channel == GREEN:
            self.green = row
        else:
            self.blue = row

    def identity(self) -> Bool:
        for i in range(RED,BLUE+1):
            var row = self[i]
            var unit = row.divisor(self.preserve)
            if (row.red != (unit if i == RED else 0) or row.green != (unit if i == GREEN else 0)
                    or row.blue != (unit if i == BLUE else 0)):
                return False
        return True


struct _Factors(ImplicitlyCopyable):
    var red: Float64
    var green: Float64
    var blue: Float64

    def __init__(out self, row: MixRow, preserve: Bool):
        var divisor = Float64(row.divisor(preserve))
        self.red = Float64(row.red)/divisor
        self.green = Float64(row.green)/divisor
        self.blue = Float64(row.blue)/divisor

    def output(self, light: LinearSRGB, r: Float64, g: Float64, b: Float64) -> UInt32:
        return _encode(light,self.red*r+self.green*g+self.blue*b)


def _encode(light: LinearSRGB, y: Float64) -> UInt32:
    # With preserve enabled the absolute factors can sum to 600.
    # Allow for rounding in the three products and two additions
    # at an exact half-byte tie (less than 4e-9 of a byte).
    return UInt32(light.encode(y+1e-12))


struct MixerMatrix(ImplicitlyCopyable):
    """Nine factors per retained mixer. Share the transfer ramp across a stack."""
    var _red: _Factors
    var _green: _Factors
    var _blue: _Factors

    def __init__(out self, spec: PixelMixer) raises:
        if not spec.valid():
            raise Error("Invalid channel gain")
        self._red = _Factors(spec.red,spec.preserve)
        self._green = _Factors(spec.green,spec.preserve)
        self._blue = _Factors(spec.blue,spec.preserve)

    def apply(self, light: LinearSRGB, original: UInt32) -> UInt32:
        if not (original & 255):
            return original
        var r = light.decode(Int(original >> 24))
        var g = light.decode(Int((original >> 16) & 255))
        var b = light.decode(Int((original >> 8) & 255))
        return ((self._red.output(light,r,g,b) << 24) | (self._green.output(light,r,g,b) << 16)
                | (self._blue.output(light,r,g,b) << 8) | (original & 255))


struct MixerTable(Movable):
    """Nine weighted input ramps, prepared once for each preview."""
    var _light: LinearSRGB
    var _terms: List[Float64]

    def __init__(out self, spec: PixelMixer) raises:
        if not spec.valid():
            raise Error("Invalid channel gain")
        self._light = LinearSRGB()
        self._terms = List[Float64](capacity=9*256)
        for i in range(RED,BLUE+1):
            var row = spec[i]
            var divisor = Float64(row.divisor(spec.preserve))
            for j in range(RED,BLUE+1):
                var factor = Float64(row.red if j == RED else row.green if j == GREEN else row.blue)/divisor
                for v in range(256):
                    self._terms.append(factor*self._light.decode(v))

    def apply(self, original: UInt32) -> UInt32:
        var r = Int(original >> 24)
        var g = 256+Int((original >> 16) & 255)
        var b = 512+Int((original >> 8) & 255)
        var color = original & 255
        comptime for c in range(3):
            comptime base = c*3*256
            var y = self._terms[base+r]+self._terms[base+g]+self._terms[base+b]
            color |= _encode(self._light,y) << UInt32(24-8*c)
        return color
