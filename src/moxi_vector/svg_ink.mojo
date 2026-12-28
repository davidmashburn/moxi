"""Bounded SVG interchange for editable centerlines and pressure geometry.

Compact numbers use a fixed 0.001 page-unit grid: each independently written
coordinate/radius has approximately <=0.0005 error; the combined construction
has a conservative 0.002 page-unit boundary error bound. Tiny segments,
widths, reversals and sharp turns keep Float64 formatting. Uniform strokes
remain editable centerlines; pressure strokes retain the original quad/discs.
This is an interchange representation; exact editable pressure points belong
in the binary archive. No points are removed or fitted here.
"""
from std.collections import List
from std.math import floor, isfinite, sqrt
from .ink import InkVertex, ink_quad

comptime SVG_INK_GRID = 0.001
comptime SVG_INK_MAX_BYTES = 16 * 1024 * 1024
comptime SVG_INK_MAX_POINTS = 1_000_000


@fieldwise_init
struct SvgInkStats(ImplicitlyCopyable):
    var bytes: Int
    var source_points: Int
    var centerline: Bool
    var exact_fallback: Bool


struct SvgInkWriter(Movable):
    """A capped document builder; failed mark append leaves the page unchanged.

    The live text never exceeds max_bytes. String growth may reserve up to
    roughly twice its live size; append_mark temporarily owns one additional
    capped mark string. Use svg_ink per mark for a streaming sink.
    """
    var text: String
    var max_bytes: Int

    def __init__(out self, max_bytes: Int = SVG_INK_MAX_BYTES) raises:
        if max_bytes < 0 or max_bytes > 256 * 1024 * 1024:
            raise Error("Invalid SVG output bound")
        self.text = String()
        self.max_bytes = max_bytes

    def write(mut self, value: String) raises:
        if value.byte_length() > self.max_bytes - self.text.byte_length():
            raise Error("SVG output bound exceeded")
        self.text += value

    def begin_page(mut self, width: Float64, height: Float64) raises:
        if self.text.byte_length() != 0 or not isfinite(width) or not isfinite(height) or width <= 0 or height <= 0:
            raise Error("Invalid SVG page")
        self.write(String('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ', width, ' ', height, '">\n'))

    def append_mark(mut self, points: List[InkVertex], color: UInt32) raises -> SvgInkStats:
        var stats = _classify(points)
        var fragment = _encode(points, color, stats, self.max_bytes - self.text.byte_length())
        stats.bytes = fragment.byte_length()
        self.write(fragment^)
        return stats

    def finish_page(mut self) raises:
        self.write("</svg>\n")

    def take(mut self) -> String:
        var result = String()
        swap(result, self.text)
        return result^


def _classify(points: List[InkVertex]) raises -> SvgInkStats:
    if len(points) == 0 or len(points) > SVG_INK_MAX_POINTS:
        raise Error("Invalid SVG point count")
    var uniform = True
    var exact = False
    for i in range(len(points)):
        var p = points[i]
        if not isfinite(p.x) or not isfinite(p.y) or not isfinite(p.width) or abs(p.x) > 1e12 or abs(p.y) > 1e12 or p.width < 0 or p.width > 1e6:
            raise Error("Invalid SVG ink vertex")
        uniform = uniform and p.width == points[0].width
        exact = exact or p.width < 0.01 or abs(p.x) > 1e9 or abs(p.y) > 1e9
        if i > 0:
            var dx = p.x-points[i-1].x
            var dy = p.y-points[i-1].y
            var length2 = dx*dx+dy*dy
            exact = exact or length2 < 0.0001
            if i > 1:
                var ax = points[i-1].x-points[i-2].x
                var ay = points[i-1].y-points[i-2].y
                # >=~78 degree turns: retain exact preview geometry.
                exact = exact or ax*dx+ay*dy <= 0.2*sqrt((ax*ax+ay*ay)*length2)
    return SvgInkStats(0, len(points), uniform and len(points)>1, exact)


def _number(value: Float64, exact: Bool) -> String:
    if exact:
        return String(value)
    var scaled = Int(floor(abs(value)*1000 + 0.5))
    var result = String()
    if value < 0 and scaled != 0:
        result += "-"
    result += String(scaled//1000)
    var fraction = scaled%1000
    if fraction:
        result += "."
        result += String(fraction//100)
        if fraction%100:
            result += String((fraction//10)%10)
        if fraction%10:
            result += String(fraction%10)
    return result^


def _xy(x: Float64, y: Float64, exact: Bool) -> String:
    return String(_number(x, exact), " ", _number(y, exact))


def _paint(color: UInt32) -> String:
    # Decimal RGB is accepted by SVG 1.1, including older editors.
    return String("rgb(", color >> 24, ",", (color >> 16)&255, ",", (color >> 8)&255, ")")


def _encode(points: List[InkVertex], color: UInt32, stats: SvgInkStats, max_bytes: Int) raises -> String:
    var out_svg = SvgInkWriter(max_bytes)
    var exact = stats.exact_fallback
    var opacity = String()
    if (color&255) != 255:
        opacity = String(' opacity="', Float64(color&255)/255, '"')
    if stats.centerline:
        out_svg.write(String('<path fill="none" stroke="', _paint(color), '" stroke-width="',
                             _number(points[0].width, exact), '" stroke-linecap="round" stroke-linejoin="round"', opacity, ' d="M'))
        for i in range(len(points)):
            if i == 1:
                out_svg.write("L")
            elif i > 1:
                out_svg.write(" ")
            out_svg.write(_xy(points[i].x, points[i].y, exact))
        out_svg.write('"/>\n')
    else:
        out_svg.write(String('<path fill="', _paint(color), '"', opacity, ' d="'))
        for i in range(len(points)):
            var v = points[i]
            if i > 0:
                var q = ink_quad(points[i-1], v)
                out_svg.write(String("M", _xy(q.a.x, q.a.y, exact), "L", _xy(q.b.x, q.b.y, exact), " ",
                                     _xy(q.c.x, q.c.y, exact), " ", _xy(q.d.x, q.d.y, exact), "Z"))
            var radius = v.width/2
            # Relative endpoints use twice the quantized radius, keeping both
            # half circles concentric even when width straddles a grid cell.
            var rounded_radius = radius
            if not exact:
                rounded_radius = floor(radius*1000+0.5)/1000
            var diameter = 2*rounded_radius
            out_svg.write(String("M", _xy(v.x-rounded_radius, v.y, exact), "a", _xy(rounded_radius, rounded_radius, exact),
                                 " 0 1 1 ", _number(diameter, exact), " 0a", _xy(rounded_radius, rounded_radius, exact),
                                 " 0 1 1 ", _number(-diameter, exact), " 0Z"))
        out_svg.write('"/>\n')
    return out_svg.take()


def svg_ink(points: List[InkVertex], color: UInt32, max_bytes: Int = SVG_INK_MAX_BYTES) raises -> String:
    """One capped <path> fragment, suitable for a streaming SVG file writer."""
    return _encode(points, color, _classify(points), max_bytes)
