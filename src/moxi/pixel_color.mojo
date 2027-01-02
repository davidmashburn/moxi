"""Point operations that depend on multiple straight sRGB channels."""
from .hsl import adjust_rgb
from .pixel_threshold import ThresholdOptions
from .pixel_tone import luma


comptime GRAYSCALE = 2
comptime HUE = 5
comptime SATURATION = 6
comptime THRESHOLD = 7


def cross_channel(kind: Int) -> Bool:
    return kind == GRAYSCALE or kind == HUE or kind == SATURATION or kind == THRESHOLD


def minimum(kind: Int) -> Int:
    assert cross_channel(kind)
    return -180 if kind == HUE else -100 if kind == SATURATION else 0


def maximum(kind: Int) -> Int:
    assert cross_channel(kind)
    return 180 if kind == HUE else 255 if kind == THRESHOLD else 100


def apply(kind: Int, amount: Int, color: UInt32, threshold: ThresholdOptions = ThresholdOptions()) -> UInt32:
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
    var gray = luma(color)
    var result = alpha
    comptime for c in range(3):
        var shift = UInt32(8+8*c)
        var before = Int((color >> shift) & 255)
        result |= UInt32((before*(100-amount)+gray*amount+50)//100) << shift
    return result
