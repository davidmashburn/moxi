"""Strict flat OpenRaster layer stacks, in top-to-bottom file order.

Only a manifest is buffered. Do not resolve a source outside the archive,
silently flatten a group or round opacity to an available blend setting.
"""
from moxi.compositing import BlendMode
from moxi.pixel_tiles import MAX_SIDE
from .drawing_svg import DrawingSvgSource
from .studio import LayerStyle, PixelOrigin, MAX_LAYERS
from .svg_markup import Attributes, Markup

comptime MAX_STACK_BYTES = 256*1024
comptime MAX_STACK_LAYERS = MAX_LAYERS-1  # layer zero is the vector base
comptime _MAX_ATTRIBUTE = 4096
comptime _IMAGE = "image"
comptime _STACK = "stack"
comptime _LAYER = "layer"
comptime _NORMAL = "svg:src-over"


@fieldwise_init
struct RasterLayer(Movable):
    var source: String
    var name: String
    var origin: PixelOrigin
    var style: LayerStyle


struct RasterStack(Movable):
    var width: Int
    var height: Int
    var layers: List[RasterLayer]
    var selected: Int

    def __init__(out self, width: Int, height: Int):
        self.width = width
        self.height = height
        self.layers = List[RasterLayer]()
        self.selected = -1


@fieldwise_init
struct _Xml(DrawingSvgSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8,MutAnyOrigin]) -> Int:
        var n = min(len(dest),len(self.data)-self.at)
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def _reference(mut p: Markup[_Xml]) raises -> String:
    # Predefined XML escapes and character references only. No DTDs.
    p.take(38)
    if p.c != 35:
        var name = p.name()
        p.take(59)
        if name == "amp":
            return "&"
        if name == "lt":
            return "<"
        if name == "gt":
            return ">"
        if name == "quot":
            return chr(34)
        if name == "apos":
            return "'"
        raise Error("Unknown XML entity")
    p.advance()
    var base = 10
    if p.c == 120:
        p.advance()
        base = 16
    var value = 0
    while p.c != 59:
        var digit = p.c-48
        if base == 16 and (65 <= p.c <= 70 or 97 <= p.c <= 102):
            digit = (p.c | 32)-87
        elif not 0 <= digit <= 9:
            raise Error("Invalid XML character reference")
        value = value*base+digit
        if value > 0x10FFFF:
            raise Error("Invalid XML character reference")
        p.advance()
    p.take(59)
    if value < 32 or 0xD800 <= value <= 0xDFFF or value == 0xFFFE or value == 0xFFFF:
        raise Error("Unsupported XML character")
    return chr(value)


def _attributes(mut p: Markup[_Xml]) raises -> Attributes:
    var a = Attributes()
    while p.space() and p.c != 62 and p.c != 47:
        var key = p.name()
        if a.index(key) >= 0 or len(a.keys) >= 16:
            raise Error("Duplicate or excessive OpenRaster attributes")
        _ = p.space()
        p.take(61)
        _ = p.space()
        var quote = p.c
        if quote != 34 and quote != 39:
            raise Error("Expected quoted OpenRaster attribute")
        p.advance()
        var data = List[UInt8]()
        while p.c != quote:
            if p.c == 60 or p.c < 32 or len(data) >= _MAX_ATTRIBUTE:
                raise Error("Invalid OpenRaster attribute")
            if p.c == 38:
                var text = _reference(p)
                for b in text.as_bytes():
                    data.append(b)
            else:
                data.append(UInt8(p.c))
                p.advance()
        p.advance()
        if len(data) > _MAX_ATTRIBUTE:
            raise Error("OpenRaster attribute too long")
        a.keys.append(key^)
        var value = String(from_utf8=data[:])
        if chr(0xFFFE) in value or chr(0xFFFF) in value:
            raise Error("Unsupported XML character")
        a.values.append(value^)
    return a^


def _next(mut p: Markup[_Xml], var initial: Bool = False) raises -> Bool:
    """Consume whitespace and comments, then the next opening angle bracket."""
    while True:
        var spaced = p.space()
        if p.c < 0:
            return False
        p.take(60)
        if p.c == 63 and initial and not spaced:
            p.declaration()
        elif p.c == 33:
            p.skip_text(True)
        else:
            return True
        initial = False


def _end(mut p: Markup[_Xml], name: String) raises:
    p.take(47)
    if p.name() != name:
        raise Error("Mismatched OpenRaster element")
    _ = p.space()
    p.take(62)


def _integer(s: String) raises -> Int:
    var data = s.as_bytes()
    var at = 0
    if len(data) and (data[0] == 45 or data[0] == 43):
        at += 1
    if at == len(data):
        raise Error("Missing OpenRaster integer")
    var value = 0
    for i in range(at,len(data)):
        var digit = Int(data[i])-48
        if not 0 <= digit <= 9:
            raise Error("Invalid OpenRaster integer")
        value = 10*value+digit
        if value > MAX_SIDE:
            raise Error("OpenRaster dimension or offset limit")
    return -value if data[0] == 45 else value


