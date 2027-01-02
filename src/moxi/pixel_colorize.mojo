"""Tint straight RGB using the same encoded Rec. 709 luma as Grayscale."""


def _component(light: Int, spread: Int, ramp: Int) -> UInt32:
    # Lightness is in hundredths of a byte, saturation in percent and
    # each linear hue segment spans 60 degrees. Round just once. The
    # largest intermediate (153,300,000) also fits a signed wasm32 Int.
    var scaled = light*6000+spread*(2*min(60,max(0,ramp))-60)
    return UInt32((scaled+300000)//600000)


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
        # V1 recovery reproduces these integer HSL ramps from settings.
        var light = gray*(100-abs(self.lightness))+255*max(0,self.lightness)
        var spread = min(light,25500-light)*self.saturation
        var r = _component(light,spread,abs(self.hue-180)-60)
        var g = _component(light,spread,120-abs(self.hue-120))
        var b = _component(light,spread,120-abs(self.hue-240))
        return (r << 24) | (g << 16) | (b << 8)
