"""Evenly spaced numeric ticks and pixel-aligned rules for analytical plots."""

from std.math import ceil, floor, fma, log10, pow, round, sqrt, isfinite
from moxi.label_font import LABEL_FONT
from moxi.geometry import Point, Rect
from moxi.scene import Scene
from moxi.scene_text import SceneTextStyle, TEXT_ALIGN_CENTER, TEXT_ALIGN_END, TEXT_ALIGN_START
from moxi.style import Color
from .axis_text import AxisLine, AxisMeasurements
from .plot_point import PlotScale, SCALE_TEMPORAL


struct LinearAxisOrder(ImplicitlyCopyable):
    """Paint order within one linear axis; retain interleaving by default."""
    var value: Int
    comptime INTERLEAVED = Self(0)
    comptime TICKS_THEN_LABELS = Self(1)

    def __init__(out self, value: Int):
        self.value = value


struct _LinearTicks(ImplicitlyCopyable):
    var first: Int
    var count: Int
    var exponent: Int
    var factor: Int
    var increment: Float64
    var lower: Float64
    var span: Float64

    def __init__(out self, scale: PlotScale, length: Float32):
        self.first = 0
        self.count = 0
        self.exponent = 0
        self.factor = 1
        self.increment = 1
        self.lower = 0
        self.span = 0
        var lower = Float64(scale.data_min)
        var upper = Float64(scale.data_max)
        var span = upper - lower
        if span <= 0 or not isfinite(span) or length <= 0 or not isfinite(length):
            return
        var desired = min(Float32(128), max(Float32(1), ceil(length / 40)))
        var estimate = span / Float64(desired)
        self.exponent = Int(floor(log10(estimate)))
        var decade = pow(Float64(10), Float64(self.exponent))
        var ratio = estimate / decade
        if ratio >= sqrt(Float64(50)):
            self.exponent += 1
        elif ratio >= sqrt(Float64(10)):
            self.factor = 5
        elif ratio >= sqrt(Float64(2)):
            self.factor = 2
        var factor = Float64(self.factor)
        if self.exponent < 0:
            # Divide by the decimal reciprocal for fractional steps, as d3 does.
            self.increment = -pow(Float64(10), Float64(-self.exponent)) / factor
        else:
            self.increment = factor * pow(Float64(10), Float64(self.exponent))
        var lower_index = self.boundary_index(lower)
        var upper_index = self.boundary_index(upper)
        self.first = Int(ceil(lower_index))
        self.count = Int(floor(upper_index)) - self.first + 1
        self.lower = self.value_at(lower_index) if lower_index == round(lower_index) else lower
        var axis_upper = self.value_at(upper_index) if upper_index == round(upper_index) else upper
        self.span = axis_upper - self.lower

    def value_at(self, index: Float64) -> Float64:
        return index / -self.increment if self.increment < 0 else index * self.increment

    def offset(self, index: Int, length: Float32, reverse: Bool) -> Float64:
        var value = self.value_at(Float64(self.first + index))
        var fraction = min(Float64(1), max(Float64(0), (value - self.lower) / self.span))
        return (1 - fraction if reverse else fraction) * Float64(length)

    def boundary_index(self, bound: Float64) -> Float64:
        var scaled = bound * -self.increment if self.increment < 0 else bound / self.increment
        var nearest = round(scaled)
        # Decimal bounds stored as Float32 can land just inside the tick. Use
        # the canonical decimal at the endpoint when it round-trips to the bound.
        if abs(scaled - nearest) <= 0.00001 and Float32(self.value_at(nearest)) == Float32(bound):
            return nearest
        return scaled

    def label(self, index: Int) -> String:
        var multiple = (self.first + index) * self.factor
        var exponent = self.exponent
        if exponent < -20:
            # Fixed notation in d3-format caps precision at twenty places.
            # At half-integers the fused residual preserves the side of the
            # rounding boundary that the binary value actually falls on.
            var tick = self.value_at(Float64(self.first + index))
            var scaled = abs(tick) * Float64(1e20)
            var lower = floor(scaled)
            var fraction = scaled - lower
            var round_up = fraction > 0.5 or (
                fraction == 0.5 and fma(abs(tick), Float64(1e20), -scaled) >= 0)
            multiple = Int(lower) + Int(round_up)
            if tick < 0:
                multiple = -multiple
            exponent = -20
        if multiple == 0 and exponent >= 0:
            return "0"
        var digits = String(abs(multiple))
        var whole = digits.count_codepoints() + exponent
        var label = "−" if multiple < 0 else ""
        if whole > 21:
            var significant = digits.count_codepoints()
            while significant > 1 and digits[codepoint=significant-1:significant] == "0":
                significant -= 1
            label += digits[codepoint=0:1]
            if significant > 1:
                label += "." + String(digits[codepoint=1:significant])
            label += String("e+", whole - 1)
            return label^
        if whole <= 0:
            label += "0."
            for _ in range(-whole):
                label += "0"
            label += digits
            return label^
        for position in range(max(whole, digits.count_codepoints())):
            if position == whole:
                label += "."
            elif 0 < position < whole and (whole - position) % 3 == 0:
                label += ","
            if position < digits.count_codepoints():
                label += digits[codepoint=position:position + 1]
            else:
                label += "0"
        return label^


