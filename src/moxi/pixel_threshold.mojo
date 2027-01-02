"""Inclusive 8-bit threshold range on one component of straight RGBA."""
from .pixel_tone import luma
from .pixel_levels import RED, GREEN, BLUE


comptime LUMA = 0
comptime VALUE = BLUE+1
comptime ALPHA = VALUE+1
comptime CHANNEL_COUNT = ALPHA+1


struct ThresholdOptions(ImplicitlyCopyable, Equatable):
    """The adjustment amount is the lower endpoint, as in older documents."""
    var upper: Int
    var channel: Int

    def __init__(out self, upper: Int = 255, channel: Int = LUMA):
        self.upper = upper
        self.channel = channel

    def valid(self, lower: Int) -> Bool:
        return 0 <= lower <= self.upper <= 255 and LUMA <= self.channel < CHANNEL_COUNT

    def sample(self, color: UInt32) -> Int:
        if self.channel == LUMA:
            return luma(color)
        if self.channel == VALUE:
            return max(Int(color >> 24),max(Int((color >> 16) & 255),Int((color >> 8) & 255)))
        if self.channel == ALPHA:
            return Int(color & 255)
        return Int((color >> UInt32(8*(BLUE+1-self.channel))) & 255)

    def apply(self, lower: Int, color: UInt32) -> UInt32:
        assert self.valid(lower)
        var alpha = color & 255
        if not alpha:
            return color
        return (UInt32(0xFFFFFF00) if lower <= self.sample(color) <= self.upper else UInt32(0)) | alpha
