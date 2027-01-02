"""Streaming lexical subset for ordinary SVG. No DTD, entity or resource handling."""
from .drawing_svg import DrawingSvgSource, DrawingSvgLimits, _Reader
from .svg_image_data import ImageData
from moxi.image_stream import ImageStream
from moxi.jpeg import decode_jpeg
from moxi.pixel_tiles import PixelPlane
from moxi.png import read_png
from .svg_import import SVG_IMPORT_MAX_PATH_BYTES

comptime SVG_INPUT_BYTES = 32*1024*1024


def _space(c: Int) -> Bool:
    return c == 32 or c == 9 or c == 10 or c == 13


def _start(c: Int) -> Bool:
    return 65 <= c <= 90 or 97 <= c <= 122 or c == 95


struct Attributes(Movable):
    # A short ordered list avoids a hash table per shape and preserves XML
    # declaration order. Geometry text is discarded on entry to the element.
    var keys: List[String]
    var values: List[String]

    def __init__(out self):
        self.keys = List[String]()
        self.values = List[String]()

    def index(self, key: String) -> Int:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return i
        return -1

    def get(self, key: String, fallback: String = "") -> String:
        var i = self.index(key)
        return self.values[i] if i >= 0 else fallback


struct Markup[R: DrawingSvgSource](Movable):
    var stream: _Reader[Self.R]
    var c: Int
    var picture: Optional[PixelPlane]

    def __init__(out self, var source: Self.R) raises:
        self.picture = None
        self.stream = _Reader[Self.R](source^,DrawingSvgLimits(max_file_bytes=SVG_INPUT_BYTES))
        self.c = self.stream.next()
        if self.c == 239:
            self.take(239)
            self.take(187)
            self.take(191)

    def advance(mut self) raises:
        if self.c < 0 or (self.c < 32 and not _space(self.c)):
            raise Error("Unexpected EOF or control in SVG")
        self.c = self.stream.next()

    def take(mut self, byte: Int) raises:
        if self.c != byte:
            raise Error("Malformed SVG markup")
        self.advance()

    def space(mut self) raises -> Bool:
        var found = _space(self.c)
        while _space(self.c):
            self.advance()
        return found

    def name(mut self) raises -> String:
        var data = List[UInt8]()
        var prefix = False
        if not _start(self.c):
            raise Error("Missing SVG name")
        while True:
            if self.c == 58 and not prefix:
                prefix = True
                data.append(58)
                self.advance()
                if not _start(self.c):
                    raise Error("Invalid qualified name")
            elif not (_start(self.c) or self.c == 45 or self.c == 46 or 48 <= self.c <= 57):
                break
            if len(data) >= 128:
                raise Error("SVG name cap")
            data.append(UInt8(self.c))
            self.advance()
        return String(from_utf8=data[:])

    def _image(mut self, quote: Int, budget: Int) raises -> PixelPlane:
        for byte in String("data:image/").as_bytes():
            self.take(Int(byte))
        var jpeg = self.c == ord("j")
        var suffix = String("jpeg;base64" if jpeg else "png;base64")
        for byte in suffix.as_bytes():
            self.take(Int(byte))
        if self.c != 44:
            raise Error("Expected inline SVG image data")
        # The stream starts just after the comma. Require the declared
        # decoder to validate the signature and read to the closing quote.
        var data = ImageData(self.stream,quote)
        if jpeg:
            return decode_jpeg(ImageStream(data^),budget)
        return read_png(data^,budget)

    def attributes(mut self, declaration: Bool = False, pixel_budget: Int = -1) raises -> Attributes:
        var result = Attributes()
        while self.space() and _start(self.c):
            var key = self.name()
            if result.index(key) >= 0 or len(result.keys) >= 64:
                raise Error("Duplicate or excessive SVG attributes")
            _ = self.space()
            self.take(61)
            _ = self.space()
            var quote = self.c
            if quote != 34 and quote != 39:
                raise Error("Expected quoted attribute")
            self.advance()
            if pixel_budget >= 0 and (key == "href" or key.endswith(":href")):
                if self.picture:
                    raise Error("Ambiguous SVG image reference")
                self.picture = self._image(quote,pixel_budget)
                self.advance()
                result.keys.append(key^)
                result.values.append(String())
                continue
            var geometry = not declaration and (key == "d" or key == "points")
            var limit = SVG_IMPORT_MAX_PATH_BYTES if geometry else 4096
            var data = List[UInt8]()
            while self.c != quote:
                if self.c == 60 or self.c == 38 or self.c < 0 or len(data) >= limit:
                    raise Error("Unsupported SVG attribute contents or size")
                data.append(UInt8(self.c))
                self.advance()
            self.advance()
            var value = String(from_utf8=data[:])
            if (key == "href" or key.endswith(":href")) and not value.startswith("#"):
                raise Error("External SVG references unsupported")
            if not geometry or ":" in key:
                var lower = value.lower()
                if "moxi.graphics" in lower or "moxi-drawing" in lower or "moxi-ink" in lower:
                    raise Error("Editable SVG requires strict loader")
            result.keys.append(key^)
            result.values.append(value^)
        return result^

    def declaration(mut self) raises:
        self.take(63)
        if self.name() != "xml":
            raise Error("Unsupported processing instruction")
        var attrs = self.attributes(True)
        if not len(attrs.keys) or attrs.keys[0] != "version" or attrs.values[0] != "1.0":
            raise Error("Expected XML 1.0")
        for i in range(1,len(attrs.keys)):
            if i == 1 and attrs.keys[i] == "encoding" and attrs.values[i].lower() == "utf-8":
                continue
            if attrs.keys[i] == "standalone" and (attrs.values[i] == "yes" or attrs.values[i] == "no"):
                continue
            raise Error("Unsupported XML declaration")
        self.take(63)
        self.take(62)

    def skip_text(mut self, comment: Bool) raises:
        # Validate skipped bytes too. Bound any individual text node so a
        # comment cannot require a second whole-file allocation.
        var data = List[UInt8]()
        if comment:
            self.take(33)
            self.take(45)
            self.take(45)
        while comment or self.c != 60:
            if self.c < 0 or len(data) >= 65536 or (not comment and self.c == 38):
                raise Error("Invalid or oversized SVG text")
            if comment and self.c == 45:
                self.advance()
                if self.c == 45:
                    self.advance()
                    self.take(62)
                    break
                data.append(45)
            else:
                data.append(UInt8(self.c))
                self.advance()
        var text = String(from_utf8=data[:])
        if not comment and "]]>" in text:
            raise Error("Invalid SVG character data")
