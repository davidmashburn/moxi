"""Tint straight RGB using the same encoded Rec. 709 luma as Grayscale."""
from .hue import hue_rgb


struct PixelColorize(ImplicitlyCopyable, Equatable):
    """Absolute hue and saturation, relative lightness toward black or white."""
    var hue: Int
    var saturation: Int
    var lightness: Int

    def __init__(out self, hue: Int = 180, saturation: Int = 50, lightness: Int = 0):
        self.hue = hue
        self.saturation = saturation
        self.lightness = lightness

    def valid(self) -> Bool:
        return 0 <= self.hue <= 360 and 0 <= self.saturation <= 100 and -100 <= self.lightness <= 100

    def rgb(self, gray: Int) -> UInt32:
        """Build a ramp once per edit. The low byte is reserved for input alpha."""
        assert self.valid() and 0 <= gray <= 255
        var light = Float64(gray*(100-abs(self.lightness))+255*max(0,self.lightness))/100
        var half = min(light,255-light)*Float64(self.saturation)/100
        return hue_rgb(Float64(self.hue)/60,light-half,2*half)
