"""Data-space point and scale value types: `PlotPoint` and `PlotScale`."""


from std.collections import List
from std.math import exp, expm1, floor, isfinite, log, log1p, pow, sqrt


from moxi.style import Color
from moxi.geometry import Point


comptime SCALE_LINEAR = 1
comptime SCALE_LOG = 2
comptime SCALE_POWER = 3
comptime SCALE_SQRT = 4
comptime SCALE_TEMPORAL = 5
comptime SCALE_ORDINAL = 6
comptime SCALE_BAND = 7
comptime SCALE_SYMLOG = 8
comptime SCALE_POINT = 9
comptime SCALE_THRESHOLD = 10
comptime SCALE_QUANTILE = 11
comptime SCALE_QUANTIZE = 12
comptime SCALE_SEQUENTIAL = 13
comptime SCALE_DIVERGING = 14
comptime SCALE_CATEGORICAL = 15


def _wide_symlog(value: Float32) -> Float64:
    # Near zero, forming 1 + magnitude first can erase the entire value.
    var transformed = log1p(abs(Float64(value)))
    return transformed if value >= 0.0 else -transformed


def _wide_symexp(value: Float64) -> Float32:
    var magnitude = Float32(expm1(abs(value)))
    return magnitude if value >= 0.0 else -magnitude


def _temporal_pad2(value: Int64) -> String:
    if value < 10:
        return "0" + String(value)
    return String(value)


def _format_temporal_tick(value: Float32, domain_min: Float32, domain_max: Float32) -> String:
    var anchor = Int64(floor(Float64(domain_min) + 0.5))
    var secs = Int64(floor(Float64(value) + 0.5))
    var delta = secs - anchor
    if delta < 0:
        delta = 0
    var span = domain_max - domain_min
    var hour = (delta % 86400) // 3600
    var minute = (delta % 3600) // 60
    if span < 86400.0:
        return _temporal_pad2(hour) + ":" + _temporal_pad2(minute)
    var day = delta // 86400
    return String(day) + " " + _temporal_pad2(hour) + ":" + _temporal_pad2(minute)


struct PlotGlyphKind(ImplicitlyCopyable):
    """Typed primitive identity for specialized layouts; ROW preserves D0."""
    var value: Int
    comptime ROW = Self(0)
    comptime RECT = Self(1)
    comptime SEGMENT = Self(2)
    comptime POINT = Self(3)
    comptime POLYGON = Self(4)
    comptime TRIANGLE = Self(5)
    comptime POLYLINE = Self(6)

    def __init__(out self, value: Int):
        self.value = value


struct PlotSelectionPolicy(ImplicitlyCopyable):
    """Whether interaction selects a glyph's primary row or all contributors."""
    var value: Int
    comptime PRIMARY = Self(0)
    comptime CONTRIBUTORS = Self(1)

    def __init__(out self, value: Int):
        self.value = value


