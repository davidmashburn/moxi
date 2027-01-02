"""Hue shared by sRGB adjustments and directional gradient ramps."""


def rounded_byte(value: Float64) -> UInt32:
    # The small epsilon resolves binary roundoff at exact half-byte ties.
    return UInt32(Int(min(255.0,max(0.0,value))+0.5000000001))


def hue_sector(r: Float64, g: Float64, b: Float64, hi: Float64, chroma: Float64) -> Float64:
    """Hue in sixths of a turn, starting at red. Gray uses red's angle."""
    if chroma == 0:
        return 0
    if hi == r:
        return (g-b)/chroma
    return 2+(b-r)/chroma if hi == g else 4+(r-g)/chroma


def hue_rgb(angle: Float64, base: Float64, amplitude: Float64) -> UInt32:
    """Pack three component ramps 120 degrees apart, leaving alpha clear."""
    var sector = angle
    if sector < 0:
        sector += 6
    elif sector >= 6:
        sector -= 6
    var red = base+amplitude*min(1.0,max(0.0,abs(sector-3)-1))
    var green = base+amplitude*min(1.0,max(0.0,2-abs(sector-2)))
    var blue = base+amplitude*min(1.0,max(0.0,2-abs(sector-4)))
    return (rounded_byte(red)<<24) | (rounded_byte(green)<<16) | (rounded_byte(blue)<<8)