struct _LabelInterval(ImplicitlyCopyable):
    var start: Float64
    var end: Float64

    def __init__(out self, start: Float64, end: Float64):
        self.start = start
        self.end = end


def _label_stride(intervals: List[_LabelInterval]) -> Int:
    var stride = 1
    # Vega's parity policy checks overlap again after each thinning pass.
    while (len(intervals) - 1) // stride >= 2:
        var overlaps = False
        for index in range(stride, len(intervals), stride):
            var previous = intervals[index - stride]
            var current = intervals[index]
            if previous.end > current.start and current.end > previous.start:
                overlaps = True
                break
        if not overlaps:
            break
        stride *= 2
    return stride


def _horizontal_label_align(offset: Float64, length: Float32) -> Int:
    if abs(offset) < 0.01:
        return TEXT_ALIGN_START
    if abs(offset - Float64(length)) < 0.01:
        return TEXT_ALIGN_END
    return TEXT_ALIGN_CENTER


def _show_label(index: Int, count: Int, stride: Int) -> Bool:
    if stride > 1 and (count - 1) // stride < 2:
        return index == 0 or index == count - 1
    return index % stride == 0


@fieldwise_init
struct AxisLabel(ImplicitlyCopyable):
    var text: String
    var offset: Float64
    var align: Int
    var anchor: Point
    var bounds: Rect
    var visible: Bool


    def paint(self, mut scene: Scene, identity: Int, origin: Point, ink: Color, base_style: SceneTextStyle):
        if not self.visible or not self.text:
            return
        var style = base_style
        var box = self.bounds
        if style.family != LABEL_FONT:
            style.align = self.align
            style.anchored = True
            box.x = self.anchor.x
            box.y = self.anchor.y - box.height
        box.x += origin.x
        box.y += origin.y
        scene.append_text_styled(identity, self.text, box, ink, style)


struct AxisLayout(Movable):
    # Coordinates are relative to the intersection of the axis and its first pixel.
    var labels: List[AxisLabel]
    var left: Float32
    var right: Float32
    var top: Float32
    var bottom: Float32

    def __init__(out self):
        self.labels = List[AxisLabel]()
        self.left = 0
        self.right = 0
        self.top = 0
        self.bottom = 0

    def add(mut self, text: String, offset: Float64, line: AxisLine, horizontal: Bool, align: Int):
        var pos = Float32(offset)
        var anchor = Point(pos, 7 + line.cap_height) if horizontal else Point(-7, pos + round((line.cap_height - line.descent) / 2))
        var shift = line.advance if align == TEXT_ALIGN_END else (line.advance / 2 if align == TEXT_ALIGN_CENTER else Float32(0))
        var left = min(Float32(0), line.left)
        var right = max(line.advance, line.right)
        var above = max(line.cap_height, line.above)
        var below = max(line.descent, line.below)
        self.labels.append(AxisLabel(text, offset, align, anchor,
            Rect(anchor.x - shift + left, anchor.y - above, right - left, above + below), True))

    def finish(mut self, horizontal: Bool, length: Float32):
        var intervals = List[_LabelInterval]()
        for label in self.labels:
            var r = label.bounds
            intervals.append(_LabelInterval(Float64(r.x), Float64(r.x + r.width)) if horizontal
                else _LabelInterval(Float64(r.y), Float64(r.y + r.height)))
        var stride = _label_stride(intervals)
        for i in range(len(self.labels)):
            ref label = self.labels[i]
            if horizontal:
                self.right = max(self.right, Float32(floor(label.offset + 0.5)) + 1 - length)
            label.visible = _show_label(i, len(self.labels), stride)
            if label.visible:
                var r = label.bounds
                self.left = max(self.left, -(r.x + (Float32(0.5) if horizontal else 0)))
                self.right = max(self.right, r.x + r.width + 0.5 - (length if horizontal else 0))
                self.top = max(self.top, -r.y)
                self.bottom = max(self.bottom, r.y + r.height - (0 if horizontal else length))


