"""Per-channel color temperature correction in linear sRGB."""
from .srgb import linear_srgb, srgb_byte


# Below 2000 K, blue approaches zero and then leaves the sRGB gamut.
comptime MIN_K = 2000
comptime MAX_K = 12000
comptime DEFAULT_K = 6500


def _illuminant(kelvin: Int) -> Tuple[Float64,Float64,Float64]:
    """Planckian white, normalized to unit luminance.

    Krystek (1985), doi:10.1002/col.5080100109, with temperature in
    thousands of kelvin. Invert CIE 1960 u,v at Y=1, then use the
    XYZ to linear sRGB matrix in CSS Color 4, Sample code for color
    conversions. These primaries keep all three terms positive over
    the accepted interval.
    """
    var t = Float64(kelvin)/1000
    var u = ((0.860117757+t*(0.154118254+0.128641212*t)) /
             (1+t*(0.842420235+0.708145163*t)))
    var v = ((0.317398726+t*(0.0422806245+0.0420481691*t)) /
             (1+t*(-0.0289741816+0.161456053*t)))
    var x = 1.5*u/v
    var z = 2/v-5-x/3
    var red = (12831*x-1974*z)/3959-Float64(329)/214
    var green = (1648619-851781*x+36519*z)/878810
    var blue = (705*x-2585)/12673+705*z/667
    return red,green,blue


struct PixelTemperature(ImplicitlyCopyable, Equatable):
    var original: Int
    var intended: Int

    def __init__(out self, original: Int = DEFAULT_K, intended: Int = DEFAULT_K):
        self.original = original
        self.intended = intended

    def valid(self) -> Bool:
        return MIN_K <= self.original <= MAX_K and MIN_K <= self.intended <= MAX_K

    def append_curves(self, mut table: List[Int]) raises:
        """Store blue first, matching the packed channel order above alpha."""
        if not self.valid():
            raise Error("Invalid color temperature")
        var r1,g1,b1 = _illuminant(self.original)
        var r2,g2,b2 = _illuminant(self.intended)
        for gain in [b1/b2,g1/g2,r1/r2]:
            for i in range(256):
                table.append(srgb_byte(gain*linear_srgb(UInt32(i))))
