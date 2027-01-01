"""Straight sRGB RGBA8 source-over for pixel layer previews.

Use the isolated group equations and blend functions in W3C Compositing
and Blending Level 1, sections 6 and 10. Keep coverage in integer units
of 1/(255*255*100) until the final conversion back to straight color.
"""
from std.math import abs, sqrt
from .compositing import BlendMode

comptime _RGB = SIMD[DType.float64,4]
comptime _FULL = 255*100


def _rgb(p: UInt32) -> _RGB:
    return _RGB(Float64(p >> 24),Float64((p >> 16) & 255),
                Float64((p >> 8) & 255),0.0)/255.0


def _light(c: _RGB) -> Float64:
    return 0.30*c[0]+0.59*c[1]+0.11*c[2]


def _low(c: _RGB) -> Float64:
    return min(c[0],min(c[1],c[2]))


def _high(c: _RGB) -> Float64:
    return max(c[0],max(c[1],c[2]))


def _set_light(c: _RGB, light: Float64) -> _RGB:
    var result = c+(light-_light(c))
    var low = _low(result)
    var high = _high(result)
    if low < 0:
        return light+(result-light)*(light/(light-low))
    if high > 1:
        return light+(result-light)*((1-light)/(high-light))
    return result


def _set_range(c: _RGB, other: _RGB) -> _RGB:
    var low = _low(c)
    var span = _high(c)-low
    if span == 0:
        return _RGB(0)
    return (c-low)*((_high(other)-_low(other))/span)


def _hard(b: Float64, s: Float64) -> Float64:
    if s <= 0.5:
        return 2*b*s
    return 1-2*(1-b)*(1-s)


def _channel(b: Float64, s: Float64, mode: BlendMode) -> Float64:
    if mode == BlendMode.OVERLAY:
        return _hard(s,b)
    if mode == BlendMode.DARKEN:
        return min(b,s)
    if mode == BlendMode.LIGHTEN:
        return max(b,s)
    if mode == BlendMode.COLOR_DODGE:
        if b == 0:
            return 0
        return 1.0 if s == 1 else min(1.0,b/(1-s))
    if mode == BlendMode.COLOR_BURN:
        if b == 1:
            return 1
        return 0.0 if s == 0 else 1-min(1.0,(1-b)/s)
    if mode == BlendMode.SOFT_LIGHT:
        if s <= 0.5:
            return b-(1-2*s)*b*(1-b)
        var d = ((16*b-12)*b+4)*b if b <= 0.25 else sqrt(b)
        return b+(2*s-1)*(d-b)
    if mode == BlendMode.HARD_LIGHT:
        return _hard(b,s)
    return abs(b-s)  # Difference


def _blend(b: _RGB, s: _RGB, mode: BlendMode) -> _RGB:
    if mode == BlendMode.MULTIPLY:
        return b*s
    if mode == BlendMode.SCREEN:
        return b+s-b*s
    if mode == BlendMode.EXCLUSION:
        return b+s-2*b*s
    if mode == BlendMode.HUE:
        return _set_light(_set_range(s,b),_light(b))
    if mode == BlendMode.SATURATION:
        return _set_light(_set_range(b,s),_light(b))
    if mode == BlendMode.COLOR:
        return _set_light(s,_light(b))
    if mode == BlendMode.LUMINOSITY:
        return _set_light(b,_light(s))
    var result = _RGB(0)
    comptime for i in range(3):
        result[i] = _channel(b[i],s[i],mode)
    return result


struct PixelComposite(ImplicitlyCopyable):
    """Validate once before applying a whole-percent opacity to a layer."""
    # Validated byte codes also fit the fixed-size filter stages.
    var _mode: UInt8
    var _opacity: UInt8

    def __init__(out self, mode: BlendMode, opacity: Int) raises:
        if not mode.valid() or not 0 <= opacity <= 100:
            raise Error("Invalid pixel blend mode or opacity")
        self._mode = UInt8(mode.value)
        self._opacity = UInt8(opacity)

    def filter_rgb(self, before: UInt32, filtered: UInt32) -> UInt32:
        """Blend two colors of the same pixel without adding coverage.

        Both arguments carry straight RGB. Only the original alpha matters.
        Leave hidden RGB untouched, even if the filter supplies opaque color.
        """
        var alpha = before & 255
        if not alpha or not self._opacity:
            return before
        var rgb = self.over(before | 255,filtered | 255)
        return (rgb & 0xFFFFFF00) | alpha

    def over(self, back: UInt32, source: UInt32) -> UInt32:
        var mode = BlendMode(Int(self._mode))
        var opacity = Int(self._opacity)
        var sa = Int(source & 255)*opacity
        if not sa:
            return back
        var ba = Int(back & 255)
        var behind = ba*(_FULL-sa)
        var coverage = sa*255+behind
        var result = UInt32((coverage+_FULL//2)//_FULL)
        if not ba or (sa == _FULL and mode == BlendMode.NORMAL):
            return (source & 0xFFFFFF00) | result
        if mode == BlendMode.NORMAL:
            comptime for i in range(3):
                comptime shift = UInt32(24-8*i)
                var b = Int((back >> shift) & 255)
                var s = Int((source >> shift) & 255)
                result |= UInt32((b*behind+s*sa*255+coverage//2)//coverage) << shift
            return result
        var bg = _rgb(back)
        var fg = _rgb(source)
        var both = _blend(bg,fg,mode)
        var color = (bg*Float64(behind)+fg*Float64(sa*(255-ba))+both*Float64(sa*ba))*(255.0/Float64(coverage))
        comptime for i in range(3):
            result |= UInt32(min(255,max(0,Int(color[i]+0.5)))) << UInt32(24-8*i)
        return result