def _linear_tick_text(scale: PlotScale, ticks: _LinearTicks, index: Int) -> String:
    if scale.kind == SCALE_TEMPORAL:
        var value = Float32(ticks.value_at(Float64(ticks.first + index)))
        return scale.format(value)
    return ticks.label(index)


def remember_linear_labels(mut measurements: AxisMeasurements, scale: PlotScale, length: Float32):
    var ticks = _LinearTicks(scale, length)
    for i in range(ticks.count):
        measurements.remember(_linear_tick_text(scale, ticks, i))


def linear_layout(scale: PlotScale, length: Float32, style: SceneTextStyle, horizontal: Bool, measurements: AxisMeasurements) -> AxisLayout:
    var ticks = _LinearTicks(scale, length)
    var reverse = scale.pixel_min > scale.pixel_max
    var result = AxisLayout()
    for i in range(ticks.count):
        var offset = ticks.offset(i, length, reverse)
        var text = _linear_tick_text(scale, ticks, i)
        result.add(text, offset, measurements.line(text, style), horizontal,
            _horizontal_label_align(offset, length) if horizontal else TEXT_ALIGN_END)
    result.finish(horizontal, length)
    return result^


def append_linear_grid(mut scene: Scene, area: Rect, scale: PlotScale, horizontal: Bool, color: Color):
    var length = area.width if horizontal else area.height
    var ticks = _LinearTicks(scale, length)
    var reverse = scale.pixel_min > scale.pixel_max
    var left = area.x + 0.5
    var top = area.y + 0.5
    for index in range(ticks.count):
        var offset = Float32(floor(ticks.offset(index, length, reverse) + 0.5))
        if horizontal:
            var x = left + offset
            scene.append_line(930000 + index, Point(x, top), Point(x, top + area.height), color, 1)
        else:
            var y = top + offset
            scene.append_line(931000 + index, Point(left, y), Point(left + area.width, y), color, 1)


def append_linear_axis(
    mut scene: Scene, area: Rect, scale: PlotScale, horizontal: Bool,
    rule: Color, ink: Color, label_style: SceneTextStyle, measurements: AxisMeasurements,
    *, order: LinearAxisOrder = LinearAxisOrder.INTERLEAVED,
):
    var length = area.width if horizontal else area.height
    var layout = linear_layout(scale, length, label_style, horizontal, measurements)
    var origin = 930000 if horizontal else 931000
    var x = area.x + 0.5
    var y = area.y + 0.5 + (area.height if horizontal else 0)
    var labels_after_ticks = order.value == LinearAxisOrder.TICKS_THEN_LABELS.value
    for index in range(len(layout.labels)):
        ref label = layout.labels[index]
        var pixel = Float32(floor(label.offset + 0.5))
        if horizontal:
            scene.append_line(origin + 256 + index, Point(x + pixel, y), Point(x + pixel, y + 5), rule, 1)
        else:
            scene.append_line(origin + 256 + index, Point(x, y + pixel), Point(x - 5, y + pixel), rule, 1)
        if not labels_after_ticks:
            label.paint(scene, origin + 512 + index, Point(x, y), ink, label_style)
    if labels_after_ticks:
        for index in range(len(layout.labels)):
            layout.labels[index].paint(scene, origin + 512 + index, Point(x, y), ink, label_style)
