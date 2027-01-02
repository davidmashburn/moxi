"""Selection predicates on authored paint, independent of screen scale and position."""
from .studio import Studio, Mark, RGB_MASK
from .gradient import Gradient


@fieldwise_init
struct Attribute(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime RGB = Self(0)
    comptime FILL = Self(1)
    comptime STROKE = Self(2)
    comptime WEIGHT = Self(3)
    comptime OPACITY = Self(4)
    comptime KIND = Self(5)
    comptime PAINT = Self(6)


@fieldwise_init
struct MatchSet(ImplicitlyCopyable, Equatable):
    """Properties a candidate must share with one reference mark."""
    var bits: Int

    @staticmethod
    def single(attr: Attribute) -> Self:
        if not 0 <= attr.value <= Attribute.PAINT.value:
            return Self(0)
        return Self(1 << attr.value)

    def has(self, attr: Attribute) -> Bool:
        return (self.bits & Self.single(attr).bits) != 0

    def toggled(self, attr: Attribute) -> Self:
        return Self(self.bits ^ Self.single(attr).bits)


@fieldwise_init
struct ObjectKind(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime INK = Self(0)
    comptime SHAPE = Self(1)
    comptime PATH = Self(2)

    @staticmethod
    def of(mark: Mark) -> Self:
        if mark.curve >= 0:
            return Self.PATH
        return Self.SHAPE if mark.filled else Self.INK


def stroke_color(book: Studio, mark: Mark) -> UInt32:
    if not mark.filled:
        return mark.color
    if mark.curve >= 0:
        return book.curve_info[Int(mark.curve)].outline
    return 0


def weight(book: Studio, mark: Mark) -> Float64:
    # Neither pressure samples nor the placeholder width of a fill
    # without a border is an authored, fixed stroke weight.
    if mark.curve < 0:
        return 0
    ref info = book.curve_info[Int(mark.curve)]
    return info.width if not mark.filled or info.outline else 0


def gradient(book: Studio, mark: Mark) -> Gradient:
    if mark.filled and mark.curve >= 0:
        return book.gradients.get(Int(mark.curve))
    return Gradient()


comptime MAX_TOLERANCE = 255
comptime WEIGHT_STEP = Float64(0.25)
comptime MAX_WEIGHT_STEPS = 256


def _within_rgb(a: UInt32, b: UInt32, tolerance: Int) -> Bool:
    if tolerance == 0:
        return (a & RGB_MASK) == (b & RGB_MASK)
    # Compare encoded channels independently. Convert to signed integers
    # before subtraction so black and white can never wrap into neighbors.
    return (abs(Int(a >> 24) - Int(b >> 24)) <= tolerance
            and abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)) <= tolerance
            and abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)) <= tolerance)


