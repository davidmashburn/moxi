"""Decode a quoted image data URL without buffering the attribute or the file."""
from moxi.image_stream import ImageSource
from .drawing_svg import DrawingSvgSource, _Reader


def _digit(c: Int) raises -> Int:
    if 65 <= c <= 90:
        return c-65
    if 97 <= c <= 122:
        return c-97+26
    if 48 <= c <= 57:
        return c-48+52
    if c == 43:
        return 62
    if c == 47:
        return 63
    raise Error("Invalid SVG image data")


struct ImageData[R: DrawingSvgSource, origin: MutOrigin](ImageSource):
    """Borrow the XML reader just after the comma. Consume the closing quote.

    Allow XML whitespace between Base64 digits. Require RFC 4648 padding,
    including zero residual bits, and let the image decoder check exact EOF.
    """
    var source: Pointer[_Reader[Self.R], Self.origin]
    var quote: Int
    var bits: Int
    var count: Int
    var pads: Int
    var done: Bool

    def __init__(out self, ref[Self.origin] source: _Reader[Self.R], quote: Int):
        self.source = Pointer(to=source)
        self.quote = quote
        self.bits = 0
        self.count = 0
        self.pads = 0
        self.done = False

    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = 0
        while not self.done and n < len(data):
            var c = self.source[].next()
            if c == self.quote:
                if self.bits or self.count != 2*self.pads:
                    raise Error("Invalid SVG image padding")
                self.done = True
            elif c == 32 or c == 9 or c == 10 or c == 13:
                continue
            elif c == 61 and self.pads < 2:
                self.pads += 1
            elif self.pads:
                raise Error("Unexpected data after SVG image padding")
            else:
                self.bits = (self.bits << 6) | _digit(c)
                self.count += 6
                if self.count >= 8:
                    self.count -= 8
                    data[n] = UInt8(self.bits >> self.count)
                    self.bits &= (1 << self.count)-1
                    n += 1
        return n
