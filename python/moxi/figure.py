"""Python Figure API and deterministic value-boundary renderer."""

from __future__ import annotations

import math
import operator
import struct
import zlib
from dataclasses import dataclass, field as dataclass_field, replace
from decimal import Decimal
from enum import Enum
from html import escape
from pathlib import Path
from sys import float_info
from typing import Any, Dict, Iterable, List, Mapping, NamedTuple, Optional, Sequence, Tuple, Union

from .data import DataTable
from .spec import PlotSpec

RGBA = Tuple[int, int, int, int]
ColorValue = Tuple[float, float, float, float]
_SHARED_CARTESIAN_MARKS = frozenset({"line", "scatter"})


@dataclass(frozen=True)
class BackendCapabilities:
    backend: str = "python-reference"
    png: bool = True
    svg: bool = True
    pdf: bool = True
    numpy: bool = True
    compiler_runtime: bool = False

    def as_dict(self) -> Dict[str, Any]:
        return {
            "backend": self.backend,
            "png": self.png,
            "svg": self.svg,
            "pdf": self.pdf,
            "numpy": self.numpy,
            "compiler_runtime": self.compiler_runtime,
        }


def _rgba(color: Iterable[float], opacity: float = 1.0) -> RGBA:
    values = list(color)
    return tuple(max(0, min(255, int(round(float(value) * 255.0)))) for value in (values[0], values[1], values[2], values[3] * opacity))  # type: ignore[return-value]


def _svg_color(color: Iterable[float], opacity: float = 1.0) -> str:
    values = list(color)
    return f"rgba({int(round(values[0]*255))},{int(round(values[1]*255))},{int(round(values[2]*255))},{max(0.0, min(1.0, values[3]*opacity)):g})"


def _domain(values: Sequence[float]) -> Tuple[float, float]:
    if not values:
        return 0.0, 1.0
    low, high = min(values), max(values)
    if low == high:
        padding = 1.0 if low == 0.0 else abs(low) * 0.1
        return low - padding, high + padding
    padding = (high - low) * 0.05
    return low - padding, high + padding


class _RelativeDomain(NamedTuple):
    """Unpadded source bounds for axes whose margins need plot units."""

    low: float
    high: float


def _point_domain(values: Sequence[float]) -> Tuple[float, float]:
    if not values:
        return 0.0, 1.0
    low, high = min(values), max(values)
    padded = _domain((low, high))
    if not (math.isfinite(low) and math.isfinite(high)):
        return padded
    # Project the margins separately when adding them in source units
    # overflows, or their precision is limited by the endpoint spacing.
    span = high - low
    if (not all(map(math.isfinite, padded)) or not math.isfinite(span)
            or 0.0 < span <= (2 ** 26) * max(math.ulp(low), math.ulp(high))):
        return _RelativeDomain(low, high)
    return padded


def _point_scale(value: float, domain: Tuple[float, float], pixels: float, invert: bool = False) -> float:
    if isinstance(domain, _RelativeDomain):
        ratio = _scale(value, *domain, 1.0)
        return _scale(ratio, -0.05, 1.05, pixels, invert)
    return _scale(value, *domain, pixels, invert)


