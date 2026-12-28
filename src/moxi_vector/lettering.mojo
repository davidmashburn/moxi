"""Single-line lettering for conversion to one portable filled path.

The source advances and control points use thousandths of an em. Keep this
temporary layout independent of page scale and of the document's undo log.
"""
from .lettering_data import EXTRA_LETTERS, LETTER_INDEX, LETTER_SHAPES
from .bezier import BezierPath
from .svg_import import import_svg_path, SvgImportTransform
from .studio import MAX_PATH_KNOTS

comptime MAX_LETTERS = 64
comptime EM = 1000
comptime TRACK_MIN = -100
comptime TRACK_MAX = 300


struct Baseline(ImplicitlyCopyable, Equatable):
    var value: Int

    def __init__(out self, value: Int):
        self.value = value

    comptime START = Self(0)
    comptime CENTER = Self(1)
    comptime END = Self(2)


def glyph_index(code: Int) -> Int:
    if 32 <= code <= 126:
        return code-32
    if 160 <= code <= 383:
        return 95+code-160
    var i = 319
    var extra = String(EXTRA_LETTERS)
    for c in extra.codepoints():
        if ord(String(c)) == code:
            return i
        i += 1
    return -1


def _digits(bytes: Span[UInt8, _], start: Int, count: Int) -> Int:
    var value = 0
    for i in range(start,start+count):
        value = value*10+Int(bytes[i])-48
    return value


@fieldwise_init
struct Letter(ImplicitlyCopyable):
    var first: Int
    var end: Int
    var origin: Int
    var advance: Int


def _append(mut path: BezierPath, glyph: BezierPath) raises:
    var start = path.count()
    for i in range(glyph.count()):
        var k = glyph._knots[i]
        var last = k.loop != 0 or i+1 == glyph.count()
        k.loop = 0
        # A closed CFF cubic may explicitly return to the initial anchor.
        # Fold its incoming control into the seam for clean node editing.
        if (last and path.count() >= start+2 and k.x == path._knots[start].x
                and k.y == path._knots[start].y):
            path._knots[start].in_x = k.in_x
            path._knots[start].in_y = k.in_y
        else:
            path.append_knot(k)
        if last:
            path.close_loop(start)
            start = path.count()


struct Lettering(Movable):
    var path: BezierPath
    var letters: List[Letter]
    var advance: Int

    def __init__(out self):
        self.path = BezierPath(MAX_PATH_KNOTS)
        self.letters = List[Letter]()
        self.advance = 0

    def offset(self, alignment: Baseline) -> Float64:
        return Float64(self.advance)*Float64(alignment.value)/2

    def placed(self, x: Float64, y: Float64, size: Float64, alignment: Baseline) raises -> BezierPath:
        if not (self.path.count() and size >= 1 and size <= 10000 and 0 <= alignment.value <= 2):
            raise Error("Invalid lettering placement")
        var scale = size/EM
        var left = x-self.offset(alignment)*scale
        var result = BezierPath(MAX_PATH_KNOTS)
        for source in self.path._knots:
            var k = source
            k.x = left+k.x*scale
            k.y = y+k.y*scale
            k.in_x = left+k.in_x*scale
            k.in_y = y+k.in_y*scale
            k.out_x = left+k.out_x*scale
            k.out_y = y+k.out_y*scale
            result.append_knot(k)
        result.set_closed(True)
        return result^


def lettering(text: String, tracking: Int = 0) raises -> Lettering:
    if not TRACK_MIN <= tracking <= TRACK_MAX or text.byte_length() > MAX_LETTERS*4:
        raise Error("Lettering limits")
    var index = StringSlice(LETTER_INDEX)
    var shapes = StringSlice(LETTER_SHAPES)
    var line = Lettering()
    for c in text.codepoints():
        var row = glyph_index(ord(String(c)))
        if row < 0 or len(line.letters) >= MAX_LETTERS:
            raise Error("Missing glyph or too many letters")
        var begin = _digits(index.as_bytes(),6*row,6)
        var end = _digits(index.as_bytes(),6*row+6,6)-1
        var advance = _digits(shapes.as_bytes(),begin,4)
        var origin = line.advance+(tracking if len(line.letters) else 0)
        var first = line.path.count()
        if end > begin+4:
            var data = String(from_utf8=shapes.as_bytes()[begin+4:end])
            var m = SvgImportTransform(1,0,0,-1,Float64(origin),0)
            var glyph = import_svg_path(data,m,True,MAX_PATH_KNOTS)
            _append(line.path,glyph)
        line.letters.append(Letter(first,line.path.count(),origin,advance))
        line.advance = origin+advance
    var n = line.path.count()
    if not n:
        raise Error("No visible letters")
    if line.path._knots[n-1].loop == Int32(n):
        line.path._knots[n-1].loop = 0
    line.path.set_closed(True)
    line.path.validate_loops()
    return line^
