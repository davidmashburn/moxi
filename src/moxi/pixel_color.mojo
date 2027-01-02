"""Point operations that depend on multiple straight sRGB channels."""
from std.memory import ArcPointer
from .srgb import linear_srgb, srgb_byte, LinearSRGB
from .hsl import adjust_rgb
from .pixel_threshold import ThresholdOptions
from .pixel_tone import luma


comptime GRAYSCALE = 2
comptime HUE = 5
comptime SATURATION = 6
comptime THRESHOLD = 7


struct GrayMode(ImplicitlyCopyable, Equatable):
    """Stable recipe values. Only Luminance works in linear light."""
    var value: Int

    def __init__(out self, value: Int):
        self.value = value

    comptime LUMA = Self(0)
    comptime LUMINANCE = Self(1)
    comptime LIGHTNESS = Self(2)
    comptime AVERAGE = Self(3)
    comptime VALUE = Self(4)
    comptime COUNT = 5

    def valid(self) -> Bool:
        return 0 <= self.value < Self.COUNT

    def sample(self, color: UInt32, light: Optional[ArcPointer[LinearSRGB]] = None) -> Int:
        assert self.valid()
        if self == Self.LUMA:
            return luma(color)
        var r = Int(color >> 24)
        var g = Int((color >> 16) & 255)
        var b = Int((color >> 8) & 255)
        if self == Self.LUMINANCE:
            if light:
                ref table = light.value()[]
                return table.encode((2126*table.decode(r)+7152*table.decode(g)+722*table.decode(b))/10000)
            return srgb_byte((2126*linear_srgb(color >> 24)+7152*linear_srgb(color >> 16)
                              +722*linear_srgb(color >> 8))/10000)
        if self == Self.AVERAGE:
            return (r+g+b+1)//3
        var high = max(r,max(g,b))
        if self == Self.LIGHTNESS:
            return (high+min(r,min(g,b))+1)//2
        return high


def cross_channel(kind: Int) -> Bool:
    return kind == GRAYSCALE or kind == HUE or kind == SATURATION or kind == THRESHOLD


def minimum(kind: Int) -> Int:
    assert cross_channel(kind)
    return -180 if kind == HUE else -100 if kind == SATURATION else 0


def maximum(kind: Int) -> Int:
    assert cross_channel(kind)
    return 180 if kind == HUE else 255 if kind == THRESHOLD else 100


def apply(kind: Int, amount: Int, color: UInt32, threshold: ThresholdOptions = ThresholdOptions(),
          gray_mode: GrayMode = GrayMode.LUMA, light: Optional[ArcPointer[LinearSRGB]] = None) -> UInt32:
    """Round the effect first. Selection coverage blends the resulting bytes."""
    assert cross_channel(kind) and minimum(kind) <= amount <= maximum(kind)
    var alpha = color & 255
    if not alpha or (not amount and kind != THRESHOLD):
        return color
    if kind == HUE or kind == SATURATION:
        return adjust_rgb(color & 0xFFFFFF00,amount if kind == HUE else 0,
                          amount if kind == SATURATION else 0,0) | alpha
    if kind == THRESHOLD:
        return threshold.apply(amount,color)
    var gray = gray_mode.sample(color,light)
    var result = alpha
    comptime for c in range(3):
        var shift = UInt32(8+8*c)
        var before = Int((color >> shift) & 255)
        result |= UInt32((before*(100-amount)+gray*amount+50)//100) << shift
    return result