struct PaintReference(ImplicitlyCopyable):
    var primary: UInt32
    var kind: ObjectKind
    var filled: Bool
    var stroke: UInt32
    var width: Float64
    var ramp: Gradient

    def __init__(out self, primary: UInt32):
        self.primary = primary
        self.kind = ObjectKind.INK
        self.filled = False
        self.stroke = primary
        self.width = 0
        self.ramp = Gradient()

    def __init__(out self, book: Studio, slot: Int):
        ref mark = book.marks[slot]
        self.primary = mark.color
        self.kind = ObjectKind.of(mark)
        self.filled = mark.filled
        self.stroke = stroke_color(book,mark)
        self.width = weight(book,mark)
        self.ramp = gradient(book,mark)

    def supports(self, attr: Attribute) -> Bool:
        if attr == Attribute.FILL:
            return self.filled
        if attr == Attribute.STROKE:
            return not self.filled or self.stroke != 0
        if attr == Attribute.WEIGHT:
            return self.width > 0
        if attr == Attribute.PAINT:
            return self.kind != ObjectKind.INK
        return attr == Attribute.RGB or attr == Attribute.OPACITY or attr == Attribute.KIND

    def supports_all(self, properties: MatchSet) -> Bool:
        if not 0 < properties.bits < (1 << (Attribute.PAINT.value+1)):
            return False
        for i in range(Attribute.PAINT.value+1):
            if properties.has(Attribute(i)) and not self.supports(Attribute(i)):
                return False
        return True

    @always_inline
    def matches_all(self, book: Studio, slot: Int, properties: MatchSet, tolerance: Int,
                    weight_tolerance: Float64) -> Bool:
        # The scan validates the set once. Reject simple mismatches before
        # visiting the gradient table for a fill or exact paint comparison.
        if properties == MatchSet.single(Attribute.RGB):
            return self.matches(book,slot,Attribute.RGB,tolerance)
        if properties.has(Attribute.KIND) and not self.matches(book,slot,Attribute.KIND):
            return False
        # Exact paint already requires every other supported paint
        # property. A filled shape and a filled path can share paint,
        # so keep the kind check above independent.
        if properties.has(Attribute.PAINT):
            return self.matches(book,slot,Attribute.PAINT)
        if properties.has(Attribute.OPACITY) and not self.matches(book,slot,Attribute.OPACITY,tolerance):
            return False
        if (properties.has(Attribute.RGB) and not properties.has(Attribute.FILL)
                and not self.matches(book,slot,Attribute.RGB,tolerance)):
            return False
        if properties.has(Attribute.WEIGHT) and not self.matches(book,slot,Attribute.WEIGHT,tolerance,weight_tolerance):
            return False
        if properties.has(Attribute.STROKE) and not self.matches(book,slot,Attribute.STROKE,tolerance):
            return False
        if properties.has(Attribute.FILL) and not self.matches(book,slot,Attribute.FILL,tolerance):
            return False
        return True

    def same_ramp(self, book: Studio, mark: Mark, tolerance: Int = 0) -> Bool:
        # Compare the authored swatch sequence, stop spacing and fades.
        # A translated, resized or rotated copy should still match.
        if not self.ramp.end:
            return mark.curve < 0 or Int(mark.curve) not in book.gradients.rows
        var other = gradient(book,mark)
        if not other.end or self.ramp.radial != other.radial:
            return False
        if tolerance == 0:
            return self.ramp.end == other.end and self.ramp.stops == other.stops
        var n = self.ramp.stops.count()
        if (n != other.stops.count() or self.ramp.stops.fades != other.stops.fades
                or not _within_rgb(self.ramp.end, other.end, tolerance)):
            return False
        for i in range(n):
            if (self.ramp.stops.offsets[i] != other.stops.offsets[i]
                    or not _within_rgb(self.ramp.stops.colors[i], other.stops.colors[i], tolerance)):
                return False
        return True

    @always_inline
    def matches(self, book: Studio, slot: Int, attr: Attribute, tolerance: Int = 0,
                weight_tolerance: Float64 = 0) -> Bool:
        ref m = book.marks[slot]
        if attr == Attribute.RGB:
            return _within_rgb(self.primary, m.color, tolerance)
        if attr == Attribute.OPACITY:
            return abs(Int(self.primary & 255) - Int(m.color & 255)) <= tolerance
        if attr == Attribute.KIND:
            return ObjectKind.of(m) == self.kind
        if attr == Attribute.STROKE:
            var stroke = stroke_color(book,m)
            return (not m.filled or stroke != 0) and _within_rgb(self.stroke, stroke, tolerance)
        if attr == Attribute.WEIGHT:
            var other = weight(book,m)
            return self.width > 0 and other > 0 and abs(self.width-other) <= weight_tolerance
        if attr == Attribute.FILL:
            return (m.filled and _within_rgb(self.primary, m.color, tolerance)
                    and self.same_ramp(book, m, tolerance))
        return (attr == Attribute.PAINT and m.filled == self.filled and m.color == self.primary
                and ObjectKind.of(m) != ObjectKind.INK and self.stroke == stroke_color(book,m)
                and self.width == weight(book,m) and (not self.filled or self.same_ramp(book,m)))
