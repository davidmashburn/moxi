"""Relative hue, saturation and lightness on encoded RGB bytes."""
from .hue import hue_rgb, hue_sector, rounded_byte


def _shift(value: Float64, limit: Float64, percent: Int) -> Float64:
    # Move toward the nearest requested endpoint, preserving exact zero edits.
    var extent = value if percent < 0 else limit-value
    return value+extent*Float64(percent)/100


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
        return rounded_byte(new_light)*0x01010100
    var chroma = hi-lo
    var sat = chroma/(255-abs(2*light-255))
    var amplitude = _shift(sat,1,saturation)*(255-abs(2*new_light-255))
    var sector = hue_sector(r,g,b,hi,chroma)+Float64(hue)/60
    return hue_rgb(sector,new_light-amplitude/2,amplitude)
