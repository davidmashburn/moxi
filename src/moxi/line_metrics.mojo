"""Measure one styled scene line in points relative to its alphabetic baseline.

The linked host can provide ink bounds. Headless renderers use deterministic
estimates, and the fixed-cell label font always uses its own drawing metrics.
"""
from std.ffi import external_call
from std.math import round
from std.sys.info import CompilationTarget
from .host_capabilities import CANVAS_ONLY
from .scene_text import SceneTextStyle
from .label_font import LABEL_FONT


@fieldwise_init
struct LineMetrics(ImplicitlyCopyable):
    var advance: Float32
    var cap_height: Float32
    var descent: Float32
    var left: Float32
    var right: Float32
    var above: Float32
    var below: Float32


def measure_scene_line(text: String, style: SceneTextStyle) -> LineMetrics:
    if style.family == LABEL_FONT:
        # label_ink draws a seven-point fixed cell independently of size.
        var width = Float32(text.count_codepoints() * 7)
        return LineMetrics(width, 7, 2, 0, max(Float32(0), width - 2), 7, 0)
    comptime if CompilationTarget.is_macos() and not CANVAS_ONLY:
        # RTLD_DEFAULT on Darwin. Standalone SVG executables omit the host.
        var address = external_call["dlsym", UInt](Int(-2), "moxi_window_measure_axis_line".as_c_string_span().ptr())
        if address:
            comptime Measure = def(UInt, UInt, UInt, Float32, Int32, Int32, UInt) thin -> None
            var measure = Pointer(to=address).unsafe_bitcast[Measure]()[]
            var values = SIMD[DType.float32, 8](0)
            var label = text
            var family = style.family
            var fallback = style.fallback
            measure(UInt(label.as_c_string_span().ptr()), UInt(family.as_c_string_span().ptr()),
                    UInt(fallback.as_c_string_span().ptr()), style.size, Int32(style.weight),
                    Int32(style.italic), UInt(Pointer(to=values)))
            return LineMetrics(values[0], values[1], values[2], values[3], values[4], values[5], values[6])
    # Portable SVG has no resolved browser font. Preserve the preset's numeric
    # estimates and distinguish broad and narrow category glyphs.
    var width: Float32 = 0
    for glyph in text.codepoints():
        var char = String(glyph)
        if char in ".,il ":
            width += 0.278
        elif char in "WM":
            width += 0.944
        elif char == "−":
            width += 0.584
        else:
            width += 0.556
    width *= style.size
    var ascent = round(0.8 * style.size)
    return LineMetrics(width, ascent, style.size - ascent, 0, width, ascent, style.size - ascent)