def _opacity(s: String) raises -> Int:
    # Ink stores positive whole percentages. Refuse extra precision even
    # if it is too small to affect a floating-point conversion.
    var point = False
    var scale = 100
    var result = 0
    for b in s.as_bytes():
        if b == 46 and not point:
            point = True
            continue
        var digit = Int(b)-48
        if point:
            scale //= 10
        if not 0 <= digit <= 9 or (not scale and digit):
            raise Error("Unsupported OpenRaster opacity")
        if not point:
            result *= 10
        result += digit*scale
        if result > 100:
            raise Error("Invalid OpenRaster opacity")
    if not result:
        raise Error("Zero or missing OpenRaster opacity")
    return result


def _blend(s: String) raises -> BlendMode:
    if s == _NORMAL:
        return BlendMode.NORMAL
    if not s.startswith("svg:"):
        raise Error("Unsupported OpenRaster composite operator")
    var mode = BlendMode.parse(String(from_utf8=s.as_bytes()[4:]))
    if mode == BlendMode.NORMAL:
        raise Error("Invalid OpenRaster composite operator")
    return mode


def _flag(a: Attributes, key: String) raises -> Bool:
    var value = a.get(key,"false")
    if value != "true" and value != "false":
        raise Error("Invalid OpenRaster flag")
    return value == "true"


def _layer(mut stack: RasterStack, a: Attributes) raises:
    if len(stack.layers) >= MAX_STACK_LAYERS:
        raise Error("Too many OpenRaster layers")
    for key in a.keys:
        if (key != "src" and key != "name" and key != "x" and key != "y"
                and key != "opacity" and key != "visibility" and key != "composite-op"
                and key != "selected" and key != "edit-locked"):
            raise Error("Unsupported OpenRaster layer attribute")
    var src = a.get("src")
    if (not src.startswith("data/") or not src.endswith(".png")
            or "//" in src or "/../" in src or "/./" in src or "\\" in src or ":" in src
            or src.byte_length() > 512):
        raise Error("Expected an embedded OpenRaster PNG layer")
    for i in range(len(stack.layers)):
        if stack.layers[i].source == src:
            raise Error("Shared OpenRaster layer images unsupported")
    var visibility = a.get("visibility","visible")
    if visibility != "visible" and visibility != "hidden":
        raise Error("Invalid OpenRaster visibility")
    var style = LayerStyle(visibility == "visible",_flag(a,"edit-locked"),
        _opacity(a.get("opacity","1")),_blend(a.get("composite-op",_NORMAL)))
    if _flag(a,"selected"):
        if stack.selected >= 0:
            raise Error("Multiple selected OpenRaster layers")
        stack.selected = len(stack.layers)
    var origin = PixelOrigin(_integer(a.get("x","0")),_integer(a.get("y","0")))
    stack.layers.append(RasterLayer(src^,a.get("name"),origin,style))


def read_stack(var data: List[UInt8]) raises -> RasterStack:
    if len(data) > MAX_STACK_BYTES:
        raise Error("OpenRaster manifest size limit")
    var p = Markup(_Xml(data^,0))
    if not _next(p,True) or p.name() != _IMAGE:
        raise Error("Missing OpenRaster image")
    var a = _attributes(p)
    for key in a.keys:
        if key != "w" and key != "h" and key != "version":
            raise Error("Unsupported OpenRaster image attribute")
    if a.index("version") >= 0:
        var version = a.get("version")
        if (not version.startswith("0.0.") or version.byte_length() != 5
                or not 49 <= Int(version.as_bytes()[4]) <= 54):
            raise Error("Unsupported OpenRaster version")
    var result = RasterStack(_integer(a.get("w")),_integer(a.get("h")))
    if result.width < 1 or result.height < 1:
        raise Error("Expected positive OpenRaster dimensions")
    p.take(62)
    if not _next(p) or p.name() != _STACK:
        raise Error("Missing OpenRaster root stack")
    _ = p.space()
    p.take(62)
    while _next(p) and p.c != 47:
        if p.name() != _LAYER:
            raise Error("Only flat PNG layers supported")
        _layer(result,_attributes(p))
        if p.c == 47:
            p.advance()
            p.take(62)
        else:
            p.take(62)
            _ = _next(p)
            _end(p,_LAYER)
    _end(p,_STACK)
    _ = _next(p)
    _end(p,_IMAGE)
    if _next(p) or not len(result.layers):
        raise Error("Empty or trailing OpenRaster content")
    return result^
