"""Inherited presentation values for ordinary SVG, resolved before publication."""
from moxi.compositing import BlendMode
from .svg_import import _PathNumbers, SvgImportTransform
from .svg_geometry import length_value
from .svg_markup import _space
from .stroke_style import CapStyle, StrokeStyle
from .parallel import JoinStyle
from .dashes import DASH_LENGTHS, DashPattern
from std.math import floor
from .studio import PathPaint


def _opacity(value: String) raises -> Float64:
    var p = _PathNumbers(value)
    var x = p.number(False)
    if p.position != value.byte_length() or x < 0 or x > 1:
        raise Error("Invalid SVG opacity")
    return x


def _paint(value: String) raises -> UInt32:
    var s = value.lower()
    var data = s.as_bytes()
    var n = len(data)
    var rgb = UInt32(0)
    if s == "none":
        return 0
    if s.startswith("#") and (n == 4 or n == 7):
        for i in range(1,n):
            var v = Int(data[i])
            if 48 <= v <= 57:
                v -= 48
            elif 97 <= v <= 102:
                v -= 87
            else:
                raise Error("Invalid SVG hexadecimal paint")
            if n == 4:
                rgb = (rgb << 8) | UInt32(v*17)
            else:
                rgb = (rgb << 4) | UInt32(v)
    elif s.startswith("rgb(") and s.endswith(")"):
        var parts = String(from_utf8=data[4:n-1]).split(",")
        if len(parts) != 3:
            raise Error("Expected three SVG color channels")
        for part in parts:
            var digits = String(part.strip())
            if not 1 <= digits.byte_length() <= 3:
                raise Error("Invalid SVG RGB length")
            var channel = 0
            for byte in digits.as_bytes():
                var digit = Int(byte)-48
                if digit < 0 or digit > 9:
                    raise Error("Expected integral SVG RGB")
                channel = 10*channel+digit
            if channel > 255:
                raise Error("SVG channel out of range")
            rgb = (rgb << 8) | UInt32(channel)
    else:
        if s == "black":
            return 0x000000ff
        if s == "silver":
            return 0xc0c0c0ff
        if s == "gray":
            return 0x808080ff
        if s == "grey":
            return 0x808080ff
        if s == "white":
            return 0xffffffff
        if s == "maroon":
            return 0x800000ff
        if s == "red":
            return 0xff0000ff
        if s == "purple":
            return 0x800080ff
        if s == "fuchsia":
            return 0xff00ffff
        if s == "green":
            return 0x008000ff
        if s == "lime":
            return 0x00ff00ff
        if s == "olive":
            return 0x808000ff
        if s == "yellow":
            return 0xffff00ff
        if s == "navy":
            return 0x000080ff
        if s == "blue":
            return 0x0000ffff
        if s == "teal":
            return 0x008080ff
        if s == "aqua":
            return 0x00ffffff
        if s == "orange":
            return 0xffa500ff
        if s == "rebeccapurple":
            return 0x663399ff
        raise Error("Unsupported SVG paint")
    return (rgb << 8) | 255


@fieldwise_init
struct PaintAlpha(ImplicitlyCopyable, Equatable):
    """Precision for resolved SVG paints. Gradient stops have their own decoder."""
    var value: Int
    comptime EXACT = Self(0)
    comptime NEAREST = Self(1)


def _alpha(rgb: UInt32, opacity: Float64, precision: PaintAlpha) raises -> UInt32:
    var a = opacity*255
    var byte = Int(a+0.5)
    if abs(a-Float64(byte)) > 1e-10:
        # A vanishing mark or a newly opaque one can change edit semantics.
        if precision != PaintAlpha.NEAREST or byte == 0 or byte == 255:
            raise Error("SVG opacity cannot be stored at this precision")
    return (rgb & 0xffffff00) | UInt32(byte)


def _dash_array(text: String) raises -> DashPattern:
    var pattern = DashPattern(0,0,0,False)
    if text == "none":
        return pattern
    pattern.count = 0
    var bytes = text.as_bytes()
    var i = 0
    while True:
        var start = i
        while i < len(bytes) and not _space(Int(bytes[i])) and bytes[i] != 44:
            i += 1
        if start == i or pattern.count == DASH_LENGTHS:
            raise Error("Invalid or oversized SVG dash list")
        var value = length_value(String(from_utf8=bytes[start:i]))
        if value < 0:
            raise Error("Negative SVG dash interval")
        pattern.lengths[pattern.count] = value
        pattern.count += 1
        if i == len(bytes):
            return pattern
        while i < len(bytes) and _space(Int(bytes[i])):
            i += 1
        if i < len(bytes) and bytes[i] == 44:
            i += 1
            while i < len(bytes) and _space(Int(bytes[i])):
                i += 1


