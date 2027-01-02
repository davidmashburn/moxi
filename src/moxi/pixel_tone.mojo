"""Local color and focus tools in straight, encoded sRGB."""
from std.math import abs


comptime OFF = 0
comptime DODGE = 1
comptime BURN = 2
comptime BLUR = 3
comptime SHARPEN = 4
comptime SHADOWS = 0
comptime MIDTONES = 1
comptime HIGHLIGHTS = 2


def luma4(raw: SIMD[DType.uint8,16]) -> SIMD[DType.uint32,4]:
    """Four RGBA pixels. Positive weights sum to 10000, so indices stay in 0...255."""
    var red = SIMD[DType.uint32,4](0)
    var green = SIMD[DType.uint32,4](0)
    var blue = SIMD[DType.uint32,4](0)
    comptime for p in range(4):
        red[p] = UInt32(raw[4*p])
        green[p] = UInt32(raw[4*p+1])
        blue[p] = UInt32(raw[4*p+2])
    return (red*2126+green*7152+blue*722+5000)//10000


def luma(color: UInt32) -> Int:
    """Rec. 709 weights on encoded RGB, rounded to nearest."""
    return (2126*Int(color >> 24)+7152*Int((color >> 16) & 255)
            +722*Int((color >> 8) & 255)+5000)//10000


struct PixelTone(ImplicitlyCopyable):
    var kind: Int
    var band: Int
    var exposure: Int

    def __init__(out self, kind: Int = OFF, band: Int = MIDTONES, exposure: Int = 35):
        self.kind = kind
        self.band = band
        self.exposure = exposure

    def valid(self) -> Bool:
        return OFF <= self.kind <= SHARPEN and SHADOWS <= self.band <= HIGHLIGHTS and 0 <= self.exposure <= 100

    def filtering(self) -> Bool:
        return self.kind == BLUR or self.kind == SHARPEN

    def apply(self, original: UInt32, coverage: UInt8) -> UInt32:
        """Fade toward white or black within overlapping triangular ranges.

        Measure tone once on the pre-stroke pixel. Leave alpha and hidden
        color intact. Round once after combining exposure and coverage.
        """
        if not (original & 255) or not coverage or self.kind == OFF or self.filtering():
            return original
        var y = luma(original)
        var weight = 255-abs(2*y-255)
        if self.band == SHADOWS:
            weight = max(0,255-2*y)
        elif self.band == HIGHLIGHTS:
            weight = max(0,2*y-255)
        if not weight:
            return original
        var strength = weight*self.exposure*Int(coverage)
        comptime scale = 255*100*255
        var target = 255 if self.kind == DODGE else 0
        var result = original & 255
        comptime for c in range(3):
            var shift = UInt32(8+8*c)
            var channel = Int((original >> shift) & 255)
            var value = (channel*(scale-strength)+target*strength+scale//2)//scale
            result |= UInt32(value) << shift
        return result
