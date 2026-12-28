"""Relative HSL edits on a snapshot of Palette's RGB assignments."""
from .palette import Palette


def _shift(value: Float64, limit: Float64, percent: Int) -> Float64:
    # Move toward the nearest requested endpoint, preserving exact zero edits.
    var extent = value if percent < 0 else limit-value
    return value+extent*Float64(percent)/100


def _channel(value: Float64) -> UInt32:
    # The small epsilon resolves binary roundoff at exact half-byte ties.
    return UInt32(Int(min(255.0,max(0.0,value))+0.5000000001))


def adjust_rgb(rgb: UInt32, hue: Int, saturation: Int, lightness: Int) -> UInt32:
    """Hue in ±180 degrees, other adjustments in ±100 percent. Alpha stays out."""
    if not (hue or saturation or lightness):
        return rgb
    var r = Float64(rgb >> 24)
    var g = Float64((rgb >> 16) & 255)
    var b = Float64((rgb >> 8) & 255)
    var hi = max(r,max(g,b))
    var lo = min(r,min(g,b))
    var light = (hi+lo)/2
    var new_light = _shift(light,255,lightness)
    if hi == lo:
        return _channel(new_light)*0x01010100
    var chroma = hi-lo
    var sat = chroma/(255-abs(2*light-255))
    var amplitude = _shift(sat,1,saturation)*(255-abs(2*new_light-255))
    var sector = (g-b)/chroma
    if hi != r:
        sector = 2+(b-r)/chroma if hi == g else 4+(r-g)/chroma
    sector += Float64(hue)/60
    if sector < 0:
        sector += 6
    elif sector >= 6:
        sector -= 6
    var base = new_light-amplitude/2
    # The three HSL component ramps are 120 degrees apart.
    var red = base+amplitude*min(1.0,max(0.0,abs(sector-3)-1))
    var green = base+amplitude*min(1.0,max(0.0,2-abs(sector-2)))
    var blue = base+amplitude*min(1.0,max(0.0,2-abs(sector-4)))
    return (_channel(red)<<24) | (_channel(green)<<16) | (_channel(blue)<<8)


struct Harmony(Movable):
    var baseline: List[UInt32]
    var hue: Int
    var saturation: Int
    var lightness: Int

    def __init__(out self, mapping: Palette):
        self.baseline = List[UInt32](capacity=len(mapping.rows))
        for row in mapping.rows:
            self.baseline.append(row.target)
        self.hue = 0
        self.saturation = 0
        self.lightness = 0

    def update(self, mut mapping: Palette, only: Int = -1):
        # Assign from the snapshot even for rows leaving the active scope.
        # This also keeps two identical replacements independently editable.
        assert len(self.baseline) == len(mapping.rows)
        for i in range(len(mapping.rows)):
            var color = self.baseline[i]
            if not mapping.rows[i].pinned and (only < 0 or i == only):
                color = adjust_rgb(color,self.hue,self.saturation,self.lightness)
            mapping.rows[i].target = color