struct PlotPoint(ImplicitlyCopyable):
    """One data-space point."""

    var vertices: List[Point]
    var source_keys: List[Int]
    var selection_policy: PlotSelectionPolicy
    var glyph: PlotGlyphKind
    var interactive: Bool
    # A true zero share keeps its source row and keyboard stop, but has no ink.
    var empty_share: Bool
    var part: String
    var stroke_width: Float32
    var x3: Float32
    var y3: Float32
    var x: Float32
    var y: Float32
    var row_key: Int
    var facet_value: String
    var facet_column_value: String
    # An explicitly valid empty table category differs from a missing key.
    var blank_facet: Bool
    var blank_facet_column: Bool
    var panel_index: Int
    var x2: Float32
    var y2: Float32
    var has_x2: Bool
    var has_y2: Bool
    var size: Float32
    var opacity: Float32
    var text: String
    var tooltip: String
    var color: Color
    var has_color: Bool
    var stat_low: Float32
    var stat_high: Float32
    var stat_median: Float32
    var has_statistics: Bool

    def __init__(out self, x: Float32, y: Float32, row_key: Int = -1):
        self.vertices = List[Point]()
        self.source_keys = List[Int]()
        self.selection_policy = PlotSelectionPolicy.PRIMARY
        self.glyph = PlotGlyphKind.ROW
        self.interactive = True
        self.empty_share = False
        self.part = ""
        self.stroke_width = 0
        self.x3 = x
        self.y3 = y
        self.x = x
        self.y = y
        self.row_key = row_key
        self.facet_value = ""
        self.facet_column_value = ""
        self.blank_facet = False
        self.blank_facet_column = False
        self.panel_index = 0
        self.x2 = x
        self.y2 = y
        self.has_x2 = False
        self.has_y2 = False
        self.size = 6.0
        self.opacity = 1.0
        self.text = ""
        self.tooltip = ""
        self.color = Color(0.0, 0.0, 0.0, 0.0)
        self.has_color = False
        self.stat_low = y
        self.stat_high = y
        self.stat_median = y
        self.has_statistics = False

    def __init__(out self, *, copy: Self):
        self.vertices = copy.vertices.copy()
        self.source_keys = copy.source_keys.copy()
        self.selection_policy = copy.selection_policy
        self.glyph = copy.glyph
        self.interactive = copy.interactive
        self.empty_share = copy.empty_share
        self.part = copy.part
        self.stroke_width = copy.stroke_width
        self.x3 = copy.x3
        self.y3 = copy.y3
        self.x = copy.x
        self.y = copy.y
        self.row_key = copy.row_key
        self.facet_value = copy.facet_value
        self.facet_column_value = copy.facet_column_value
        self.blank_facet = copy.blank_facet
        self.blank_facet_column = copy.blank_facet_column
        self.panel_index = copy.panel_index
        self.x2 = copy.x2
        self.y2 = copy.y2
        self.has_x2 = copy.has_x2
        self.has_y2 = copy.has_y2
        self.size = copy.size
        self.opacity = copy.opacity
        self.text = copy.text
        self.tooltip = copy.tooltip
        self.color = copy.color
        self.has_color = copy.has_color
        self.stat_low = copy.stat_low
        self.stat_high = copy.stat_high
        self.stat_median = copy.stat_median
        self.has_statistics = copy.has_statistics

    def _uses_contributor_keys(self) -> Bool:
        return self.selection_policy.value == PlotSelectionPolicy.CONTRIBUTORS.value and len(self.source_keys) > 0

    def selection_key_count(self) -> Int:
        return len(self.source_keys) if self._uses_contributor_keys() else 1

    def selection_key_at(self, index: Int) -> Int:
        """Read one key in selection order. The index must be in range."""
        return self.source_keys[index] if self._uses_contributor_keys() else self.row_key

    def selection_keys(self) -> List[Int]:
        if self._uses_contributor_keys():
            return self.source_keys.copy()
        return [self.row_key]

    def source_keys_text(self) -> String:
        var result = String()
        for key in self.source_keys:
            if result != "":
                result += ","
            result += String(key)
        return result^

    def same_facet(self, other: PlotPoint) -> Bool:
        return (
            self.blank_facet == other.blank_facet
            and self.blank_facet_column == other.blank_facet_column
            and self.facet_value == other.facet_value
            and self.facet_column_value == other.facet_column_value
        )

    def set_facet(mut self, value: String):
        self.facet_value = value
        self.blank_facet = False

    def set_facet_column(mut self, value: String):
        self.facet_column_value = value
        self.blank_facet_column = False

    def set_extent(mut self, x2: Float32, y2: Float32, has_x2: Bool = True, has_y2: Bool = True):
        self.x2 = x2
        self.y2 = y2
        self.has_x2 = has_x2
        self.has_y2 = has_y2

    def set_visuals(
        mut self,
        size: Float32,
        opacity: Float32,
        text: String = "",
        tooltip: String = "",
    ):
        self.size = size if size > 0.0 else 1.0
        var safe_opacity = opacity
        if safe_opacity < 0.0:
            safe_opacity = 0.0
        if safe_opacity > 1.0:
            safe_opacity = 1.0
        self.opacity = safe_opacity
        self.text = text
        self.tooltip = tooltip

    def set_color(mut self, color: Color):
        self.color = color
        self.has_color = True

    def set_statistics(
        mut self,
        low: Float32,
        high: Float32,
        median: Float32,
    ):
        self.stat_low = low
        self.stat_high = high
        self.stat_median = median
        self.has_statistics = True


