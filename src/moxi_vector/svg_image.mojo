"""Fit an SVG image viewport to the document pixel grid."""
from std.math import abs, floor
from moxi.pixel_tiles import MAX_SIDE
from .svg_geometry import length_value, transform
from .svg_import import SvgImportTransform
from .svg_markup import Attributes, _space


@fieldwise_init
struct ImagePlacement(ImplicitlyCopyable, Equatable):
    var x: Int
    var y: Int
    var width: Int
    var height: Int


def _whole(value: Float64) raises -> Int:
    if not abs(value) <= Float64(MAX_SIDE)+1:
        raise Error("SVG image outside coordinate range")
    var pixel = floor(value+0.5)
    # Fitted edges may differ by a few ulps after unit conversion.
    if abs(value-pixel) > 1e-9 or abs(pixel) > Float64(MAX_SIDE):
        raise Error("Expected whole SVG image pixels")
    return Int(pixel)


def _alignment(text: String) raises -> Tuple[Float64,Float64]:
    # The default is xMidYMid meet. Slice needs clipping, which an
    # independent, unmasked pixel layer cannot express.
    var data = text.as_bytes()
    var end = 0
    while end < len(data) and not _space(Int(data[end])):
        end += 1
    var align = String(from_utf8=data[:end])
    var mode = String(String(from_utf8=data[end:]).strip())
    if mode != "" and mode != "meet":
        raise Error("Unsupported SVG image fit")
    if align == "none":
        return -1.0,-1.0
    if (end != 8 or not (align.startswith("xMin") or align.startswith("xMid") or align.startswith("xMax"))
            or not (align.endswith("YMin") or align.endswith("YMid") or align.endswith("YMax"))):
        raise Error("Invalid SVG image alignment")
    var x = 0.0 if align.startswith("xMin") else 1.0 if align.startswith("xMax") else 0.5
    var y = 0.0 if align.endswith("YMin") else 1.0 if align.endswith("YMax") else 0.5
    return x,y


def image_placement(a: Attributes, parent: SvgImportTransform,
                    width: Int, height: Int) raises -> ImagePlacement:
    """Fit in local user units first. An ancestor may stretch the result."""
    var m = parent
    if a.index("transform") >= 0:
        m = transform(m,a.get("transform"))
    if not m.valid() or m.a <= 0 or m.d <= 0 or m.b != 0 or m.c != 0:
        raise Error("Expected a positive axis-aligned SVG image transform")
    var x = length_value(String(a.get("x","0").strip()))
    var y = length_value(String(a.get("y","0").strip()))
    var w = length_value(String(a.get("width").strip()))
    var h = length_value(String(a.get("height").strip()))
    if w <= 0 or h <= 0 or width <= 0 or height <= 0:
        raise Error("Invalid SVG image dimensions")
    var ax: Float64
    var ay: Float64
    ax,ay = _alignment(String(a.get("preserveAspectRatio","xMidYMid meet").strip()))
    if ax >= 0:
        var scale = min(w/Float64(width),h/Float64(height))
        var fw = scale*Float64(width)
        var fh = scale*Float64(height)
        x += (w-fw)*ax
        y += (h-fh)*ay
        w = fw
        h = fh
    var cols = _whole(w*m.a)
    var rows = _whole(h*m.d)
    if cols <= 0 or rows <= 0:
        raise Error("Empty SVG image")
    return ImagePlacement(_whole(x*m.a+m.e),_whole(y*m.d+m.f),cols,rows)