def _bin_axis(values: Sequence[float], bins: int) -> Tuple[float, float, float, List[int]]:
    """Assign samples before projecting any unrepresentable bin edges."""
    low, high = min(values), max(values)
    if low == high:
        low, high = low - 0.5, high + 0.5
        if high == low or high - low != 1.0:
            return 0.0, 1.0, 1.0 / bins, [bins // 2] * len(values)
    width = (high - low) / bins
    # A finite axis can have an infinite span or a bin narrower than the
    # spacing of its coordinates. If even half the precision of the bin
    # width is lost in an edge, compute these indices exactly and draw
    # in bin units so even an interior edge between adjacent floats survives.
    if (not math.isfinite(width) or width < float_info.min
            or width * math.sqrt(float_info.epsilon) <= max(math.ulp(low), math.ulp(high))
            or not math.isfinite(low + (bins - 1) * width + width)):
        from fractions import Fraction

        origin = Fraction(low)
        scale = bins / (Fraction(high) - origin)
        indices = [min(bins - 1, int((Fraction(value) - origin) * scale)) for value in values]
        return 0.0, float(bins), 1.0, indices
    indices = [max(0, min(bins - 1, math.floor((value - low) / width))) for value in values]
    return low, high, width, indices


_AREA_MARKS = frozenset({"area", "band"})
_HEAT_MARKS = frozenset({"heatmap", "hexbin"})
_BODY_MARKS = frozenset({"grouped_bar", "stacked_bar", "waterfall", "candlestick"})
_BINNED_RECT_MARKS = _HEAT_MARKS | {"histogram"}
_FILLED_HIT_MARKS = _BODY_MARKS | _BINNED_RECT_MARKS | {"box"}
_INTERVAL_MARKS = frozenset({"gantt", "span_chart"})
_MINIMUM_RECT_HIT_MARKS = _BODY_MARKS | _INTERVAL_MARKS


def _body_domain(
    values: Sequence[float],
    rects: Sequence[Tuple[float, float, float, float, float]],
) -> Tuple[float, float]:
    """Fit complete bodies while retaining existing padding when sufficient."""
    low, high = _domain(values)
    for left, _, right, _, _ in rects:
        low, high = min(low, left), max(high, right)
    return low, high


def _scale(value: float, low: float, high: float, pixels: float, invert: bool = False) -> float:
    span = high - low
    if abs(span) > float_info.max and math.isfinite(low) and math.isfinite(high):
        # The span can overflow even when both endpoints are finite.
        ratio = (value * .5 - low * .5) / (high * .5 - low * .5)
    else:
        ratio = 0.5 if high == low else (value - low) / span
    if invert:
        ratio = 1.0 - ratio
    return ratio * pixels


def _numeric_or_categories(values: Sequence[Any]) -> List[float]:
    try:
        return [float(value) for value in values]
    except (TypeError, ValueError):
        categories: List[Any] = []
        for value in values:
            if value not in categories:
                categories.append(value)
        return [float(categories.index(value)) for value in values]


def _cartesian_axis(values: Sequence[Any]) -> List[float]:
    """Keep missing slots without making a numeric axis categorical."""
    numbers = []
    categorical = False
    for value in values:
        try:
            number = float(value) if value is not None else math.nan
        except (TypeError, ValueError):
            categorical = True
            number = 0.0  # Present label, ranked below.
        except OverflowError:
            number = math.nan
        numbers.append(number)
    if categorical:
        # Rank the whole column before pairing axes, so layers with different
        # gaps in the other coordinate still agree on each category's position.
        rows = [i for i, number in enumerate(numbers) if math.isfinite(number)]
        for row, rank in zip(rows, _numeric_or_categories([values[i] for i in rows])):
            numbers[row] = rank
    return numbers


def _finite_rows(values: Sequence[Any]) -> Iterable[Tuple[int, float]]:
    """Retain source positions when dropping null or non-finite observations."""
    for row, value in enumerate(values):
        try:
            number = float(value)
        except (TypeError, ValueError):
            continue
        if math.isfinite(number):
            yield row, number


def _finite_values(values: Sequence[Any]) -> List[float]:
    return [value for _, value in _finite_rows(values)]


@dataclass
class _Geometry:
    """Raw geometry plus the domains used to project one declarative layer."""

    kind: str
    x_domain: Tuple[float, float]
    y_domain: Tuple[float, float]
    points: List[Tuple[float, float]] = dataclass_field(default_factory=list)
    rects: List[Tuple[float, float, float, float, float]] = dataclass_field(default_factory=list)
    boxes: List[Tuple[float, float, float, float, float, float, float]] = dataclass_field(default_factory=list)
    errors: List[Tuple[float, float, float]] = dataclass_field(default_factory=list)
    polygons: List[List[Tuple[float, float]]] = dataclass_field(default_factory=list)
    segments: List[Tuple[float, float, float, float]] = dataclass_field(default_factory=list)
    colors: List[ColorValue] = dataclass_field(default_factory=list)
    opacities: List[float] = dataclass_field(default_factory=list)
    sizes: List[float] = dataclass_field(default_factory=list)
    empty_share: bool = False
    rect_min_size: float = 1.0
    point_rows: Tuple[int, ...] = ()
    # All sampled anchors of one summary share a single contributor set.
    summary_rows: Tuple[int, ...] = ()
    # One contributor group per point, rectangle, or box; an empty bin has no row target.
    source_groups: Tuple[Tuple[int, ...], ...] = ()

    reverse_y: bool = False

    def zero_baseline(self, top: float, height: float) -> float:
        """Project zero on the same axis as the row, clamped to the plot."""
        low, high = self.y_domain
        if low == high and low != 0:
            return top + height if (low > 0) != self.reverse_y else top
        offset = _point_scale(0.0, self.y_domain, height, not self.reverse_y)
        return top + max(0.0, min(height, offset))

    def line_runs(self) -> Iterable[_Geometry]:
        """Split after projection so every stroke keeps the full layer's scales."""
        start = 0
        for index in range(1, len(self.point_rows)):
            if self.point_rows[index] != self.point_rows[index - 1] + 1:
                yield replace(self, points=self.points[start:index], point_rows=self.point_rows[start:index])
                start = index
        if start:
            yield replace(self, points=self.points[start:], point_rows=self.point_rows[start:])
        else:
            yield self

    def paint_points(self) -> List[Tuple[float, float]]:
        # Polyline vertices belong to one stroke. Keep the individual segments
        # for picking without introducing independent point targets.
        if self.kind == "polyline" and self.segments:
            return [(x, y) for x, y, _, _ in self.segments] + [self.segments[-1][2:]]
        return self.points


def _regression_reference(pairs: Sequence[Tuple[float, float]], samples: int) -> _Geometry:
    """Fit exact binary input values when floating moments lose information."""
    from fractions import Fraction

    # Every finite float is an integer over a power of two. Align each axis
    # once so exact moment accumulation needs no per-observation fractions.
    x_ratios = [x.as_integer_ratio() for x, _ in pairs]
    y_ratios = [y.as_integer_ratio() for _, y in pairs]
    x_unit = max(denominator for _, denominator in x_ratios)
    y_unit = max(denominator for _, denominator in y_ratios)
    xs = [numerator * (x_unit // denominator) for numerator, denominator in x_ratios]
    ys = [numerator * (y_unit // denominator) for numerator, denominator in y_ratios]
    count = len(pairs)
    sum_x, sum_y = sum(xs), sum(ys)
    mean_x, mean_y = Fraction(sum_x, count * x_unit), Fraction(sum_y, count * y_unit)
    variance = count * sum(x * x for x in xs) - sum_x * sum_x
    covariance = count * sum(x * y for x, y in zip(xs, ys)) - sum_x * sum_y
    slope = Fraction(covariance * x_unit, variance * y_unit) if variance else 0
    low, high = Fraction(min(xs), x_unit), Fraction(max(xs), x_unit)
    constant_x = low == high
    if constant_x:
        low -= Fraction(1, 2)
        high += Fraction(1, 2)
    fitted_x = [low + (high - low) * Fraction(i, samples - 1) for i in range(samples)]
    fitted_y = [mean_y + slope * (x - mean_x) for x in fitted_x]

    def axis(values, fixed_domain=None):
        minimum, maximum = min(values), max(values)
        if minimum == maximum:
            coordinates = [float(minimum)] * len(values)
            return coordinates, _point_domain(coordinates)
        if fixed_domain is None:
            padding = (maximum - minimum) / 20
            lower, upper = minimum - padding, maximum + padding
            normalized = [float((value - minimum) / (maximum - minimum)) for value in values]
            normalized_domain = (-0.05, 1.05)
        else:
            lower, upper = fixed_domain
            normalized = [float((value - lower) / (upper - lower)) for value in values]
            normalized_domain = (0.0, 1.0)
        expected = [float((value - lower) / (upper - lower)) for value in values]
        try:
            coordinates = [float(value) for value in values]
            domain = (_point_domain(coordinates) if fixed_domain is None
                      else (float(lower), float(upper)))
            domains = [domain]
            if fixed_domain is None:
                domains.append(_RelativeDomain(float(minimum), float(maximum)))
            for domain in domains:
                if (all(map(math.isfinite, coordinates)) and
                        all(abs(_point_scale(value, domain, 1.0) - target) <= 2 ** -44
                            for value, target in zip(coordinates, expected))):
                    return coordinates, domain
        except OverflowError:
            pass
        # Only the sampled axis changes units. Input columns and row provenance
        # remain in source units, including when the exact fitted values overflow.
        return normalized, normalized_domain

    x_points, x_domain = axis(fitted_x, (mean_x - 1, mean_x + 1) if constant_x else None)
    y_points, y_domain = axis(fitted_y)
    return _Geometry("line", x_domain, y_domain, points=list(zip(x_points, y_points)))


def _pdf_extent(value: float) -> str:
    # PDF real numbers do not allow exponent notation.
    operand = f"{value:g}"
    return format(Decimal(operand), "f") if "e" in operand else operand


def _chunk(kind: bytes, payload: bytes) -> bytes:
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF)


def _png(width: int, height: int, pixels: bytes) -> bytes:
    rows = b"".join(b"\x00" + pixels[row * width * 4 : (row + 1) * width * 4] for row in range(height))
    return b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + _chunk(b"IDAT", zlib.compress(rows, 9)) + _chunk(b"IEND", b"")


def _fit_label(text: str, capacity: int) -> str:
    if capacity < 1:
        return ""
    return text if len(text) <= capacity else text[:capacity - 1] + "…"


class _LabelAnchor(str, Enum):
    START = "start"
    MIDDLE = "middle"
    END = "end"


@dataclass(frozen=True)
class _PlotLabel:
    text: str
    x: float
    baseline: float
    anchor: _LabelAnchor = _LabelAnchor.START
    swatch: Optional[ColorValue] = None

    @property
    def cell(self) -> Tuple[str, int, int, Optional[ColorValue]]:
        """Raster/PDF cell, retaining the original SVG anchor separately."""
        x = self.x
        if self.anchor is _LabelAnchor.END:
            x -= len(self.text) * 7
        elif self.anchor is _LabelAnchor.MIDDLE:
            x -= len(self.text) * 3.5
        return self.text, round(x), round(self.baseline - 9), self.swatch


def _area_outline(points: Sequence[Tuple[float, float]], baseline: float) -> List[Tuple[float, float]]:
    return [*points, (points[-1][0], baseline), (points[0][0], baseline)]


class _Raster:
    def __init__(self, width: int, height: int) -> None:
        self.width = width
        self.height = height
        self.pixels = bytearray([255, 255, 255, 255] * (width * height))
        self._coverage = bytearray()
        self._stroke_id = 0

    def blend(self, x: int, y: int, color: RGBA) -> None:
        if x < 0 or y < 0 or x >= self.width or y >= self.height:
            return
        index = (y * self.width + x) * 4
        alpha = color[3] / 255.0
        inverse = 1.0 - alpha
        self.pixels[index] = int(color[0] * alpha + self.pixels[index] * inverse)
        self.pixels[index + 1] = int(color[1] * alpha + self.pixels[index + 1] * inverse)
        self.pixels[index + 2] = int(color[2] * alpha + self.pixels[index + 2] * inverse)
        self.pixels[index + 3] = min(255, int(color[3] + self.pixels[index + 3] * inverse))

    def rect(self, x: float, y: float, width: float, height: float, color: RGBA) -> None:
        for py in range(max(0, int(math.floor(y))), min(self.height, int(math.ceil(y + height)))):
            for px in range(max(0, int(math.floor(x))), min(self.width, int(math.ceil(x + width)))):
                self.blend(px, py, color)

    def circle(self, x: float, y: float, radius: float, color: RGBA,
               stroke_id: int = 0) -> None:
        left, right = int(math.floor(x - radius)), int(math.ceil(x + radius))
        top, bottom = int(math.floor(y - radius)), int(math.ceil(y + radius))
        for py in range(max(0, top), min(self.height, bottom + 1)):
            for px in range(max(0, left), min(self.width, right + 1)):
                if (px + 0.5 - x) ** 2 + (py + 0.5 - y) ** 2 <= radius * radius:
                    if stroke_id:
                        index = py * self.width + px
                        if self._coverage[index] == stroke_id:
                            continue
                        self._coverage[index] = stroke_id
                    self.blend(px, py, color)

    def line(self, start: Tuple[float, float], end: Tuple[float, float], width: float, color: RGBA) -> None:
        self.polyline((start, end), width, color)

    def polyline(self, points: Sequence[Tuple[float, float]], width: float, color: RGBA) -> None:
        if not color[3]:
            return
        # Overlapping discs in one stroke blend only once. Reuse the coverage
        # buffer for separate strokes, clearing it before any byte ID repeats.
        stroke_id = 0
        if color[3] < 255:
            if self._stroke_id == 255 or not self._coverage:
                self._coverage = bytearray(self.width * self.height)
                self._stroke_id = 0
            self._stroke_id += 1
            stroke_id = self._stroke_id
        radius = max(0.5, width / 2.0)
        for (x0, y0), (x1, y1) in zip(points, points[1:]):
            distance = max(1, int(math.ceil(math.hypot(x1 - x0, y1 - y0) * 2)))
            for index in range(distance + 1):
                amount = index / distance
                self.circle(x0 + (x1 - x0) * amount, y0 + (y1 - y0) * amount, radius, color, stroke_id)

    def area(self, points: Sequence[Tuple[float, float]], color: RGBA) -> None:
        # Match SVG's nonzero fill rule. Folded paths can visit an interval
        # more than once, but the layer's opacity applies only once per pixel.
        if color[3] == 0:
            return
        edges = []
        start = points[-1]
        for end in points:
            if start[1] < end[1]:
                edges.append((start, end, 1))
            elif start[1] > end[1]:
                edges.append((end, start, -1))
            start = end
        for py in range(self.height):
            y = py + 0.5
            crossings = sorted(
                (x0 + (x1 - x0) * ((y - y0) / (y1 - y0)), direction)
                for (x0, y0), (x1, y1), direction in edges if y0 <= y < y1
            )
            winding = left = 0
            for x, direction in crossings:
                right = max(0, min(self.width, math.ceil(x - 0.5)))
                if winding:
                    for px in range(left, right):
                        self.blend(px, py, color)
                winding += direction
                left = right

    def polygon(self, points: Sequence[Tuple[float, float]], color: RGBA) -> None:
        """Fill a polygon with the same deterministic software raster path."""
        if len(points) < 3:
            return
        left = max(0, int(math.floor(min(point[0] for point in points))))
        right = min(self.width - 1, int(math.ceil(max(point[0] for point in points))))
        top = max(0, int(math.floor(min(point[1] for point in points))))
        bottom = min(self.height - 1, int(math.ceil(max(point[1] for point in points))))
        if left > right or top > bottom:
            return
        for py in range(top, bottom + 1):
            for px in range(left, right + 1):
                inside = False
                start = points[-1]
                for end in points:
                    x0, y0 = start
                    x1, y1 = end
                    crosses = (y0 > py + 0.5) != (y1 > py + 0.5)
                    if crosses:
                        intersection = (x1 - x0) * ((py + 0.5) - y0) / (y1 - y0) + x0
                        if px + 0.5 < intersection:
                            inside = not inside
                    start = end
                if inside:
                    self.blend(px, py, color)


class Figure:
    """A data/spec pair with stable export methods."""

    def __init__(self, data: Any, spec: Union[PlotSpec, Mapping[str, Any], str], width: int = 640, height: int = 480, backend: str = "python-reference") -> None:
        self.data = DataTable(data)
        if isinstance(spec, PlotSpec):
            self.spec = spec
        elif isinstance(spec, str):
            self.spec = PlotSpec.from_json(spec)
        else:
            self.spec = PlotSpec.from_dict(spec)
        if not self.spec.validate():
            raise ValueError("invalid PlotSpec")
        self.width = max(1, int(width))
        self.height = max(1, int(height))
        self.backend = backend
        from .specialized import LayoutVersion, layout
        for layer in self.spec.layers:
            if layer.layout_version == LayoutVersion.SPECIALIZED:
                layout(layer, self.data)  # Reject malformed data before rendering.

    def capabilities(self) -> BackendCapabilities:
        return BackendCapabilities(backend=self.backend)

    def hit_test(self, x: float, y: float, tolerance: float = 8.0) -> Optional[Dict[str, Any]]:
        """Return the nearest visible mark anchor within ``tolerance`` pixels."""
        from .specialized import LayoutVersion, WaveAMark
        from .specialized_c import WaveCMark

        limit = max(0.0, float(tolerance))
        best_distance = limit * limit
        result: Optional[Dict[str, Any]] = None
        body_hit = None
        for layer, geometry in self._render_geometries():
            # Once inside a filled body, only another painted body supersedes it.
            if body_hit is not None and layer.mark not in _FILLED_HIT_MARKS:
                continue
            if not getattr(geometry, "interactive", True):
                continue
            specialized = layer.layout_version == LayoutVersion.SPECIALIZED
            bullet = specialized and layer.mark == WaveAMark.BULLET
            tree = specialized and layer.mark == WaveCMark.TREE
            check_row_style = layer.mark in _MINIMUM_RECT_HIT_MARKS
            # Specialized glyphs, strokes and binned layers each have a single style.
            stroke = geometry.kind in {"line", "polyline"}
            uniform = specialized or stroke or layer.mark in _BINNED_RECT_MARKS
            if uniform and not self._geometry_visible(geometry, layer, 0):
                continue
            if geometry.boxes:
                def box_hit(index, px, py):
                    source_rows = geometry.source_groups[index]
                    return {"layer": layer.id, "mark": layer.mark,
                            "row_index": source_rows[0], "part": "mark",
                            "x": px, "y": py, "source_rows": list(source_rows)}

                # Match the exported fill, including its minimum one-pixel width.
                for index in reversed(range(len(geometry.boxes))):
                    if not self._geometry_visible(geometry, layer, index):
                        continue
                    x0, x1, q1, q3, *_ = geometry.boxes[index]
                    right = max(x1, x0 + 1.0)
                    top, bottom = sorted((q1, q3))
                    if bottom > top and x0 <= x <= right and top <= y <= bottom:
                        body_hit = box_hit(index, (x0 + right) / 2, (top + bottom) / 2)
                        break
                if body_hit is not None:
                    continue
                for index, (x0, x1, q1, q3, low, high, median) in enumerate(geometry.boxes):
                    center = (x0 + x1) / 2
                    # The exporters paint these dark strokes independently of fill alpha.
                    for ax, ay, bx, by in ((center, low, center, high),
                                           (x0, median, x1, median)):
                        # Axis-aligned clamps retain exact endpoints at zero tolerance.
                        nearest_x = min(max(x, min(ax, bx)), max(ax, bx))
                        nearest_y = min(max(y, min(ay, by)), max(ay, by))
                        distance = (nearest_x - x) ** 2 + (nearest_y - y) ** 2
                        if distance <= best_distance:
                            best_distance = distance
                            result = box_hit(index, nearest_x, nearest_y)
                continue
            previous_result = result
            anchors = geometry.points if body_hit is None else ()
            for row_index, (px, py) in enumerate(anchors):
                source_rows = (geometry.source_groups[row_index] if geometry.source_groups
                               else geometry.summary_rows)
                if geometry.source_groups and not source_rows:
                    continue
                if check_row_style and not self._geometry_visible(geometry, layer, row_index):
                    continue
                distance = (px - float(x)) ** 2 + (py - float(y)) ** 2
                if tree and any(distance <= radius * radius
                                for radius, _ in self._marker_discs(geometry, layer, row_index)):
                    # Tree nodes are painted above their incident edges.
                    distance = 0.0
                if distance <= best_distance:
                    # Only resolve marker styles for anchors that could win.
                    if geometry.kind in {"points", "errors"} and not self._geometry_visible(geometry, layer, row_index):
                        continue
                    best_distance = distance
                    result = {
                        "layer": layer.id,
                        "mark": layer.mark,
                        "row_index": (source_rows[0] if source_rows else
                                      geometry.point_rows[row_index] if geometry.point_rows
                                      else getattr(geometry, "source_row", row_index)),
                        "part": getattr(geometry, "part", "mark"),
                        "x": px,
                        "y": py,
                    }
                    if geometry.summary_rows:
                        result["sample_index"] = row_index
                    elif source_rows:
                        result["source_rows"] = list(source_rows)
            # Filled rectangles can overlap or share edges. Later bodies paint on top.
            rows = range(len(geometry.rects))
            for row_index in reversed(rows) if layer.mark in _FILLED_HIT_MARKS else rows:
                source_rows = geometry.source_groups[row_index] if geometry.source_groups else ()
                if geometry.source_groups and not source_rows:
                    continue
                if check_row_style and not self._geometry_visible(geometry, layer, row_index):
                    continue
                left, top, right, bottom, _ = geometry.rects[row_index]
                if layer.mark in _MINIMUM_RECT_HIT_MARKS:
                    # Match minimum body extents used by the exporters.
                    right = max(right, left + geometry.rect_min_size)
                    bottom = max(bottom, top + geometry.rect_min_size)
                # A collapsed proportional cell has no fill to own a shared edge.
                if geometry.rect_min_size == 0 and (left == right or top == bottom):
                    continue
                if left <= x <= right and top <= y <= bottom:
                    rectangle_hit = {
                        "layer": layer.id,
                        "mark": layer.mark,
                        "row_index": source_rows[0] if source_rows else getattr(geometry, "source_row", row_index),
                        "part": getattr(geometry, "part", "mark"),
                        "x": (left + right) / 2.0,
                        "y": (top + bottom) / 2.0,
                    }
                    if source_rows:
                        rectangle_hit["source_rows"] = list(source_rows)
                    elif hasattr(geometry, "source_rows"):
                        rectangle_hit["source_rows"] = list(geometry.source_rows)
                    if bullet:
                        # A later measure or target can tie the band at zero distance.
                        best_distance = 0.0
                        result = rectangle_hit
                        continue
                    if layer.mark in _FILLED_HIT_MARKS and len(self.spec.layers) > 1:
                        body_hit = rectangle_hit
                        break
                    return rectangle_hit
            if body_hit is not None:
                continue
            for row_index, (x0, y0, x1, y1) in enumerate(geometry.segments):
                if check_row_style and not self._geometry_visible(geometry, layer, row_index):
                    continue
                if bullet:
                    # Targets are axis-aligned. Clamp directly so an exact hit
                    # stays at distance zero even over a filled band.
                    nearest_x = min(max(float(x), min(x0, x1)), max(x0, x1))
                    nearest_y = min(max(float(y), min(y0, y1)), max(y0, y1))
                else:
                    dx, dy = x1 - x0, y1 - y0
                    denominator = dx * dx + dy * dy
                    amount = ((float(x) - x0) * dx + (float(y) - y0) * dy) / denominator if denominator else 0.0
                    amount = max(0.0, min(1.0, amount))
                    nearest_x, nearest_y = x0 + amount * dx, y0 + amount * dy
                distance = (nearest_x - float(x)) ** 2 + (nearest_y - float(y)) ** 2
                if distance <= best_distance:
                    best_distance = distance
                    result = {
                        "layer": layer.id,
                        "mark": layer.mark,
                        "row_index": getattr(geometry, "source_row", row_index),
                        "part": getattr(geometry, "part", "mark"),
                        "x": nearest_x,
                        "y": nearest_y,
                    }
            for polygon in geometry.polygons if hasattr(geometry, 'source_rows') else ():
                inside = False
                distance = float('inf')
                for (ax,ay),(bx,by) in zip(polygon, polygon[1:]+polygon[:1]):
                    if (ay > y) != (by > y) and x < (bx-ax)*(y-ay)/(by-ay)+ax:
                        inside = not inside
                    dx,dy=bx-ax,by-ay
                    t=max(0.,min(1.,((x-ax)*dx+(y-ay)*dy)/(dx*dx+dy*dy))) if dx*dx+dy*dy else 0.
                    distance=min(distance,(ax+t*dx-x)**2+(ay+t*dy-y)**2)
                if inside: distance=0.
                if distance <= best_distance:
                    best_distance=distance
                    result=dict(layer=layer.id, mark=layer.mark, row_index=getattr(geometry,'source_row',0), part=getattr(geometry,'part','mark'), x=x, y=y)
            # Copy fit contributors once, even when many sampled points tie.
            if result is not previous_result and result is not None and geometry.summary_rows:
                result["source_rows"] = list(geometry.summary_rows)
            if result is not None and result is not previous_result and hasattr(geometry, 'source_rows'):
                result['source_rows'] = list(getattr(geometry,'source_rows', (result['row_index'],)))
                if getattr(geometry, 'label', ''):
                    result['label'] = geometry.label
        return body_hit if body_hit is not None else result

    def accessibility(self) -> List[Dict[str, Any]]:
        """Return a stable tabular summary for headless accessibility clients."""
        rows: List[Dict[str, Any]] = [{
            "role": "chart",
            "label": self.spec.title or "Moxi plot",
            "layer_count": len(self.spec.layers),
        }]
        for layer in self.spec.layers:
            rows.append({
                "role": "mark",
                "layer": layer.id,
                "mark": layer.mark,
                "label": layer.label or layer.mark,
                "x_field": layer.x,
                "y_field": layer.y,
                "x2_field": layer.x2,
                "y2_field": layer.y2,
                "color_field": layer.color_field or layer.fill_field,
                "size_field": layer.size_field,
                "opacity_field": layer.opacity_field,
                "row_count": self.data.row_count,
            })
        from .specialized import LayoutVersion, layout
        for layer in self.spec.layers:
            if layer.layout_version == LayoutVersion.SPECIALIZED:
                result = layout(layer, self.data)
                rows.extend(dict(row, layer=layer.id, role="row") for row in result.rows)
                rows.extend(dict(layer=layer.id, role="glyph", label=glyph.label,
                                 part=glyph.part, source_rows=list(glyph.source_rows))
                            for glyph in result.glyphs if glyph.label)
        return rows

    def _wave_a_layer(self):
        from .specialized import LayoutVersion, WaveAMark
        if len(self.spec.layers) == 1:
            layer = self.spec.layers[0]
            if layer.layout_version == LayoutVersion.SPECIALIZED and layer.mark in WaveAMark._value2member_map_:
                return layer
        return None

    def _wave_a_labels(self):
        """Yield (text, x, y, optional swatch color) outside the mark area."""
        from .specialized import PALETTE, WaveAMark
        layer = self._wave_a_layer()
        if layer is None:
            return
        left, top, width, height, *_ = self._layout()
        values = self.data.column(layer.x)
        reverse = layer.mark in (WaveAMark.GANTT, WaveAMark.PYRAMID)
        on_y = layer.horizontal or reverse
        spacing = (height if on_y else width) / len(values)
        stride = max(1, min(len(values), math.ceil(14 / spacing)))
        capacity = int(((left - 8) if on_y else (spacing * stride - 4)) / 7)
        for index in range(0, len(values), stride):
            row = len(values) - 1 - index if reverse else index
            label = _fit_label(str(values[row]), capacity)
            if not label:
                continue
            if on_y:
                x = left - 6 - len(label) * 7
                y = top + height - (index + 0.5) * spacing - 4
                if y < top or y + 8 > top + height:
                    continue
            else:
                x = left + (index + 0.5) * spacing - len(label) * 3.5
                y = top + height + 9
                if x < left or x + len(label) * 7 > left + width:
                    continue
            if 0 <= y <= self.height - 9 and 0 <= x <= self.width - len(label) * 7:
                yield label, round(x), round(y), None
        names = ("Left", "Right") if layer.mark == WaveAMark.PYRAMID else layer.series_fields
        slot = width / max(1, len(names))
        for i, name in enumerate(names):
            label = _fit_label(name, int((slot - 18) / 7))
            if label and self.height - 24 > top + height + 18:
                yield label, round(left + i * slot + 13), self.height - 24, PALETTE[i % len(PALETTE)]

    def _position_label(self, text, x, baseline, anchor=_LabelAnchor.START, swatch=None):
        """Fit an anchored label to the E01 seven-pixel text cell contract."""
        space = self.width - x
        if anchor is _LabelAnchor.END:
            space = x
        elif anchor is _LabelAnchor.MIDDLE:
            space = 2 * min(x, self.width - x)
        text = _fit_label(str(text), int(space / 7))
        if not text:
            return None
        label = _PlotLabel(text, x, baseline, anchor, swatch)
        _, x, y, _ = label.cell
        if 0 <= x <= self.width - len(text) * 7 and 0 <= y <= self.height - 9:
            return label
        return None

    def _radial_labels(self, layer, left, top, width, height):
        """Pinned Wave B category legends, radar indicators and gauge value.

        The pin has no single-series polar tick labels or wedge percentages.
        Legends use the existing bottom margin, leaving mark geometry untouched.
        """
        from .specialized import PALETTE
        from .wave_b import WaveBMark
        mark = WaveBMark(layer.mark)
        categories = self.data.column(layer.x)
        names = []
        if mark in (WaveBMark.PIE, WaveBMark.DONUT, WaveBMark.POLAR_BAR,
                    WaveBMark.NIGHTINGALE, WaveBMark.RADIALBAR):
            names = categories
        elif mark is WaveBMark.RADAR:
            names = layer.series_fields or [layer.y]
            radius = .45 * min(width, height) + 8
            for index, name in enumerate(categories):
                angle = math.pi / 2 - 2 * math.pi * index / len(categories)
                cosine = math.cos(angle)
                anchor = (_LabelAnchor.START if cosine > .3 else
                          _LabelAnchor.END if cosine < -.3 else _LabelAnchor.MIDDLE)
                yield self._position_label(name, left + width / 2 + radius * cosine,
                                           top + height / 2 - radius * math.sin(angle) + 4, anchor)
        elif mark is WaveBMark.GAUGE:
            value = float(self.data.column(layer.y)[0])
            # The pinned _format_fixed rounds halves away from zero, with a
            # float-string fallback past the exactly representable integer range.
            text = str(value)
            if abs(value) * 10 <= 2**53:
                scaled = math.floor(abs(value) * 10 + .5)
                sign = "-" if value < 0 and scaled else ""
                text = f"{sign}{scaled // 10}.{scaled % 10}"
            yield self._position_label(text,
                                       left + width / 2, top + height / 2 + .45 * min(width, height) * .35,
                                       _LabelAnchor.MIDDLE)
        if names:
            stride = max(1, math.ceil(len(names) / max(1, int(width / 32))))
            slot = width / math.ceil(len(names) / stride)
            for slot_index, index in enumerate(range(0, len(names), stride)):
                text = _fit_label(str(names[index]), int((slot - 18) / 7))
                if text and self.height - 24 >= top + height + 4:
                    yield self._position_label(text, left + slot_index * slot + 13,
                                               self.height - 15, swatch=PALETTE[index % len(PALETTE)])

    def _plot_labels(self):
        """Shared, noninteractive text for SVG, software PNG and vector PDF.

        Labels retain SVG anchors and expose fitted E01 top-left text cells.
        Source labels remain intact in the spec/table even when fitted or sampled.
        """
        for text, x, y, swatch in self._wave_a_labels():
            yield _PlotLabel(text, x, y + 9, swatch=swatch)
        from .specialized import CatalogMark, LayoutVersion, layout
        from .specialized_c import WaveCMark, flow_calendar_labels
        from .wave_b import RADIAL
        if len(self.spec.layers) != 1:
            return
        layer = self.spec.layers[0]
        if layer.layout_version != LayoutVersion.SPECIALIZED:
            return
        left, top, width, height, *_ = self._layout()
        candidates = []
        if layer.mark == CatalogMark.FUNNEL:
            # Read the ranked glyphs, preserving exact source-value ordering.
            # The existing bottom margin holds a fitted category legend without
            # changing band geometry, layout, or interaction targets.
            stages = [geometry for _, geometry in self._render_geometries()]
            stride = max(1, math.ceil(len(stages) / max(1, int(width / 32))))
            slot = width / math.ceil(len(stages) / stride)
            for slot_index, index in enumerate(range(0, len(stages), stride)):
                stage = stages[index]
                text = _fit_label(stage.label, int((slot - 18) / 7))
                if text and self.height - 24 >= top + height + 4:
                    candidates.append(self._position_label(
                        text, left + slot_index * slot + 13, self.height - 15,
                        swatch=stage.colors[0]))
        if layer.mark in (CatalogMark.ARC, CatalogMark.PARALLEL, CatalogMark.BUMP):
            for _, geometry in self._render_geometries():
                if geometry.part == "arc-node":
                    x, y = geometry.points[0]
                elif geometry.part in ("dimension", "stage", "rank") and geometry.segments:
                    x, y, *_ = geometry.segments[0]
                    if geometry.part == "rank":
                        x, y = x - 14, y - 12
                else:
                    continue
                candidates.append(self._position_label(geometry.label, x, y + 16, _LabelAnchor.MIDDLE))
        for text, x, y, align in flow_calendar_labels(layer, self.data, left, top, width, height):
            candidates.append(self._position_label(text, x, y, _LabelAnchor(align)))
        if layer.mark in RADIAL:
            candidates.extend(self._radial_labels(layer, left, top, width, height))
        order = list(range(len(candidates)))
        if layer.mark == WaveCMark.SANKEY:
            nodes = [glyph for glyph in layout(layer, self.data).glyphs
                     if glyph.part.startswith("node:")]
            # Larger displayed nodes claim space first; pixel-height ties stay stable.
            order.sort(key=lambda i: -round((nodes[i].bounds[3]-nodes[i].bounds[1])*height))
        occupied = []
        accepted = []
        for index in order:
            label = candidates[index]
            if label is None:
                continue
            text, x, y, swatch = label.cell
            bounds = (x - 13 if swatch else x, y, x + len(text) * 7, y + 9)
            a, b, c, d = bounds
            if any(a < right + 2 and c + 2 > left and b < bottom + 2 and d + 2 > top
                   for left, top, right, bottom in occupied):
                continue
            occupied.append(bounds)
            accepted.append((index, label))
        # Priority controls admission only. Preserve source order in every export.
        for _, label in sorted(accepted, key=lambda item: item[0]):
            yield label

    def _layout(self) -> Tuple[float, float, float, float, float, float, float, float]:
        from .specialized import LayoutVersion
        from .wave_b import WaveBMark
        layer = self._wave_a_layer()
        if layer is not None:
            from .specialized import WaveAMark
            left = 54.
            if layer.horizontal or layer.mark in (WaveAMark.GANTT, WaveAMark.PYRAMID):
                longest = max(len(str(v)) for v in self.data.column(layer.x))
                left = max(left, min(self.width / 3, longest * 7 + 8))
            return left, 18., max(1., self.width - left - 18.), max(1., self.height - 70.), 0., 1., 0., 1.
        from .specialized_c import WaveCMark
        if len(self.spec.layers) == 1 and self.spec.layers[0].layout_version == LayoutVersion.SPECIALIZED:
            mark = self.spec.layers[0].mark
            width, height = max(1., self.width-80.), max(1., self.height-80.)
            if mark == WaveCMark.CHORD:
                side = min(width,height)
                return 48+(width-side)/2, 28+(height-side)/2, side, side, 0., 1., 0., 1.
            if mark in (WaveCMark.CALENDAR, WaveCMark.SANKEY):
                reserve = min(16.,height-1) if mark == WaveCMark.CALENDAR else 0.
                return 48., 28.+reserve, width, height-reserve, 0., 1., 0., 1.
        if any(layer.layout_version == LayoutVersion.SPECIALIZED and layer.mark in WaveBMark._value2member_map_ for layer in self.spec.layers):
            return 48., 28., max(1., self.width-80.), max(1., self.height-64.), 0., 1., 0., 1.
        return 54.0, 18.0, max(1.0, self.width - 72.0), max(1.0, self.height - 48.0), 0.0, 1.0, 0.0, 1.0

    def _transform_for_layer(self, layer: Any) -> Optional[Any]:
        """Return the transform matching this layer's recipe occurrence."""
        occurrence = 0
        for candidate in self.spec.layers:
            if candidate.mark == layer.mark:
                occurrence += 1
            if candidate.id == layer.id:
                break
        matches = [transform for transform in self.spec.transforms if transform.kind == layer.mark]
        if not matches:
            return None
        return matches[min(max(occurrence - 1, 0), len(matches) - 1)]

    def _histogram_geometry(self, transform: Any, density: bool = False) -> _Geometry:
        rows = list(_finite_rows(self.data.column(transform.field)))
        values = [value for _, value in rows]
        bins = max(1, int(transform.limit))
        if not values:
            return _Geometry("line" if density else "bars", (0.0, 1.0), (0.0, 1.0))
        minimum, maximum, width, indices = _bin_axis(values, bins)
        source_groups: List[List[int]] = [[] for _ in range(bins)]
        for (row, _), index in zip(rows, indices):
            source_groups[index].append(row)
        counts = [len(group) for group in source_groups]
        contributors = tuple(tuple(group) for group in source_groups)
        if density:
            # Density uses its own vertical scale. Keep the same proportions
            # in count units if the normalizing factor or peak overflows.
            divisor = len(values) * width
            if not math.isfinite(divisor) or not math.isfinite(max(counts) / divisor):
                divisor = 1.0
            points = []
            for index, count in enumerate(counts):
                lower = minimum + index * width
                points.append((lower, count / divisor))
            maximum_y = max((point[1] for point in points), default=1.0)
            return _Geometry("line", (minimum, maximum), (0.0, maximum_y if maximum_y > 0.0 else 1.0), points=points, source_groups=contributors)
        rects = []
        for index, count in enumerate(counts):
            lower = minimum + index * width
            upper = maximum if index == bins - 1 else lower + width
            rects.append((lower, 0.0, upper, float(count), float(count)))
        maximum_y = max(counts, default=1)
        return _Geometry("bars", (minimum, maximum), (0.0, float(maximum_y) if maximum_y > 0 else 1.0), rects=rects, source_groups=contributors)

    def _ecdf_geometry(self, transform: Any) -> _Geometry:
        rows = sorted(_finite_rows(self.data.column(transform.field)), key=lambda item: item[1])
        values = [value for _, value in rows]
        if not values:
            return _Geometry("line", (0.0, 1.0), (0.0, 1.0))
        points = [(value, (index + 1) / float(len(values))) for index, value in enumerate(values)]
        return _Geometry("line", _point_domain(values), (0.0, 1.0), points=points,
                         point_rows=tuple(row for row, _ in rows))

    def _regression_geometry(self, transform: Any) -> _Geometry:
        x_values = self.data.column(transform.field)
        y_values = self.data.column(transform.second_field)
        xs, ys = [], []
        source_rows = []
        for row, (x_value, y_value) in enumerate(zip(x_values, y_values)):
            try:
                x, y = float(x_value), float(y_value)
            except (TypeError, ValueError):
                continue
            if math.isfinite(x) and math.isfinite(y):
                xs.append(x)
                ys.append(y)
                source_rows.append(row)
        count = len(xs)
        if not count:
            return _Geometry("line", (0.0, 1.0), (0.0, 1.0))
        sum_x = sum(xs)
        sum_y = sum(ys)
        y_scale = sum(map(abs, ys))
        condition = 2 ** -12
        if math.isfinite(y_scale) and abs(sum_y) <= condition * y_scale:
            sum_y = math.fsum(ys)
        sum_xx = sum(map(operator.mul, xs, xs))
        sum_xy = sum(map(operator.mul, xs, ys))
        denominator = count * sum_xx - sum_x * sum_x
        numerator = count * sum_xy - sum_x * sum_y
        minimum, maximum = min(xs), max(xs)
        samples = max(2, int(transform.limit))
        constant_x = minimum == maximum
        constant_y = ys.count(ys[0]) == count
        # Bound absolute products without allocating another pass of products.
        max_x = max(abs(minimum), abs(maximum))
        product_scale = count * max_x * y_scale + abs(sum_x * sum_y)
        # Near zero, a relative tolerance can itself round to zero. Allow
        # for absolute rounding error in the n² scaled moment products.
        moment_floor = count ** 2 * float_info.min
        reliable = constant_y or abs(numerator) > max(condition * product_scale, moment_floor)
        if not reliable:
            # Mirrored observations cancel exactly in both sum(x) and
            # sum(x*y). Even a one-ulp asymmetry needs the ordinary guard.
            if ys == ys[::-1] and xs == list(map(operator.neg, reversed(xs))):
                numerator = 0.0
                reliable = True
            else:
                reliable = (count ** 2 * max_x * max(max_x, max(map(abs, ys))) <= 2 ** 52
                            and count * y_scale <= 2 ** 52
                            and all(map(float.is_integer, xs)) and all(map(float.is_integer, ys)))
        slope = numerator / denominator if denominator else 0.0
        intercept = (sum_y - slope * sum_x) / float(count)
        if constant_x:
            minimum -= 0.5
            maximum += 0.5
        points = []
        for index in range(samples):
            fraction = index / float(samples - 1)
            x = minimum + fraction * (maximum - minimum)
            points.append((x, ys[0] if constant_y else intercept + slope * x))
        x_domain, y_domain = _domain(xs), _domain([y for _, y in points])
        # Keep ordinary arithmetic, but do not trust a difference of nearly
        # equal moments or an axis that cannot retain its sampled spacing.
        moment_scale = count * sum_xx + sum_x * sum_x
        stable = (not constant_x and reliable and all(map(math.isfinite,
                  (moment_scale, product_scale, y_scale, numerator, denominator)))
                  and denominator > max(condition * moment_scale, moment_floor))
        if stable:
            # Bound interpolation and domain-rounding errors in source units.
            # Well-spaced ordinary axes need no per-sample reprojection pass.
            x_precision = max(math.ulp(minimum), math.ulp(maximum))
            y_precision = max(math.ulp(intercept), math.ulp(slope * minimum),
                              math.ulp(slope * maximum), abs(slope) * x_precision)
            horizontal = constant_y or not numerator
            precise_axes = (all(map(math.isfinite, (*x_domain, *y_domain, *points[0], *points[-1])))
                            and maximum - minimum > 2 ** 44 * x_precision
                            and (abs(_point_scale(points[0][1], y_domain, 1.0) - 0.5) <= 2 ** -40
                                 if horizontal else
                                 abs(points[-1][1] - points[0][1]) > 2 ** 44 * y_precision))
        if stable and not precise_axes:
            for index, (x, y) in enumerate(points):
                fraction = index / float(samples - 1)
                expected_x = 1 / 22 + 10 / 11 * fraction
                expected_y = (0.5 if constant_y or not numerator else
                              1 / 22 + 10 / 11 * (fraction if numerator > 0 else 1 - fraction))
                if (not math.isfinite(x) or not math.isfinite(y)
                        or not abs(_point_scale(x, x_domain, 1.0) - expected_x) <= 2 ** -40
                        or not abs(_point_scale(y, y_domain, 1.0) - expected_y) <= 2 ** -40):
                    stable = False
                    break
        if stable:
            return _Geometry("line", x_domain, y_domain,
                             points=points, summary_rows=tuple(source_rows))
        geometry = _regression_reference(list(zip(xs, ys)), samples)
        geometry.summary_rows = tuple(source_rows)
        return geometry

    def _box_geometry(self, transform: Any) -> _Geometry:
        values = self.data.column(transform.field)
        group_field = transform.second_field
        groups: List[Any] = []
        grouped: Dict[Any, List[float]] = {}
        group_rows: Dict[Any, List[int]] = {}
        group_values = self.data.columns.get(group_field, []) if group_field else []
        for index, value in enumerate(values):
            try:
                number = float(value)
            except (TypeError, ValueError):
                continue
            if not math.isfinite(number):
                continue
            group = group_values[index] if index < len(group_values) else "all"
            if group not in grouped:
                groups.append(group)
                grouped[group] = []
                group_rows[group] = []
            grouped[group].append(number)
            group_rows[group].append(index)
        boxes = []
        all_extrema: List[float] = []
        for group_index, group in enumerate(groups):
            ordered = sorted(grouped[group])
            if not ordered:
                continue
            low, high = ordered[0], ordered[-1]
            q1 = ordered[int((len(ordered) - 1) * 0.25)]
            median = ordered[int((len(ordered) - 1) * 0.50)]
            q3 = ordered[int((len(ordered) - 1) * 0.75)]
            boxes.append((float(group_index), float(group_index) + 0.8, q1, q3, low, high, median))
            all_extrema.extend((low, high))
        if not boxes:
            return _Geometry("box", (0.0, 1.0), (0.0, 1.0))
        return _Geometry("box", (-0.2, max(1.0, float(len(boxes)) - 0.2)), _point_domain(all_extrema),
                         boxes=boxes, source_groups=tuple(tuple(group_rows[group]) for group in groups))

    def _heatmap_geometry(self, transform: Any, kind: str) -> _Geometry:
        x_values = self.data.column(transform.field)
        y_values = self.data.column(transform.second_field)
        pairs = []
        source_rows = []
        for row, (x_value, y_value) in enumerate(zip(x_values, y_values)):
            try:
                x, y = float(x_value), float(y_value)
            except (TypeError, ValueError):
                continue
            if math.isfinite(x) and math.isfinite(y):
                pairs.append((x, y))
                source_rows.append(row)
        bins_x, bins_y = max(1, int(transform.limit)), max(1, int(transform.window))
        if not pairs:
            return _Geometry(kind, (0.0, 1.0), (0.0, 1.0))
        minimum_x, maximum_x, width_x, x_bins = _bin_axis([x for x, _ in pairs], bins_x)
        minimum_y, maximum_y, width_y, y_bins = _bin_axis([y for _, y in pairs], bins_y)
        counts = [0] * (bins_x * bins_y)
        source_groups: Dict[int, List[int]] = {}
        for row, index_x, index_y in zip(source_rows, x_bins, y_bins):
            index = index_y * bins_x + index_x
            counts[index] += 1
            source_groups.setdefault(index, []).append(row)
        maximum_count = max(counts, default=1)
        rects = []
        contributors = []
        for index_y in range(bins_y):
            for index_x in range(bins_x):
                count = counts[index_y * bins_x + index_x]
                if count == 0:
                    continue
                lower_x = minimum_x + index_x * width_x
                lower_y = minimum_y + index_y * width_y
                rects.append((lower_x, lower_y, lower_x + width_x, lower_y + width_y, float(count) / maximum_count))
                contributors.append(tuple(source_groups[index_y * bins_x + index_x]))
        return _Geometry(kind, (minimum_x, maximum_x), (minimum_y, maximum_y), rects=rects, source_groups=tuple(contributors))

    def _error_geometry(self, layer: Any) -> _Geometry:
        x_values = _numeric_or_categories(self.data.column(layer.x))
        raw_y_values = self.data.column(layer.y)
        endpoints = self.data.columns.get(layer.y2, []) if layer.y2 else []
        rows = []
        for index, (x, raw_y) in enumerate(zip(x_values, raw_y_values)):
            try:
                y = float(raw_y)
            except (TypeError, ValueError):
                continue
            if math.isfinite(y):
                rows.append((index, x, y))
        if not rows:
            return _Geometry("errors", (0.0, 1.0), (0.0, 1.0))
        y_min, y_max = min(y for _, _, y in rows), max(y for _, _, y in rows)
        if endpoints:
            valid_endpoints = _finite_values(endpoints)
            if valid_endpoints:
                y_min, y_max = min(y_min, min(valid_endpoints)), max(y_max, max(valid_endpoints))
        span = max((y_max - y_min) * 0.03, 1.0e-6)
        errors = []
        centers = []
        for index, x, y in rows:
            try:
                endpoint = float(endpoints[index]) if index < len(endpoints) else float("nan")
            except (TypeError, ValueError):
                endpoint = float("nan")
            lower, upper = (min(y, endpoint), max(y, endpoint)) if math.isfinite(endpoint) else (y - span, y + span)
            errors.append((x_values[index], lower, upper))
            centers.append((x, y))
        all_y = [value for _, lower, upper in errors for value in (lower, upper)]
        # Missing observations leave gaps in the input, but not in the geometry.
        return _Geometry("errors", _domain([x for _, x, _ in rows]), _domain(all_y),
                         points=centers, errors=errors, point_rows=tuple(i for i, _, _ in rows))

    def _row_style(self, layer: Any, row_index: int) -> Tuple[ColorValue, float, float]:
        """Resolve the portable per-row visual channels used by catalog marks."""
        color: ColorValue = tuple(float(value) for value in layer.color)  # type: ignore[assignment]
        color_field = layer.fill_field or layer.color_field or layer.stroke_field
        values = self.data.columns.get(color_field, []) if color_field else []
        if values and row_index < len(values):
            raw_value = values[row_index]
            numeric_values = _finite_values(values)
            if len(numeric_values) == len(values) and numeric_values:
                low, high = min(numeric_values), max(numeric_values)
                try:
                    numeric = float(raw_value)
                except (TypeError, ValueError):
                    numeric = (low + high) * 0.5
                fraction = 0.5 if high == low else (numeric - low) / (high - low)
                fraction = max(0.0, min(1.0, fraction))
                color = (fraction, 0.35, 1.0 - fraction, 1.0)
            else:
                categories: List[str] = []
                for value in values:
                    key = repr(value)
                    if key not in categories:
                        categories.append(key)
                category = repr(raw_value)
                palette = (
                    (0.25, 0.75, 1.0, 1.0),
                    (1.0, 0.45, 0.30, 1.0),
                    (0.40, 0.85, 0.55, 1.0),
                    (0.95, 0.65, 0.20, 1.0),
                    (0.75, 0.45, 1.0, 1.0),
                    (1.0, 0.75, 0.35, 1.0),
                )
                color = palette[categories.index(category) % len(palette)]
        opacity = 1.0
        opacity_values = self.data.columns.get(layer.opacity_field, []) if layer.opacity_field else []
        if row_index < len(opacity_values):
            try:
                opacity = max(0.0, min(1.0, float(opacity_values[row_index])))
            except (TypeError, ValueError):
                pass
        size = float(layer.size)
        size_values = self.data.columns.get(layer.size_field, []) if layer.size_field else []
        if row_index < len(size_values):
            try:
                candidate = float(size_values[row_index])
                if math.isfinite(candidate) and candidate > 0.0:
                    size = candidate
            except (TypeError, ValueError):
                pass
        return color, opacity, size

    def _group_values(self, layer: Any, count: int) -> List[Any]:
        field = layer.color_field or layer.fill_field
        values = self.data.columns.get(field, []) if field else []
        return [values[index] if index < len(values) else "all" for index in range(count)]

    @staticmethod
    def _step(values: Sequence[float], fallback: float = 1.0) -> float:
        unique = sorted(set(values))
        gaps = [right - left for left, right in zip(unique, unique[1:]) if right > left]
        return min(gaps) if gaps else max(fallback, 1.0)

    @staticmethod
    def _sector(start: float, end: float, outer: float, inner: float = 0.0) -> List[Tuple[float, float]]:
        span = max(1, int(math.ceil(abs(end - start) * 10.0)))
        points = [(0.0, 0.0)] if inner <= 0.0 else []
        for index in range(span + 1):
            angle = start + (end - start) * index / float(span)
            points.append((math.cos(angle) * outer, math.sin(angle) * outer))
        if inner > 0.0:
            for index in range(span, -1, -1):
                angle = start + (end - start) * index / float(span)
                points.append((math.cos(angle) * inner, math.sin(angle) * inner))
        return points

    def _catalog_geometry(self, layer: Any) -> _Geometry:
        """Produce static geometry while retaining the shared row boundary.

        These layouts intentionally consume ordinary columns.  They are not a
        claim of upstream nested-array parity; they are the deterministic,
        renderer-neutral geometry that lets the same PlotSpec exercise Python,
        Mojo, export, hit testing, and accessibility paths.
        """
        x_values = _numeric_or_categories(self.data.column(layer.x))
        y_values = _numeric_or_categories(self.data.column(layer.y))
        count = min(len(x_values), len(y_values))
        if count == 0:
            return _Geometry("points", (0.0, 1.0), (0.0, 1.0))
        mark = layer.mark
        x2_values = _numeric_or_categories(self.data.columns[layer.x2]) if layer.x2 and layer.x2 in self.data.columns else []
        y2_values = _numeric_or_categories(self.data.columns[layer.y2]) if layer.y2 and layer.y2 in self.data.columns else []
        colors: List[ColorValue] = []
        opacities: List[float] = []
        sizes: List[float] = []

        def style(index: int) -> None:
            color, opacity, size = self._row_style(layer, index)
            colors.append(color)
            opacities.append(opacity)
            sizes.append(size)

        if mark in {"grouped_bar", "stacked_bar"}:
            groups = self._group_values(layer, count)
            unique_groups: List[str] = []
            for value in groups:
                key = repr(value)
                if key not in unique_groups:
                    unique_groups.append(key)
            x_step = self._step(x_values, fallback=1.0)
            outer = x_step * 0.82
            rects: List[Tuple[float, float, float, float, float]] = []
            points: List[Tuple[float, float]] = []
            positive: Dict[float, float] = {}
            negative: Dict[float, float] = {}
            for index in range(count):
                group_index = unique_groups.index(repr(groups[index]))
                if mark == "grouped_bar":
                    slot = outer / max(1.0, float(len(unique_groups)))
                    left = x_values[index] - outer * 0.5 + slot * group_index + slot * 0.08
                    right = x_values[index] - outer * 0.5 + slot * (group_index + 1) - slot * 0.08
                    bottom, top = 0.0, y_values[index]
                else:
                    slot = outer
                    left, right = x_values[index] - slot * 0.5, x_values[index] + slot * 0.5
                    key = x_values[index]
                    if y_values[index] >= 0.0:
                        bottom = positive.get(key, 0.0)
                        top = bottom + y_values[index]
                        positive[key] = top
                    else:
                        top = negative.get(key, 0.0)
                        bottom = top + y_values[index]
                        negative[key] = bottom
                rects.append((left, bottom, right, top, 1.0))
                points.append(((left + right) * 0.5, (bottom + top) * 0.5))
                style(index)
            stacked_extrema = list(y_values[:count])
            stacked_extrema.extend(positive.values())
            stacked_extrema.extend(negative.values())
            return _Geometry("bars", _body_domain(x_values, rects), _domain([0.0] + stacked_extrema), points=points, rects=rects, colors=colors, opacities=opacities, sizes=sizes)

        if mark == "waterfall":
            width = self._step(x_values, fallback=1.0) * 0.72
            rects, points = [], []
            running = 0.0
            extrema = [0.0]
            for index in range(count):
                bottom = running
                running += y_values[index]
                top = running
                rects.append((x_values[index] - width * 0.5, min(bottom, top), x_values[index] + width * 0.5, max(bottom, top), 1.0))
                points.append((x_values[index], (bottom + top) * 0.5))
                extrema.extend((bottom, top))
                style(index)
            return _Geometry("bars", _body_domain(x_values, rects), _domain(extrema), points=points, rects=rects, colors=colors, opacities=opacities, sizes=sizes)

        if mark == "candlestick":
            width = self._step(x_values, fallback=1.0) * 0.62
            opens = y2_values if y2_values else (
                _numeric_or_categories(self.data.columns[layer.median_field])
                if layer.median_field and layer.median_field in self.data.columns else y_values
            )
            low_values = _numeric_or_categories(self.data.columns[layer.stat_low_field]) if layer.stat_low_field and layer.stat_low_field in self.data.columns else []
            high_values = _numeric_or_categories(self.data.columns[layer.stat_high_field]) if layer.stat_high_field and layer.stat_high_field in self.data.columns else []
            rects, segments, points, extrema = [], [], [], []
            for index in range(count):
                opened = opens[index] if index < len(opens) else y_values[index]
                closed = y_values[index]
                low = low_values[index] if index < len(low_values) else min(opened, closed)
                high = high_values[index] if index < len(high_values) else max(opened, closed)
                rects.append((x_values[index] - width * 0.5, min(opened, closed), x_values[index] + width * 0.5, max(opened, closed), 1.0))
                segments.append((x_values[index], low, x_values[index], high))
                points.append((x_values[index], closed))
                extrema.extend((low, high))
                style(index)
            x_domain = _body_domain(x_values, rects)
            return _Geometry("candlestick", x_domain, _domain(extrema), points=points, rects=rects, segments=segments, colors=colors, opacities=opacities, sizes=sizes)

        if mark in _INTERVAL_MARKS:
            y_step = self._step(y_values, fallback=1.0)
            x_step = self._step(x_values + x2_values[:count], fallback=1.0)
            rects, points = [], []
            x_domain_values = list(x_values)
            y_domain_values = list(y_values)
            for index in range(count):
                if index < len(x2_values):
                    left, right = sorted((x_values[index], x2_values[index]))
                    top, bottom = y_values[index] - y_step * 0.32, y_values[index] + y_step * 0.32
                elif index < len(y2_values):
                    left, right = x_values[index] - x_step * 0.32, x_values[index] + x_step * 0.32
                    top, bottom = sorted((y_values[index], y2_values[index]))
                else:
                    left, right = x_values[index] - x_step * 0.36, x_values[index] + x_step * 0.36
                    top, bottom = y_values[index] - y_step * 0.32, y_values[index] + y_step * 0.32
                rects.append((left, top, right, bottom, 1.0))
                points.append(((left + right) * 0.5, (top + bottom) * 0.5))
                x_domain_values.extend((left, right))
                y_domain_values.extend((top, bottom))
                style(index)
            return _Geometry("bars", _domain(x_domain_values), _domain(y_domain_values), points=points, rects=rects, colors=colors, opacities=opacities, sizes=sizes)

        if mark == "lollipop":
            endpoints = [(x_values[index], 0.0, y_values[index]) for index in range(count)]
            for index in range(count):
                style(index)
            return _Geometry("errors", _domain(x_values), _domain([0.0] + y_values), points=list(zip(x_values[:count], y_values[:count])), errors=endpoints, colors=colors, opacities=opacities, sizes=sizes)

        if mark in {"pie", "donut", "nightingale", "polar", "polar_bar", "radialbar", "gauge"}:
            values = [max(0.0, value) for value in y_values[:count]]
            total = sum(values) or float(max(1, count))
            start = -3.0 * math.pi / 4.0 if mark == "gauge" else -math.pi / 2.0
            span = 1.5 * math.pi if mark == "gauge" else 2.0 * math.pi
            polygons, points = [], []
            for index, value in enumerate(values):
                fraction = value / total if sum(values) else 1.0 / max(1.0, float(count))
                end = start + span * fraction
                normalized = value / max(values or [1.0])
                outer = 1.0 if mark in {"pie", "donut"} else 0.35 + 0.65 * normalized
                inner = 0.45 if mark in {"donut", "gauge", "radialbar"} else 0.0
                polygons.append(self._sector(start, end, outer, inner))
                middle = (start + end) * 0.5
                points.append((math.cos(middle) * (outer + inner) * 0.5, math.sin(middle) * (outer + inner) * 0.5))
                style(index)
                start = end
            return _Geometry("polygons", (-1.1, 1.1), (-1.1, 1.1), points=points, polygons=polygons, colors=colors, opacities=opacities, sizes=sizes)

        if mark == "radar":
            maximum = max(max(y_values[:count]), 1.0)
            points = []
            for index, value in enumerate(y_values[:count]):
                angle = -math.pi / 2.0 + 2.0 * math.pi * index / max(1.0, float(count))
                radius = max(0.0, value) / maximum
                points.append((math.cos(angle) * radius, math.sin(angle) * radius))
            if points:
                colors.append(self._row_style(layer, 0)[0])
                opacities.append(self._row_style(layer, 0)[1])
                sizes.append(self._row_style(layer, 0)[2])
            return _Geometry("polygons", (-1.1, 1.1), (-1.1, 1.1), points=points, polygons=[points] if len(points) >= 3 else [], colors=colors, opacities=opacities, sizes=sizes)

        if mark == "calendar_heatmap":
            x_step = self._step(x_values, fallback=1.0)
            y_step = self._step(y_values, fallback=1.0)
            rects, points = [], []
            for index in range(count):
                rects.append((x_values[index] - x_step * 0.42, y_values[index] - y_step * 0.42, x_values[index] + x_step * 0.42, y_values[index] + y_step * 0.42, max(0.05, min(1.0, abs(y_values[index])))))
                points.append((x_values[index], y_values[index]))
                style(index)
            return _Geometry("calendar", _domain(x_values), _domain(y_values), points=points, rects=rects, colors=colors, opacities=opacities, sizes=sizes)

        if mark in {"graph", "sankey", "arc_diagram", "chord", "barbs", "effect_scatter"} and (x2_values or y2_values):
            segments, points = [], []
            x_domain_values, y_domain_values = list(x_values), list(y_values)
            for index in range(count):
                end_x = x2_values[index] if index < len(x2_values) else x_values[index]
                end_y = y2_values[index] if index < len(y2_values) else y_values[index]
                if mark == "barbs" and not (x2_values or y2_values):
                    end_x += 0.5
                segments.append((x_values[index], y_values[index], end_x, end_y))
                points.append((x_values[index], y_values[index]))
                x_domain_values.append(end_x)
                y_domain_values.append(end_y)
                style(index)
            return _Geometry("segments", _domain(x_domain_values), _domain(y_domain_values), points=points, segments=segments, colors=colors, opacities=opacities, sizes=sizes)

        if mark in {"beeswarm", "punchcard"}:
            points = []
            seen: Dict[float, int] = {}
            jitter = self._step(x_values, fallback=1.0) * 0.12
            for index in range(count):
                offset = seen.get(x_values[index], 0)
                seen[x_values[index]] = offset + 1
                points.append((x_values[index] + (offset % 2) * jitter * (1 if offset % 4 < 2 else -1), y_values[index]))
                style(index)
            return _Geometry("points", _domain([point[0] for point in points]), _domain(y_values), points=points, colors=colors, opacities=opacities, sizes=sizes)

        line_marks = {
            "violin", "ridgeline", "parallel", "contour", "contourf",
            "tricontour", "corrplot", "bump", "tree", "streamgraph",
        }
        if mark in line_marks:
            for index in range(count):
                style(index)
            return _Geometry("line", _domain(x_values), _domain(y_values), points=list(zip(x_values[:count], y_values[:count])), colors=colors, opacities=opacities, sizes=sizes)

        # Remaining catalog rows still receive one stable anchor and retain
        # every resolved visual channel for renderers that support markers.
        for index in range(count):
            style(index)
        return _Geometry("points", _domain(x_values), _domain(y_values), points=list(zip(x_values[:count], y_values[:count])), colors=colors, opacities=opacities, sizes=sizes)

    def _raw_geometry(self, layer: Any) -> _Geometry:
        transform = self._transform_for_layer(layer)
        if transform is not None:
            if layer.mark == "histogram":
                return self._histogram_geometry(transform)
            if layer.mark == "density":
                return self._histogram_geometry(transform, density=True)
            if layer.mark == "ecdf":
                return self._ecdf_geometry(transform)
            if layer.mark == "regression":
                return self._regression_geometry(transform)
            if layer.mark == "box":
                return self._box_geometry(transform)
            if layer.mark in _HEAT_MARKS:
                return self._heatmap_geometry(transform, layer.mark)
        if layer.mark == "error_bar":
            return self._error_geometry(layer)
        if layer.mark in {
            "grouped_bar", "stacked_bar", "pie", "donut", "lollipop", "waterfall",
            "candlestick", "bullet", "gantt", "span_chart", "beeswarm", "violin",
            "ridgeline", "nightingale", "polar", "polar_bar", "radialbar", "gauge",
            "radar", "population_pyramid", "parallel", "contour", "contourf",
            "tricontour", "corrplot", "calendar_heatmap", "punchcard", "marimekko",
            "funnel", "bump", "effect_scatter", "arc_diagram", "graph", "sankey",
            "sunburst", "tree", "treemap", "barbs", "chord", "streamgraph",
        }:
            return self._catalog_geometry(layer)
        if layer.mark in _SHARED_CARTESIAN_MARKS:
            xs = _cartesian_axis(self.data.column(layer.x))
            ys = _cartesian_axis(self.data.column(layer.y))
            rows = tuple(i for i, (x, y) in enumerate(zip(xs, ys))
                         if math.isfinite(x) and math.isfinite(y))
            return _Geometry("line" if layer.mark == "line" else "points",
                             _point_domain([xs[i] for i in rows]), _point_domain([ys[i] for i in rows]),
                             points=[(xs[i], ys[i]) for i in rows],
                             point_rows=rows if len(rows) != len(xs) else ())
        x_values = _numeric_or_categories(self.data.column(layer.x))
        y_values = _numeric_or_categories(self.data.column(layer.y))
        points = list(zip(x_values, y_values))
        kind = "line" if layer.mark == "step" else "points"
        return _Geometry(kind, _point_domain(x_values), _point_domain(y_values), points=points)

    def _shared_cartesian_domains(self):
        if len(self.spec.layers) < 2 or any(
            peer.mark not in _SHARED_CARTESIAN_MARKS for peer in self.spec.layers
        ):
            return None, None
        share_x = self.spec.shared_scales.get("x", True)
        share_y = self.spec.shared_scales.get("y", True)
        if not (share_x or share_y):
            return None, None
        # Collect unpadded values once for a render, then retain reference padding.
        points = [point for peer in self.spec.layers
                  for point in self._raw_geometry(peer).points]
        return (_point_domain([point[0] for point in points]) if share_x else None,
                _point_domain([point[1] for point in points]) if share_y else None)

    def _linear_reversed(self, channel: str) -> bool:
        # JSON may contain several settings for an axis. Like the native
        # setter, the last one replaces the earlier ones.
        for scale in reversed(self.spec.scales):
            if isinstance(scale, Mapping) and scale.get("channel") == channel:
                return scale.get("kind", "linear") == "linear" and scale.get("reverse") is True
        return False

    def _screen_geometry(self, layer: Any, shared_domains=None) -> _Geometry:
        raw = self._raw_geometry(layer)
        x_domain, y_domain = (self._shared_cartesian_domains()
                              if shared_domains is None else shared_domains)
        if x_domain is not None:
            raw.x_domain = x_domain
        if y_domain is not None:
            raw.y_domain = y_domain
        left, top, plot_width, plot_height, *_ = self._layout()

        reverse_x = self._linear_reversed("x")
        reverse_y = self._linear_reversed("y")

        def project(x: float, y: float) -> Tuple[float, float]:
            return (left + _point_scale(x, raw.x_domain, plot_width, reverse_x),
                    top + _point_scale(y, raw.y_domain, plot_height, not reverse_y))

        result = _Geometry(raw.kind, raw.x_domain, raw.y_domain, reverse_y=reverse_y)
        result.points = [project(x, y) for x, y in raw.points]
        result.point_rows = raw.point_rows
        result.summary_rows = raw.summary_rows
        result.source_groups = raw.source_groups
        result.colors = list(raw.colors)
        result.opacities = list(raw.opacities)
        result.sizes = list(raw.sizes)
        for x0, y0, x1, y1, weight in raw.rects:
            first, second = project(x0, y0), project(x1, y1)
            x_min, x_max = sorted((first[0], second[0]))
            if layer.mark in _BODY_MARKS:
                # Leave room for the one-pixel painted body at the right edge.
                if x_min + result.rect_min_size > left + plot_width:
                    x_min = left + plot_width - result.rect_min_size
            result.rects.append((x_min, min(first[1], second[1]), x_max, max(first[1], second[1]), weight))
        result.polygons = [[project(x, y) for x, y in polygon] for polygon in raw.polygons]
        result.segments = []
        for x0, y0, x1, y1 in raw.segments:
            start, end = project(x0, y0), project(x1, y1)
            result.segments.append((start[0], start[1], end[0], end[1]))
        for x0, x1, q1, q3, low, high, median in raw.boxes:
            sx0, sx1 = sorted((project(x0, q1)[0], project(x1, q3)[0]))
            result.boxes.append((sx0, sx1, project(x0, q1)[1], project(x1, q3)[1], project(x0, low)[1], project(x0, high)[1], project(x0, median)[1]))
        if raw.kind == "errors":
            for x, lower, upper in raw.errors:
                sx = project(x, lower)[0]
                result.errors.append((sx, project(x, lower)[1], project(x, upper)[1]))
        return result

    @staticmethod
    def _heat_cells(geometry: _Geometry, plot_width: float) -> Iterable[Tuple[float, float, float, float, float]]:
        """Yield each cell's screen rectangle and relative intensity in paint order."""
        if geometry.rects:
            for x0, y0, x1, y1, weight in geometry.rects:
                yield x0, y0, max(1.0, x1-x0), max(1.0, y1-y0), max(0.05, min(1.0, weight))
        else:
            count = len(geometry.points)
            size = max(3.0, min(18.0, plot_width / max(1, count)))
            for index, (x, y) in enumerate(geometry.points):
                yield x-size/2, y-size/2, size, size, max(0.2, (index+1)/count)

    def _render_geometries(self):
        from .specialized import LayoutVersion, GlyphKind, layout
        from .specialized_c import WaveCMark
        left, top, width, height, *_ = self._layout()
        shared_domains = self._shared_cartesian_domains()
        for layer in self.spec.layers:
            if layer.layout_version != LayoutVersion.SPECIALIZED:
                geometry = self._screen_geometry(layer, shared_domains)
                if layer.mark == "line":
                    for run in geometry.line_runs():
                        yield layer, run
                else:
                    yield layer, geometry
                continue
            result = layout(layer, self.data, width, height, for_render=True)
            for glyph in result.glyphs:
                if glyph.kind is GlyphKind.POINT and glyph.size <= 0:
                    # A positive punchcard count can underflow when converted
                    # to diameter. Only true zeros lack an interactive marker.
                    if layer.mark != WaveCMark.PUNCHCARD or not glyph.interactive:
                        continue
                x0, y0, x1, y1 = glyph.bounds
                x0 = left + _scale(x0, *result.x_domain, width)
                x1 = left + _scale(x1, *result.x_domain, width)
                y0 = top + _scale(y0, *result.y_domain, height, invert=True)
                y1 = top + _scale(y1, *result.y_domain, height, invert=True)
                g = _Geometry("points", result.x_domain, result.y_domain,
                              colors=[glyph.color], opacities=[1.0], sizes=[glyph.size if glyph.size != 6.0 or layer.mark == WaveCMark.PUNCHCARD else layer.size])
                if glyph.kind is GlyphKind.POLYLINE:
                    points = [(left + _scale(x,*result.x_domain,width),
                               top + _scale(y,*result.y_domain,height,invert=True)) for x,y in glyph.vertices]
                    g.kind = glyph.kind.value
                    g.segments = [(*a,*b) for a,b in zip(points, points[1:])]
                    g.colors = [glyph.color] * len(g.segments)
                elif glyph.kind is GlyphKind.POLYGON:
                    g.polygons = [[(left + _scale(x, *result.x_domain, width), top + _scale(y, *result.y_domain, height, invert=True)) for x,y in glyph.vertices]]
                elif glyph.kind is GlyphKind.RECT:
                    # A true zero is distinct from a positive share whose
                    # projected endpoints rounded to the same pixel.
                    g.empty_share = layer.percent and not glyph.interactive
                    # Treemap and Marimekko encode proportional rectangle areas.
                    if g.empty_share or layer.mark in (WaveCMark.TREEMAP, WaveCMark.MARIMEKKO):
                        g.rect_min_size = 0.0
                    g.rects = [(min(x0,x1), min(y0,y1), max(x0,x1), max(y0,y1), 1.)]
                elif glyph.kind is GlyphKind.TRIANGLE:
                    vx, vy = glyph.vertices[0]
                    g.polygons = [[(x0,y0), (x1,y1),
                        (left + _scale(vx,*result.x_domain,width), top + _scale(vy,*result.y_domain,height,invert=True))]]
                elif glyph.kind is GlyphKind.SEGMENT:
                    g.segments = [(x0,y0,x1,y1)]
                else:
                    g.points = [(x0,y0)]
                g.stroke_width = glyph.stroke_width or layer.line_width
                g.source_row = glyph.row
                if glyph.source_rows:
                    g.source_rows = glyph.source_rows
                g.part = glyph.part
                g.label = glyph.label
                g.interactive = glyph.interactive
                yield layer, g

    def table(self) -> List[Dict[str, Any]]:
        """Semantic source rows, never synthetic range/connector rows."""
        from .specialized import LayoutVersion, layout
        result = []
        for layer in self.spec.layers:
            if layer.layout_version == LayoutVersion.SPECIALIZED:
                result.extend(dict(row, layer=layer.id) for row in layout(layer, self.data).rows)
            else:
                result.extend({"layer": layer.id, "row_index": i,
                               **{key: values[i] for key, values in self.data.columns.items()}}
                              for i in range(self.data.row_count))
        return result

    def _points(self, layer: Any) -> List[Tuple[float, float]]:
        return self._screen_geometry(layer).points

    @staticmethod
    def _geometry_color(geometry: _Geometry, layer: Any, index: int) -> ColorValue:
        if index < len(geometry.colors):
            return geometry.colors[index]
        return tuple(float(value) for value in layer.color)  # type: ignore[return-value]

    @staticmethod
    def _geometry_opacity(geometry: _Geometry, layer: Any, index: int) -> float:
        channel_opacity = geometry.opacities[index] if index < len(geometry.opacities) else 1.0
        return max(0.0, min(1.0, float(layer.opacity) * channel_opacity))

    @classmethod
    def _geometry_visible(cls, geometry: _Geometry, layer: Any, index: int) -> bool:
        alpha = cls._geometry_color(geometry, layer, index)[3]
        return alpha * cls._geometry_opacity(geometry, layer, index) > 0

    @classmethod
    def _svg_style(cls, geometry: _Geometry, layer: Any, index: int) -> str:
        return _svg_color(cls._geometry_color(geometry, layer, index), cls._geometry_opacity(geometry, layer, index))

    @classmethod
    def _rgba_style(cls, geometry: _Geometry, layer: Any, index: int) -> RGBA:
        return _rgba(cls._geometry_color(geometry, layer, index), cls._geometry_opacity(geometry, layer, index))

    @classmethod
    def _geometry_size(cls, geometry: _Geometry, layer: Any, index: int) -> float:
        return geometry.sizes[index] if index < len(geometry.sizes) else float(layer.size)

    def _marker_discs(self, geometry, layer, index):
        radius = max(1.0, self._geometry_size(geometry, layer, index) / 2.0)
        color = self._geometry_color(geometry, layer, index)
        if layer.mark == "effect_scatter":
            # Match the reference halo tint, which is flattened against white.
            tint = 90 / 255
            halo = tuple(1 - (1 - component) * tint for component in color[:3]) + (color[3],)
            yield radius * 2.2, halo
        yield radius, color

    def _uses_cartesian_axes(self) -> bool:
        from .specialized import CatalogMark, LayoutVersion
        from .specialized_c import WaveCMark
        from .wave_b import RADIAL

        if len(self.spec.layers) != 1:
            return True
        layer = self.spec.layers[0]
        return layer.layout_version != LayoutVersion.SPECIALIZED or (
            layer.mark not in RADIAL and layer.mark not in (WaveCMark.CHORD, WaveCMark.SUNBURST, WaveCMark.CALENDAR, WaveCMark.SANKEY, CatalogMark.ARC, CatalogMark.BUMP, CatalogMark.PARALLEL, CatalogMark.FUNNEL)
        )

    def to_svg(self) -> bytes:
        left, top, plot_width, plot_height, *_ = self._layout()
        parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.width}" height="{self.height}" viewBox="0 0 {self.width} {self.height}">', '<rect width="100%" height="100%" fill="white"/>', f'<g data-moxi="plot" data-version="{self.spec.version}">']
        if self._uses_cartesian_axes():
            parts.append(f'<line x1="{left:g}" y1="{top+plot_height:g}" x2="{left+plot_width:g}" y2="{top+plot_height:g}" stroke="#667085"/>')
            parts.append(f'<line x1="{left:g}" y1="{top:g}" x2="{left:g}" y2="{top+plot_height:g}" stroke="#667085"/>')
        for layer, geometry in self._render_geometries():
            points = geometry.paint_points()
            color = _svg_color(layer.color, layer.opacity)
            label = getattr(geometry, 'label', '')
            if label:
                parts.append(f'<g role="img" aria-label="{escape(label, quote=True)}"><title>{escape(label)}</title>')
            if geometry.kind == "polyline":
                coords = " ".join(f"{x:g},{y:g}" for x, y in points)
                parts.append(f'<polyline points="{coords}" fill="none" stroke="{self._svg_style(geometry, layer, 0)}" stroke-width="{geometry.stroke_width:g}" data-mark="{layer.mark}"/>')
            elif geometry.kind == "line" and len(points) > 1:
                points_text = " ".join(f"{x:g},{y:g}" for x, y in points)
                parts.append(f'<polyline points="{points_text}" fill="none" stroke="{self._svg_style(geometry, layer, 0)}" stroke-width="{layer.line_width:g}" data-mark="{layer.mark}"/>')
            elif layer.mark in _AREA_MARKS and points:
                outline = _area_outline(points, geometry.zero_baseline(top, plot_height))
                path = "M " + " L ".join(f"{x:g} {y:g}" for x, y in outline) + " Z"
                parts.append(f'<path d="{path}" fill="{color}" stroke="none" data-mark="{layer.mark}"/>')
            elif geometry.kind == "errors":
                for index, (x, lower, upper) in enumerate(geometry.errors):
                    error_color = self._svg_style(geometry, layer, index)
                    parts.append(f'<line x1="{x:g}" y1="{lower:g}" x2="{x:g}" y2="{upper:g}" stroke="{error_color}" stroke-width="{layer.line_width:g}" data-mark="{layer.mark}"/>')
                    parts.append(f'<line x1="{x-4:g}" y1="{lower:g}" x2="{x+4:g}" y2="{lower:g}" stroke="{error_color}" stroke-width="{layer.line_width:g}"/>')
                    parts.append(f'<line x1="{x-4:g}" y1="{upper:g}" x2="{x+4:g}" y2="{upper:g}" stroke="{error_color}" stroke-width="{layer.line_width:g}"/>')
            elif geometry.kind == "box" and geometry.boxes:
                for x0, x1, q1, q3, low, high, median in geometry.boxes:
                    parts.append(f'<line x1="{(x0+x1)/2:g}" y1="{low:g}" x2="{(x0+x1)/2:g}" y2="{high:g}" stroke="#24324a" data-mark="box-whisker"/>')
                    parts.append(f'<rect x="{x0:g}" y="{min(q1, q3):g}" width="{max(1.0, x1-x0):g}" height="{abs(q3-q1):g}" fill="{color}" data-mark="box"/>')
                    parts.append(f'<line x1="{x0:g}" y1="{median:g}" x2="{x1:g}" y2="{median:g}" stroke="#24324a" data-mark="box-median"/>')
            elif geometry.polygons:
                for index, polygon in enumerate(geometry.polygons):
                    if len(polygon) < 3:
                        continue
                    polygon_text = " ".join(f"{x:g},{y:g}" for x, y in polygon)
                    parts.append(f'<polygon points="{polygon_text}" fill="{self._svg_style(geometry, layer, index)}" data-mark="{layer.mark}"/>')
            elif geometry.segments and geometry.rects:
                for index, (x0, y0, x1, y1) in enumerate(geometry.segments):
                    parts.append(f'<line x1="{x0:g}" y1="{y0:g}" x2="{x1:g}" y2="{y1:g}" stroke="{self._svg_style(geometry, layer, index)}" stroke-width="{layer.line_width:g}" data-mark="{layer.mark}"/>')
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    parts.append(f'<rect x="{x0:g}" y="{y0:g}" width="{max(1.0, x1-x0):g}" height="{max(1.0, y1-y0):g}" fill="{self._svg_style(geometry, layer, index)}" data-mark="{layer.mark}"/>')
            elif geometry.segments:
                stroke_width = getattr(geometry, "stroke_width", layer.line_width)
                for index, (x0, y0, x1, y1) in enumerate(geometry.segments):
                    parts.append(f'<line x1="{x0:g}" y1="{y0:g}" x2="{x1:g}" y2="{y1:g}" stroke="{self._svg_style(geometry, layer, index)}" stroke-width="{stroke_width:g}" data-mark="{layer.mark}"/>')
            elif layer.mark == "heatmap" or (geometry.rects and layer.mark in _HEAT_MARKS):
                for x, y, width, height, weight in self._heat_cells(geometry, plot_width):
                    parts.append(f'<rect x="{x:g}" y="{y:g}" width="{width:g}" height="{height:g}" fill="{color}" opacity="{weight:g}" data-mark="{layer.mark}"/>')
            elif geometry.rects:
                minimum = geometry.rect_min_size
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    parts.append(f'<rect x="{x0:g}" y="{y0:g}" width="{max(minimum, x1-x0):g}" height="{max(minimum, y1-y0):g}" fill="{self._svg_style(geometry, layer, index)}" data-mark="{layer.mark}"/>')
            elif layer.mark in {"bar", "column", "histogram"}:
                bar_width = max(2.0, plot_width / max(1, len(points)) * 0.7)
                baseline = geometry.zero_baseline(top, plot_height)
                for x, y in points:
                    parts.append(f'<rect x="{x-bar_width/2:g}" y="{min(y, baseline):g}" width="{bar_width:g}" height="{abs(baseline-y):g}" fill="{color}" data-mark="{layer.mark}"/>')
            elif layer.mark == "box":
                for x, y in points:
                    height = max(4.0, plot_height / 12.0)
                    parts.append(f'<rect x="{x-7:g}" y="{y-height/2:g}" width="14" height="{height:g}" fill="{color}" data-mark="box"/>')
                    parts.append(f'<line x1="{x-9:g}" y1="{y:g}" x2="{x+9:g}" y2="{y:g}" stroke="#24324a"/>')
            else:
                for index, (x, y) in enumerate(points):
                    opacity = self._geometry_opacity(geometry, layer, index)
                    for radius, fill in self._marker_discs(geometry, layer, index):
                        parts.append(f'<circle cx="{x:g}" cy="{y:g}" r="{radius:g}" fill="{_svg_color(fill, opacity)}" data-mark="{layer.mark}"/>')
            if label:
                parts.append('</g>')
        for label in self._plot_labels():
            text, x, y, swatch = label.cell
            if swatch:
                parts.append(f'<rect x="{x-13}" y="{y}" width="9" height="9" fill="{_svg_color(swatch)}"/>')
            # SVG collapses spaces by default, unlike the fitted PNG and PDF cells.
            spacing = ' xml:space="preserve"' if text != " ".join(text.split()) else ""
            parts.append(f'<text{spacing} x="{label.x:g}" y="{label.baseline:g}" text-anchor="{label.anchor.value}" font-family="monospace" font-size="11" fill="#24324a">{escape(text)}</text>')
        if self.spec.title:
            parts.append(f'<text x="{self.width/2:g}" y="18" text-anchor="middle" fill="#101828">{escape(self.spec.title)}</text>')
        parts.append("</g></svg>")
        return "".join(parts).encode("utf-8")

    def to_rgba(self) -> bytes:
        raster = _Raster(self.width, self.height)
        left, top, plot_width, plot_height, *_ = self._layout()
        if self._uses_cartesian_axes():
            axis = (102, 112, 133, 255)
            raster.line((left, top + plot_height), (left + plot_width, top + plot_height), 1.0, axis)
            raster.line((left, top), (left, top + plot_height), 1.0, axis)
        for layer, geometry in self._render_geometries():
            if layer.mark in _HEAT_MARKS and not self._geometry_visible(geometry, layer, 0):
                continue
            points = geometry.paint_points()
            color = _rgba(layer.color, layer.opacity)
            if geometry.kind in {"line", "polyline"} and len(points) > 1:
                width = geometry.stroke_width if geometry.kind == "polyline" else layer.line_width
                raster.polyline(points, width, self._rgba_style(geometry, layer, 0))
            elif geometry.kind == "errors":
                for index, (x, lower, upper) in enumerate(geometry.errors):
                    error_color = self._rgba_style(geometry, layer, index)
                    raster.line((x, lower), (x, upper), layer.line_width, error_color)
                    raster.line((x - 4, lower), (x + 4, lower), layer.line_width, error_color)
                    raster.line((x - 4, upper), (x + 4, upper), layer.line_width, error_color)
            elif geometry.kind == "box" and geometry.boxes:
                for x0, x1, q1, q3, low, high, median in geometry.boxes:
                    # Center each 1px bitmap stroke on one pixel row or column.
                    center = math.floor((x0 + x1) / 2.0) + 0.5
                    median_y = math.floor(median) + 0.5
                    raster.line((center, low), (center, high), 1.0, (36, 50, 74, 255))
                    raster.rect(x0, min(q1, q3), max(1.0, x1 - x0), abs(q3 - q1), color)
                    raster.line((x0, median_y), (x1, median_y), 1.0, (36, 50, 74, 255))
            elif geometry.polygons:
                for index, polygon in enumerate(geometry.polygons):
                    raster.polygon(polygon, self._rgba_style(geometry, layer, index))
            elif geometry.segments and geometry.rects:
                for index, (x0, y0, x1, y1) in enumerate(geometry.segments):
                    raster.line((x0, y0), (x1, y1), getattr(geometry,"stroke_width",layer.line_width), self._rgba_style(geometry, layer, index))
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    raster.rect(x0, y0, max(1.0, x1 - x0), max(1.0, y1 - y0), self._rgba_style(geometry, layer, index))
            elif geometry.segments:
                for index, (x0, y0, x1, y1) in enumerate(geometry.segments):
                    raster.line((x0, y0), (x1, y1), getattr(geometry,"stroke_width",layer.line_width), self._rgba_style(geometry, layer, index))
            elif layer.mark == "heatmap" or (geometry.rects and layer.mark in _HEAT_MARKS):
                for x, y, width, height, weight in self._heat_cells(geometry, plot_width):
                    raster.rect(x, y, width, height, _rgba(layer.color, layer.opacity * weight))
            elif geometry.rects:
                if geometry.empty_share:
                    continue
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    # Outward pixel rounding would fill a collapsed fractional cell.
                    if geometry.rect_min_size == 0 and (x0 == x1 or y0 == y1):
                        continue
                    raster.rect(x0, y0, max(geometry.rect_min_size, x1 - x0), max(geometry.rect_min_size, y1 - y0), self._rgba_style(geometry, layer, index))
            elif layer.mark in {"bar", "column", "histogram"}:
                baseline = geometry.zero_baseline(top, plot_height)
                width = max(2.0, plot_width / max(1, len(points)) * 0.7)
                for x, y in points:
                    if baseline != y:
                        raster.rect(x - width / 2, min(y, baseline), width, abs(baseline - y), color)
            elif layer.mark in _AREA_MARKS and points:
                raster.area(_area_outline(points, geometry.zero_baseline(top, plot_height)), color)
            elif layer.mark == "box":
                for x, y in points:
                    height = max(4.0, plot_height / 12.0)
                    raster.rect(x - 7, y - height / 2, 14, height, color)
                    median_y = math.floor(y) + 0.5
                    raster.line((x - 9, median_y), (x + 9, median_y), 1.0, (36, 50, 74, 255))
            else:
                for index, (x, y) in enumerate(points):
                    opacity = self._geometry_opacity(geometry, layer, index)
                    for radius, fill in self._marker_discs(geometry, layer, index):
                        raster.circle(x, y, radius, _rgba(fill, opacity))
        from ._label_font import ink
        for label in self._plot_labels():
            text, x, y, swatch = label.cell
            if swatch:
                raster.rect(x - 13, y, 9, 9, _rgba(swatch))
            for px, py in ink(text, x, y):
                raster.blend(px, py, (36, 50, 74, 255))
        return bytes(raster.pixels)

    def to_png(self) -> bytes:
        return _png(self.width, self.height, self.to_rgba())

    def to_pdf(self) -> bytes:
        # Compact vector PDF. SVG remains the canonical structural
        # representation, but the PDF contains the same core geometry rather
        # than being a blank transport envelope.
        left, top, plot_width, plot_height, *_ = self._layout()
        stroke_opacities = {}
        fill_opacities = {}

        def stroke_state(alpha: float) -> str:
            opacity = max(0.0, min(1.0, alpha))
            return stroke_opacities.setdefault(opacity, f"GS{len(stroke_opacities)}")

        def fill_state(alpha: float) -> str:
            opacity = max(0.0, min(1.0, alpha))
            return fill_opacities.setdefault(opacity, f"Fill{len(fill_opacities)}")

        def rectangle(x: float, top_y: float, width: float, height: float, ink: ColorValue, opacity: float) -> str:
            rgb = " ".join(_pdf_extent(value) for value in ink[:3])
            # Anchor the painted height at the SVG top, including minimum-size bins.
            bounds = " ".join(_pdf_extent(value) for value in (x, self.height - top_y - height, width, height))
            command = f"{rgb} rg {bounds} re f"
            alpha = ink[3] * opacity
            if alpha >= 1.0:
                return command
            return f"q /{fill_state(alpha)} gs {command} Q"

        commands = ["q 1 1 1 rg 0 0 %g %g re f Q" % (self.width, self.height)]
        if self._uses_cartesian_axes():
            baseline = self.height - top - plot_height
            commands.append(f"0.4 0.44 0.52 RG 1 w {left:g} {baseline:g} m {left+plot_width:g} {baseline:g} l S")
            commands.append(f"0.4 0.44 0.52 RG 1 w {left:g} {self.height-top:g} m {left:g} {baseline:g} l S")
        for layer, geometry in self._render_geometries():
            if layer.mark in _HEAT_MARKS and not self._geometry_visible(geometry, layer, 0):
                continue
            points = geometry.paint_points()
            red, green, blue, alpha = layer.color
            if geometry.kind in {"line", "polyline"} and len(points) > 1:
                width = geometry.stroke_width if geometry.kind == "polyline" else layer.line_width
                x0, y0 = points[0]
                path = f"{_pdf_extent(x0)} {_pdf_extent(self.height - y0)} m " + " ".join(
                    f"{_pdf_extent(x)} {_pdf_extent(self.height - y)} l" for x, y in points[1:]
                )
                line_color = self._geometry_color(geometry, layer, 0)
                line_stroke = " ".join(_pdf_extent(value) for value in line_color[:3])
                state = stroke_state(line_color[3] * self._geometry_opacity(geometry, layer, 0))
                # Keep joins and self-intersections in one stroke, with SVG's miter limit.
                commands.append(f"q /{state} gs {line_stroke} RG {_pdf_extent(width)} w 4 M {path} S Q")
            elif layer.mark in _AREA_MARKS and points:
                outline = _area_outline(points, geometry.zero_baseline(top, plot_height))
                x0, y0 = outline[0]
                path = " ".join(f"{x:g} {self.height-y:g} l" for x, y in outline[1:])
                state = fill_state(alpha * layer.opacity)
                fill = " ".join(_pdf_extent(channel) for channel in (red, green, blue))
                commands.append(f"q /{state} gs {fill} rg {x0:g} {self.height-y0:g} m {path} h f Q")
            elif geometry.kind == "errors":
                for index, (x, lower, upper) in enumerate(geometry.errors):
                    red, green, blue, alpha = self._geometry_color(geometry, layer, index)
                    state = stroke_state(alpha * self._geometry_opacity(geometry, layer, index))
                    ink = " ".join(_pdf_extent(value) for value in (red, green, blue))
                    bottom, top_y = self.height - lower, self.height - upper
                    # Stroke each cap separately, as in SVG, so translucent overlaps blend.
                    commands.append(f"q /{state} gs {ink} RG {_pdf_extent(layer.line_width)} w "
                                    f"{x:g} {bottom:g} m {x:g} {top_y:g} l S "
                                    f"{x-4:g} {bottom:g} m {x+4:g} {bottom:g} l S "
                                    f"{x-4:g} {top_y:g} m {x+4:g} {top_y:g} l S Q")
            elif geometry.kind == "box" and geometry.boxes:
                box_fill = " ".join(_pdf_extent(value) for value in (red, green, blue))
                box_stroke = " ".join(_pdf_extent(value / 255) for value in (36, 50, 74))
                state = fill_state(alpha * layer.opacity)
                for x0, x1, q1, q3, low, high, median in geometry.boxes:
                    center = (x0 + x1) / 2.0
                    commands.append(f"{box_stroke} RG 1 w {center:g} {self.height-low:g} m {center:g} {self.height-high:g} l S")
                    commands.append(f"q /{state} gs {box_fill} rg {x0:g} {self.height-max(q1, q3):g} {max(1.0, x1-x0):g} {_pdf_extent(abs(q3-q1))} re f Q")
                    commands.append(f"{box_stroke} RG 1 w {x0:g} {self.height-median:g} m {x1:g} {self.height-median:g} l S")
            elif geometry.polygons:
                for index, polygon in enumerate(geometry.polygons):
                    if len(polygon) < 3:
                        continue
                    polygon_color = self._geometry_color(geometry, layer, index)
                    rgb = " ".join(_pdf_extent(value) for value in polygon_color[:3])
                    x0, y0 = polygon[0]
                    start = f"{_pdf_extent(x0)} {_pdf_extent(self.height-y0)} m"
                    edges = " ".join(f"{_pdf_extent(x)} {_pdf_extent(self.height-y)} l" for x, y in polygon[1:])
                    command = f"{rgb} rg {start} {edges} h f"
                    alpha = polygon_color[3] * self._geometry_opacity(geometry, layer, index)
                    if alpha < 1.0:
                        command = f"q /{fill_state(alpha)} gs {command} Q"
                    commands.append(command)
            elif geometry.segments:
                width = layer.line_width if geometry.rects else getattr(geometry, "stroke_width", layer.line_width)
                for index, segment in enumerate(geometry.segments):
                    ink = self._geometry_color(geometry, layer, index)
                    alpha = ink[3] * self._geometry_opacity(geometry, layer, index)
                    stroke = " ".join(_pdf_extent(value) for value in ink[:3])
                    x0, y0, x1, y1 = segment
                    path = f"{_pdf_extent(x0)} {_pdf_extent(self.height-y0)} m {_pdf_extent(x1)} {_pdf_extent(self.height-y1)} l"
                    command = f"{stroke} RG {_pdf_extent(width)} w {path} S"
                    if alpha < 1.0:
                        command = f"q /{stroke_state(alpha)} gs {command} Q"
                    commands.append(command)
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    commands.append(rectangle(
                        x0, y0, max(1.0, x1 - x0), max(1.0, y1 - y0),
                        self._geometry_color(geometry, layer, index), self._geometry_opacity(geometry, layer, index),
                    ))
            elif layer.mark == "heatmap" or (geometry.rects and layer.mark in _HEAT_MARKS):
                heat_fill = " ".join(_pdf_extent(value) for value in (red, green, blue))
                for x, y, width, height, weight in self._heat_cells(geometry, plot_width):
                    state = fill_state(alpha * layer.opacity * weight)
                    commands.append(f"q /{state} gs {heat_fill} rg {x:g} {self.height-y-height:g} {width:g} {height:g} re f Q")
            elif geometry.rects:
                if geometry.empty_share:
                    continue
                for index, (x0, y0, x1, y1, _) in enumerate(geometry.rects):
                    # Some PDF readers paint a hairline for a zero-area fill.
                    if geometry.rect_min_size == 0 and (x0 == x1 or y0 == y1):
                        continue
                    commands.append(rectangle(
                        x0, y0, max(geometry.rect_min_size, x1 - x0), max(geometry.rect_min_size, y1 - y0),
                        self._geometry_color(geometry, layer, index), self._geometry_opacity(geometry, layer, index),
                    ))
            elif layer.mark in {"bar", "column", "histogram"}:
                baseline = geometry.zero_baseline(top, plot_height)
                bar_width = max(2.0, plot_width / max(1, len(points)) * 0.7)
                for x, y in points:
                    commands.append(rectangle(
                        x - bar_width / 2, min(y, baseline), bar_width, abs(baseline - y), layer.color, layer.opacity,
                    ))
            elif layer.mark == "box":
                box_fill = " ".join(_pdf_extent(value) for value in (red, green, blue))
                box_stroke = " ".join(_pdf_extent(value / 255) for value in (36, 50, 74))
                state = fill_state(alpha * layer.opacity)
                height = max(4.0, plot_height / 12.0)
                for x, y in points:
                    median = self.height - y
                    commands.append(f"q /{state} gs {box_fill} rg {x-7:g} {median-height/2:g} 14 {height:g} re f Q")
                    commands.append(f"{box_stroke} RG 1 w {x-9:g} {median:g} m {x+9:g} {median:g} l S")
            else:
                for index, (x, y) in enumerate(points):
                    # A round-capped zero-length stroke is a vector circle.
                    y_pdf = self.height - y
                    for radius, disc_color in self._marker_discs(geometry, layer, index):
                        state = stroke_state(disc_color[3] * self._geometry_opacity(geometry, layer, index))
                        ink = " ".join(_pdf_extent(value) for value in disc_color[:3])
                        commands.append(f"q /{state} gs {ink} RG 1 J {_pdf_extent(2*radius)} w "
                                        f"{x:g} {y_pdf:g} m {x:g} {y_pdf:g} l S Q")
        labels = list(self._plot_labels())
        for label in labels:
            text, x, y, swatch = label.cell
            if swatch:
                r, g, b, _ = swatch
                commands.append(f"{r:g} {g:g} {b:g} rg {x-13} {self.height-y-9} 9 9 re f")
            encoded = text.encode("cp1252", errors="replace").hex()
            commands.append(f"0.14 0.20 0.29 rg BT /F1 11 Tf {x} {self.height-y-9} Td <{encoded}> Tj ET")
        content = "\n".join(commands) + "\n"
        entries = []
        if labels:
            entries.append("/Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >> >>")
        if stroke_opacities or fill_opacities:
            entries_by_state = [f"/{name} << /CA {_pdf_extent(alpha)} >>" for alpha, name in stroke_opacities.items()]
            entries_by_state.extend(f"/{name} << /ca {_pdf_extent(alpha)} >>" for alpha, name in fill_opacities.items())
            states = " ".join(entries_by_state)
            entries.append(f"/ExtGState << {states} >>")
        resources = " /Resources << " + " ".join(entries) + " >>" if entries else ""
        objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>", f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {self.width} {self.height}] /Contents 4 0 R{resources} >>".encode(), f"<< /Length {len(content.encode())} >>\nstream\n{content}endstream".encode()]
        output = bytearray(b"%PDF-1.4\n")
        offsets = [0]
        for index, obj in enumerate(objects, start=1):
            offsets.append(len(output))
            output.extend(f"{index} 0 obj\n".encode() + obj + b"\nendobj\n")
        startxref = len(output)
        output.extend(f"xref\n0 {len(objects)+1}\n0000000000 65535 f \n".encode())
        output.extend(b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets[1:]))
        output.extend(f"trailer\n<< /Size {len(objects)+1} /Root 1 0 R >>\nstartxref\n{startxref}\n%%EOF\n".encode())
        return bytes(output)

    def to_numpy(self) -> Any:
        try:
            import numpy as np
        except ImportError as exc:  # pragma: no cover - depends on environment
            raise ImportError("install moxi[numpy] to use Figure.to_numpy()") from exc
        return np.frombuffer(self.to_rgba(), dtype=np.uint8).reshape((self.height, self.width, 4)).copy()

    def save(self, path: Union[str, Path], format: Optional[str] = None) -> Path:
        target = Path(path)
        kind = (format or target.suffix.lstrip(".") or "png").lower()
        payload = {"svg": self.to_svg, "png": self.to_png, "pdf": self.to_pdf, "rgba": self.to_rgba}.get(kind)
        if payload is None:
            raise ValueError(f"unsupported export format: {kind}")
        target.write_bytes(payload())
        return target


def plot(data: Any, spec: Union[PlotSpec, Mapping[str, Any], str], *, width: int = 640, height: int = 480, backend: str = "python-reference") -> Figure:
    return Figure(data, spec, width=width, height=height, backend=backend)


def render(spec_json: Union[str, PlotSpec, Mapping[str, Any]], named_columns: Any, width: int, height: int, format: str = "rgba") -> bytes:
    figure = Figure(named_columns, spec_json, width=width, height=height)
    kind = format.lower()
    if kind == "svg":
        return figure.to_svg()
    if kind == "png":
        return figure.to_png()
    if kind == "pdf":
        return figure.to_pdf()
    if kind in {"rgba", "raw_rgba", "numpy"}:
        return figure.to_rgba()
    raise ValueError(f"unsupported render format: {format}")