struct PlotScale(ImplicitlyCopyable):
    """A clamped linear data-to-pixel transform."""

    var data_min: Float32
    var data_max: Float32
    var pixel_min: Float32
    var pixel_max: Float32
    var kind: Int
    var power: Float32

    def __init__(
        out self,
        data_min: Float32 = 0.0,
        data_max: Float32 = 1.0,
        pixel_min: Float32 = 0.0,
        pixel_max: Float32 = 1.0,
    ):
        self.data_min = data_min
        self.data_max = data_max
        self.pixel_min = pixel_min
        self.pixel_max = pixel_max
        self.kind = SCALE_LINEAR
        self.power = 2.0
        self.set_domain(data_min, data_max)

    def set_kind(mut self, kind: Int):
        if kind < SCALE_LINEAR or kind > SCALE_CATEGORICAL:
            self.kind = SCALE_LINEAR
        else:
            self.kind = kind
        # Log domains cannot contain zero or negative values. Keep the public
        # domain valid as soon as the scale kind changes, including when a
        # caller configures a scale after loading data.
        if self.kind == SCALE_LOG:
            self.set_domain(self.data_min, self.data_max)

    def set_power(mut self, power: Float32):
        self.power = power if power > 0.0 else 1.0

    def kind_name(self) -> String:
        if self.kind == SCALE_LOG:
            return "log"
        if self.kind == SCALE_POWER:
            return "power"
        if self.kind == SCALE_SQRT:
            return "sqrt"
        if self.kind == SCALE_TEMPORAL:
            return "temporal"
        if self.kind == SCALE_ORDINAL:
            return "ordinal"
        if self.kind == SCALE_BAND:
            return "band"
        if self.kind == SCALE_SYMLOG:
            return "symlog"
        if self.kind == SCALE_POINT:
            return "point"
        if self.kind == SCALE_THRESHOLD:
            return "threshold"
        if self.kind == SCALE_QUANTILE:
            return "quantile"
        if self.kind == SCALE_QUANTIZE:
            return "quantize"
        if self.kind == SCALE_SEQUENTIAL:
            return "sequential"
        if self.kind == SCALE_DIVERGING:
            return "diverging"
        if self.kind == SCALE_CATEGORICAL:
            return "categorical"
        return "linear"

    def set_domain(mut self, minimum: Float32, maximum: Float32):
        var lower = minimum
        var upper = maximum
        if lower > upper:
            var swap = lower
            lower = upper
            upper = swap
        if self.kind == SCALE_LOG:
            if lower <= 0.0:
                lower = 0.000001
            if upper <= lower:
                upper = lower * 10.0
                if not isfinite(upper) and isfinite(lower):
                    # Near the finite limit, expand the decade downward.
                    upper = lower
                    lower *= 0.1
        if lower == upper:
            # A half-unit pad can round away on finite translated domains.
            var padding = abs(lower) * 0.00000011920928955078125
            if padding < 0.5:
                padding = 0.5
            var padded_lower = lower - padding
            var padded_upper = upper + padding
            if isfinite(padded_lower):
                lower = padded_lower
            if isfinite(padded_upper):
                upper = padded_upper
        self.data_min = lower
        self.data_max = upper

    def set_range(mut self, minimum: Float32, maximum: Float32):
        self.pixel_min = minimum
        self.pixel_max = maximum

    def map(self, value: Float32, clamp_to_range: Bool = True) -> Float32:
        var span = self.data_max - self.data_min
        var offset = value - self.data_min
        var amount = offset / span
        # Finite endpoints can span more than Float32 can represent.
        # Keep the original rounding for ordinary projections.
        if (
            self.kind == SCALE_LINEAR or self.kind == SCALE_POWER or self.kind == SCALE_SQRT
        ) and (not isfinite(span) or not isfinite(offset)):
            var lo = Float64(self.data_min)
            amount = Float32((Float64(value) - lo) / (Float64(self.data_max) - lo))
        if self.kind == SCALE_LOG:
            var lower = self.data_min if self.data_min > 0.0 else 0.000001
            var safe_value = value if value > 0.0 else lower
            var upper = self.data_max if self.data_max > lower else lower * 10.0
            # Subtracting rounded logarithms can collapse distinct positions
            # or shift interior ticks outside a translated domain.
            var lo = log(Float64(lower))
            amount = Float32(
                (log(Float64(safe_value)) - lo) / (log(Float64(upper)) - lo)
            )
        elif self.kind == SCALE_SYMLOG:
            var lo = _wide_symlog(self.data_min)
            var hi = _wide_symlog(self.data_max)
            if hi != lo:
                amount = Float32((_wide_symlog(value) - lo) / (hi - lo))
        elif self.kind == SCALE_POWER:
            var safe_amount = amount if amount > 0.0 else 0.0
            amount = Float32(pow(safe_amount, self.power))
        elif self.kind == SCALE_SQRT:
            var safe_amount = amount if amount > 0.0 else 0.0
            amount = Float32(sqrt(safe_amount))
        if clamp_to_range:
            if amount < 0.0:
                amount = 0.0
            if amount > 1.0:
                amount = 1.0
        return self.pixel_min + amount * (self.pixel_max - self.pixel_min)

    def fraction(self, value: Float32) -> Float32:
        var span = self.pixel_max - self.pixel_min
        if span == 0.0:
            return 0.0
        return (self.map(value) - self.pixel_min) / span

    def domain_is_valid(self) -> Bool:
        if not isfinite(self.data_min) or not isfinite(self.data_max):
            return False
        if self.data_max <= self.data_min:
            return False
        if self.kind == SCALE_LOG and self.data_min <= 0.0:
            return False
        return True

    def range_is_valid(self) -> Bool:
        return self.pixel_max != self.pixel_min

    def _interpolate_power_domain(self, fraction: Float32) -> Float32:
        var offset = fraction * (self.data_max - self.data_min)
        if not isfinite(offset):
            var lo = Float64(self.data_min)
            return Float32(lo + Float64(fraction) * (Float64(self.data_max) - lo))
        return self.data_min + offset

    def _symlog_value(self, amount: Float64) -> Float32:
        var lo = _wide_symlog(self.data_min)
        return _wide_symexp(lo + amount * (_wide_symlog(self.data_max) - lo))

    def _log_value(self, amount: Float64) -> Float32:
        # Tick labels and inverse picking need the same narrow-domain precision.
        var lower = self.data_min if self.data_min > 0.0 else 0.000001
        var upper = self.data_max if self.data_max > lower else lower * 10.0
        var lo = log(Float64(lower))
        return Float32(exp(lo + amount * (log(Float64(upper)) - lo)))

    def inverse(self, pixel: Float32) -> Float32:
        """Map a pixel coordinate back into the unclamped data domain."""
        var pixel_span = self.pixel_max - self.pixel_min
        if pixel_span == 0.0:
            return self.data_min
        # An asymmetric span can lose the smaller endpoint even in Float64.
        if (
            self.kind == SCALE_LINEAR or self.kind == SCALE_LOG or self.kind == SCALE_SYMLOG
            or self.kind == SCALE_POWER or self.kind == SCALE_SQRT
        ):
            if pixel == self.pixel_min:
                return self.data_min
            if pixel == self.pixel_max:
                return self.data_max
        if self.kind == SCALE_LOG:
            var left = Float64(self.pixel_min)
            return self._log_value((Float64(pixel) - left) / (Float64(self.pixel_max) - left))
        if self.kind == SCALE_SYMLOG:
            var left = Float64(self.pixel_min)
            return self._symlog_value((Float64(pixel) - left) / (Float64(self.pixel_max) - left))
        var amount = (pixel - self.pixel_min) / pixel_span
        if self.kind == SCALE_POWER:
            var safe_power = self.power if self.power > 0.0 else 1.0
            var sign: Float32 = 1.0 if amount >= 0.0 else -1.0
            var magnitude = amount if amount >= 0.0 else -amount
            var powered = Float32(pow(magnitude, 1.0 / safe_power))
            return self._interpolate_power_domain(powered * sign)
        if self.kind == SCALE_SQRT:
            var safe_amount = amount if amount >= 0.0 else 0.0
            return self._interpolate_power_domain(safe_amount * safe_amount)
        var offset = amount * (self.data_max - self.data_min)
        if self.kind == SCALE_LINEAR and not isfinite(offset):
            # An extrapolated offset can overflow even when adding the
            # lower endpoint would bring the result back into range.
            var left = Float64(self.pixel_min)
            var right = Float64(self.pixel_max)
            return Float32(
                (
                    (right - Float64(pixel)) * Float64(self.data_min)
                    + (Float64(pixel) - left) * Float64(self.data_max)
                ) / (right - left)
            )
        return self.data_min + offset

    def _navigation_coordinate(self, value: Float32) -> Float64:
        # Pan and zoom move the window in the same space used by map().
        if self.kind == SCALE_LOG:
            return log(Float64(value))
        if self.kind == SCALE_SYMLOG:
            return _wide_symlog(value)
        return Float64(value)

    def _set_navigation_window(mut self, lower: Float64, upper: Float64):
        # A gesture can exceed the representable range or collapse both
        # endpoints onto one value. Keep the previous window in either case.
        var lo = Float32(lower)
        var hi = Float32(upper)
        if self.kind == SCALE_LOG:
            lo = Float32(exp(lower))
            hi = Float32(exp(upper))
            if lo <= 0.0:
                return
        elif self.kind == SCALE_SYMLOG:
            lo = _wide_symexp(lower)
            hi = _wide_symexp(upper)
        if isfinite(lo) and isfinite(hi) and lo < hi:
            self.data_min = lo
            self.data_max = hi

    def pan_pixels(mut self, pixels: Float32):
        """Translate the domain by a logical pixel distance."""
        var pixel_span = self.pixel_max - self.pixel_min
        if pixel_span == 0.0:
            return
        if (
            self.kind == SCALE_LINEAR or self.kind == SCALE_LOG or self.kind == SCALE_SYMLOG
            or self.kind == SCALE_POWER or self.kind == SCALE_SQRT
        ):
            if pixels == 0:
                return
            var width = Float64(self.pixel_max) - Float64(self.pixel_min)
            var lo = self._navigation_coordinate(self.data_min)
            var hi = self._navigation_coordinate(self.data_max)
            var delta = (Float64(pixels) / width) * (hi - lo)
            self._set_navigation_window(lo - delta, hi - delta)
            return
        var data_delta = pixels / pixel_span * (self.data_max - self.data_min)
        self.data_min -= data_delta
        self.data_max -= data_delta

    def zoom_at(mut self, factor: Float32, pixel: Float32):
        """Zoom around a pixel anchor without losing the current domain."""
        if factor <= 0.0 or factor == 1.0:
            return
        var safe_factor = factor
        if safe_factor < 0.1:
            safe_factor = 0.1
        if safe_factor > 10.0:
            safe_factor = 10.0
        if (
            self.kind == SCALE_LINEAR or self.kind == SCALE_LOG or self.kind == SCALE_SYMLOG
            or self.kind == SCALE_POWER or self.kind == SCALE_SQRT
        ):
            # Compute each endpoint's movement from its pixel distance
            # to the anchor without first rounding the anchor to Float32.
            var left = Float64(self.pixel_min)
            var right = Float64(self.pixel_max)
            var lo = self._navigation_coordinate(self.data_min)
            var hi = self._navigation_coordinate(self.data_max)
            if right == left:
                self._set_navigation_window(lo, lo + (hi - lo) / Float64(safe_factor))
                return
            var shift = (hi - lo) * (1.0 - 1.0 / Float64(safe_factor))
            var fraction = (Float64(pixel) - left) / (right - left)
            var remaining = (right - Float64(pixel)) / (right - left)
            # Power transforms operate on a normalized domain. Undo the
            # transform before moving the endpoints around this anchor.
            if self.kind == SCALE_POWER:
                var exponent = Float64(self.power) if self.power > 0 else Float64(1)
                fraction = pow(abs(fraction), 1.0 / exponent) * Float64(-1 if fraction < 0 else 1)
                remaining = 1.0 - fraction
            elif self.kind == SCALE_SQRT:
                fraction = fraction * fraction if fraction > 0 else Float64(0)
                remaining = 1.0 - fraction
            self._set_navigation_window(lo + fraction * shift, hi - remaining * shift)
            return
        var anchor = self.inverse(pixel)
        var minimum = anchor - (anchor - self.data_min) / safe_factor
        var maximum = anchor + (self.data_max - anchor) / safe_factor
        self.set_domain(minimum, maximum)

    def tick(self, index: Int, count: Int) -> Float32:
        """Return a scale-aware data-space tick value."""
        var safe_count = count if count > 0 else 1
        var safe_index = index
        if safe_index < 0:
            safe_index = 0
        if safe_index > safe_count:
            safe_index = safe_count
        if (
            self.kind == SCALE_LINEAR or self.kind == SCALE_LOG or self.kind == SCALE_SYMLOG
            or self.kind == SCALE_POWER or self.kind == SCALE_SQRT
        ):
            if safe_index == 0:
                return self.data_min
            if safe_index == safe_count:
                return self.data_max
        if self.kind == SCALE_SYMLOG:
            return self._symlog_value(Float64(safe_index) / Float64(safe_count))
        if self.kind == SCALE_LOG:
            return self._log_value(Float64(safe_index) / Float64(safe_count))
        var fraction = Float32(safe_index) / Float32(safe_count)
        if self.kind == SCALE_POWER:
            return self._interpolate_power_domain(Float32(pow(fraction, 1.0 / self.power)))
        if self.kind == SCALE_SQRT:
            return self._interpolate_power_domain(fraction * fraction)
        # Round once at the output so ticks such as 3/5 of 100 print as 60.
        var span = Float64(self.data_max) - Float64(self.data_min)
        return Float32(Float64(self.data_min) + span * Float64(safe_index) / Float64(safe_count))

    def ticks(self, count: Int) -> List[Float32]:
        """Return a deterministic list of scale-aware tick values."""
        var result = List[Float32]()
        var safe_count = count if count > 0 else 1
        for index in range(safe_count + 1):
            result.append(self.tick(index, safe_count))
        return result^

    def format(self, value: Float32) -> String:
        """Format a guide value through the current scale's portable fallback."""
        if self.kind == SCALE_TEMPORAL:
            return _format_temporal_tick(value, self.data_min, self.data_max)
        return String(value)