struct Presentation(ImplicitlyCopyable):
    var fill: UInt32
    var stroke: UInt32
    var fill_alpha: Float64
    var stroke_alpha: Float64
    var width: Float64
    var dashes: DashPattern
    var offset: Float64
    var ends: StrokeStyle
    var even_odd: Bool
    var clip_even_odd: Bool
    var opacity: Float64
    var mode: BlendMode

    def __init__(out self):
        self.fill = 255
        self.even_odd = False
        self.clip_even_odd = False
        self.stroke = 0
        self.fill_alpha = 1
        self.stroke_alpha = 1
        self.width = 1
        self.dashes = DashPattern(0,0,0,False)
        self.offset = 0
        self.ends = StrokeStyle(CapStyle.BUTT,JoinStyle.MITER,4)
        self.opacity = 1
        self.mode = BlendMode.NORMAL

    def apply(mut self, parent: Self, key: String, value: String) raises -> Bool:
        var v = String(value.strip())
        var inherit = v == "inherit"
        if key == "fill":
            self.fill = parent.fill if inherit else _paint(v)
        elif key == "stroke":
            self.stroke = parent.stroke if inherit else _paint(v)
        elif key == "fill-opacity":
            self.fill_alpha = parent.fill_alpha if inherit else _opacity(v)
        elif key == "stroke-opacity":
            self.stroke_alpha = parent.stroke_alpha if inherit else _opacity(v)
        elif key == "mix-blend-mode":
            self.mode = parent.mode if inherit else BlendMode.parse(v)
        elif key == "opacity":
            self.opacity = parent.opacity if inherit else _opacity(v)
        elif key == "stroke-width":
            self.width = parent.width if inherit else length_value(v)
            if self.width <= 0:
                raise Error("Nonpositive SVG stroke width")
        elif key == "stroke-dasharray":
            self.dashes = parent.dashes if inherit else _dash_array(v)
        elif key == "stroke-dashoffset":
            self.offset = parent.offset if inherit else length_value(v)
        elif key == "stroke-linecap":
            if not inherit and v != "round" and v != "butt" and v != "square":
                raise Error("Invalid SVG cap")
            self.ends.cap = parent.ends.cap if inherit else (CapStyle.ROUND if v == "round" else
                            CapStyle.SQUARE if v == "square" else CapStyle.BUTT)
        elif key == "stroke-linejoin":
            if not inherit and v != "round" and v != "miter" and v != "bevel":
                raise Error("Invalid SVG join")
            self.ends.join = parent.ends.join if inherit else (JoinStyle.ROUND if v == "round" else
                             JoinStyle.BEVEL if v == "bevel" else JoinStyle.MITER)
        elif key == "fill-rule" or key == "clip-rule":
            if not inherit and v != "nonzero" and v != "evenodd":
                raise Error("Invalid SVG fill rule")
            if key == "clip-rule":
                self.clip_even_odd = parent.clip_even_odd if inherit else v == "evenodd"
            else:
                self.even_odd = parent.even_odd if inherit else v == "evenodd"
        elif key == "visibility" or key == "display":
            if not inherit and v != ("visible" if key == "visibility" else "inline"):
                raise Error("Hidden SVG content")
        elif key == "stroke-miterlimit":
            self.ends.miter = parent.ends.miter
            if not inherit:
                var p = _PathNumbers(v)
                self.ends.miter = p.number(False)
                if p.position != v.byte_length() or not self.ends.valid():
                    raise Error("Invalid SVG miter limit")
        else:
            return False
        return True

    def pattern(self, matrix: SvgImportTransform) raises -> DashPattern:
        if not self.stroke or not self.dashes.spaced():
            raise Error("Expected a dashed SVG stroke")
        var cycles = self.offset/self.dashes.period()
        if abs(cycles) > 1e9:
            raise Error("SVG dash phase beyond precision limit")
        var phase = cycles-floor(cycles)
        var pattern = self.dashes
        pattern.phase = 0.0 if phase == 1 else phase
        pattern.lengths *= matrix.stroke_scale()
        return pattern

    def resolve(self, matrix: SvgImportTransform, precision: PaintAlpha = PaintAlpha.EXACT) raises -> PathPaint:
        if not self.stroke and not self.fill:
            raise Error("Missing SVG paint")
        var width = Float64(1)
        var border = UInt32(0)
        if self.stroke:
            width = self.width*matrix.stroke_scale()
            if width <= 0 or width > 1e6:
                raise Error("SVG stroke width bound")
            border = _alpha(self.stroke,self.stroke_alpha*self.opacity,precision)
            if not self.fill:
                return PathPaint(border,width,False)
            # Compositing both paints then applying opacity is distinct from
            # multiplying the alphas of two overlapping paints.
            if self.opacity != 1 or not (border & 255):
                raise Error("Unsupported SVG object opacity or invisible outline")
        return PathPaint(_alpha(self.fill,self.fill_alpha*self.opacity,precision),width,True,border)
