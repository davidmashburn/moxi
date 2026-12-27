"""Wave A layout v1, adapted from dataviz_mojo v0.8.0 (MIT).

Reference: 3fd5a7e7c622d6130c99a290b88c4fee039deab2, dataviz/{lollipop,
waterfall,candlestick,bullet,grouped_bar,stacked_bar,gantt,span_chart,
population_pyramid}.mojo. See tests/fixtures/wave_a/DATAVIZ-LICENSE.
Columns remain the data boundary; wide series/range columns preserve upstream
matrix order. Glyphs retain source category rows, including decorative pieces.
"""
from dataclasses import dataclass
from decimal import Decimal
from enum import Enum, IntEnum
from fractions import Fraction
from itertools import accumulate
from math import cos, inf, isfinite, pi, sin
from numbers import Integral
from sys import float_info
from typing import Any, List, Tuple, Union


class LayoutVersion(IntEnum):
    ROW = 0
    SPECIALIZED = 1


class CatalogMark(str, Enum):
    ARC = "arc_diagram"
    BUMP = "bump"
    PARALLEL = "parallel"
    FUNNEL = "funnel"


class WaveAMark(str, Enum):
    LOLLIPOP = "lollipop"
    WATERFALL = "waterfall"
    CANDLESTICK = "candlestick"
    BULLET = "bullet"
    GROUPED = "grouped_bar"
    STACKED = "stacked_bar"
    GANTT = "gantt"
    SPAN = "span_chart"
    PYRAMID = "population_pyramid"


class GlyphKind(str, Enum):
    RECT = "rect"
    SEGMENT = "segment"
    POINT = "point"
    POLYLINE = "polyline"
    POLYGON = "polygon"
    TRIANGLE = "triangle"


@dataclass(frozen=True)
class Glyph:
    kind: GlyphKind
    row: int
    part: str
    bounds: Tuple[float, float, float, float]
    color: Tuple[float, ...]
    interactive: bool = True
    vertices: Tuple[Tuple[float, float], ...] = ()
    source_rows: Tuple[int, ...] = ()
    size: float = 6.0
    stroke_width: float = 0.0
    label: str = ''


@dataclass
class Layout:
    glyphs: List[Glyph]
    x_domain: Tuple[float, float]
    y_domain: Tuple[float, float]
    rows: List[dict]


PALETTE = ((0.25, .75, 1., 1.), (.95, .45, .30, 1.), (.4, .85, .55, 1.), (.65, .45, .95, 1.))
NEGATIVE = (.90, .30, .30, 1.)
TOTAL = (.35, .40, .55, 1.)
INK = (.15, .20, .28, 1.)


def validate_layout(layer: Any) -> None:
    if type(layer.layout_version) not in (int, LayoutVersion):
        raise ValueError("layout_version must be an integer")
    version = LayoutVersion(layer.layout_version)
    if version is LayoutVersion.ROW:
        return
    from .specialized_c import WaveCMark, validate
    if layer.mark in WaveCMark._value2member_map_:
        return validate(layer)
    if layer.triangles or layer.levels:
        raise ValueError("triangles/levels require tricontour")
    from .wave_b import WaveBMark, validate as validate_b
    if layer.mark in WaveBMark._value2member_map_:
        validate_b(layer)
        return
    mark = CatalogMark(layer.mark) if layer.mark in CatalogMark._value2member_map_ else WaveAMark(layer.mark)
    if mark is CatalogMark.FUNNEL and (layer.y2 or layer.stat_low_field or layer.stat_high_field):
        raise ValueError("funnel layout takes one stage and one value field")
    if not isinstance(layer.horizontal, bool) or not isinstance(layer.percent, bool):
        raise ValueError("horizontal and percent must be boolean")
    if mark in (CatalogMark.PARALLEL, CatalogMark.BUMP) and (layer.y in layer.series_fields or layer.y2 or layer.stat_low_field or layer.stat_high_field):
        raise ValueError("use y for the first dimension and series_fields for the remaining dimensions")
    if layer.series_fields and mark not in (CatalogMark.PARALLEL, CatalogMark.BUMP, WaveAMark.GROUPED, WaveAMark.STACKED):
        raise ValueError("series_fields require grouped/stacked bars")
    if layer.range_fields and mark is not WaveAMark.BULLET:
        raise ValueError("range_fields require bullet")
    if mark is CatalogMark.ARC:
        if not layer.x2 or layer.y2 or layer.stat_low_field or layer.stat_high_field:
            raise ValueError("arc_diagram requires x and x2 endpoints and a y weight")
    elif layer.x2:
        raise ValueError("specialized v1 does not support secondary x")
    if any(getattr(layer, name) for name in ( "color_field", "fill_field", "stroke_field", "size_field", "opacity_field", "text_field", "median_field")):
        raise ValueError("specialized v1 uses layout colors/sizes and source-row text; row visual encodings are unsupported")
    for fields in (layer.series_fields, layer.range_fields, layer.error_fields):
        if not isinstance(fields, list) or any(not isinstance(f, str) or not f for f in fields) or len(set(fields)) != len(fields):
            raise ValueError("layout fields must be distinct nonempty column names")
    if layer.horizontal and mark not in (WaveAMark.LOLLIPOP, WaveAMark.GROUPED, WaveAMark.STACKED):
        raise ValueError("horizontal is supported only for lollipop/grouped/stacked")
    if layer.percent and mark is not WaveAMark.STACKED:
        raise ValueError("percent requires stacked_bar")
    if mark in (WaveAMark.GROUPED, WaveAMark.STACKED) and not layer.series_fields:
        raise ValueError("grouped/stacked layout needs series_fields")
    if mark is WaveAMark.BULLET and (not layer.range_fields or not layer.y2):
        raise ValueError("bullet needs range_fields and y2 target")
    if mark is WaveAMark.CANDLESTICK and not (layer.y2 and layer.stat_low_field and layer.stat_high_field):
        raise ValueError("candlestick needs y2 open, stat_low_field and stat_high_field")
    if mark in (WaveAMark.GANTT, WaveAMark.SPAN, WaveAMark.PYRAMID) and not layer.y2:
        raise ValueError("interval/pyramid layout needs y2")
    if layer.error_fields and (mark is not WaveAMark.GROUPED or len(layer.error_fields) != len(layer.series_fields)):
        raise ValueError("grouped errors must match series_fields")
    if layer.total_field and mark is not WaveAMark.WATERFALL:
        raise ValueError("total_field requires waterfall")


def _percent_ends(values: List[Union[int, float]]) -> List[float]:
    if min(values) < 0:
        raise ValueError("percent stacks require nonnegative values")
    try:
        total = sum(values)
        if not total:
            return [0.] * len(values)
        if total != inf:
            ends = list(accumulate(v * 100 / total for v in values))
            first = next(i for i, value in enumerate(values) if value)
            if isfinite(ends[-1]) and ends[first] >= float_info.min:
                return ends
    except OverflowError:
        # A large integer mixed with floats can overflow during conversion.
        pass
    # Overflow or a subnormal first share can erase a representable boundary.
    # Round the entire percentage once, including its denominator.
    prefix = list(accumulate(Fraction(v) for v in values))
    return [float(end * 100 / prefix[-1]) for end in prefix]


def layout(layer: Any, data: Any, width: float = 560., height: float = 416., *, for_render: bool = False) -> Layout:
    validate_layout(layer)
    from .wave_b import WaveBMark, layout as wave_b_layout
    if layer.mark in WaveBMark._value2member_map_:
        return wave_b_layout(layer, data, width, height, for_render=for_render)
    from .specialized_c import WaveCMark, layout as wave_c_layout
    if layer.mark in WaveCMark._value2member_map_:
        return wave_c_layout(layer, data)
    mark = CatalogMark(layer.mark) if layer.mark in CatalogMark._value2member_map_ else WaveAMark(layer.mark)
    categories = list(data.column(layer.x))
    n = len(categories)
    if not n or any(c is None for c in categories):
        raise ValueError("specialized layout requires nonempty, nonnull categories")

    def column(name: str) -> List[Union[int, float]]:
        values = list(data.column(name))
        if len(values) != n or any(isinstance(v, (str, bool)) or v is None or not isfinite(float(v)) for v in values):
            raise ValueError(f"{name}: expected {n} finite numeric values")
        # Widen fixed-width integer scalars before subtraction, without rounding
        # adjacent counts above 2**53 through a floating-point conversion.
        return [int(v) if isinstance(v, Integral) else float(v) for v in values]

    def source_rows() -> List[dict]:
        return [{**{field: values[i] for field, values in data.columns.items()}, "row_index": i}
                for i in range(n)]

    if mark is CatalogMark.ARC:
        targets = data.column(layer.x2)
        weights = column(layer.y)
        if min(weights) < 0 or any(not isinstance(v, str) for v in [*categories, *targets]):
            raise ValueError("arc_diagram requires named endpoints and nonnegative weights")
        nodes = dict.fromkeys([*categories, *targets])
        # A semicircle needs half its horizontal span in vertical pixels. Fit
        # that span in both dimensions and center it when height is limiting.
        span = min(1., 2*height/width)
        offset = (1-span)/2
        positions = {name: offset + span*i / (len(nodes)-1) if len(nodes)>1 else .5
                     for i, name in enumerate(nodes)}
        colors = {name: PALETTE[i % len(PALETTE)] for i, name in enumerate(nodes)}
        largest = max(weights)
        glyphs = []
        for row, (src, dst, weight) in enumerate(zip(categories, targets, weights)):
            if src == dst:
                continue
            left, right = sorted((positions[src], positions[dst]))
            radius = (right-left)/2
            vertices = tuple((left + radius*(1-cos(pi*i/48)), radius*width/height*sin(pi*i/48))
                             for i in range(49))
            stroke = layer.line_width * (1 + 2*(weight/largest if largest else 0))
            glyphs.append(Glyph(GlyphKind.POLYLINE, row, "edge", (left, 0, right, 0),
                                colors[src], vertices=vertices, source_rows=(row,),
                                stroke_width=stroke, label=f"{src} → {dst}"))
        for name, x in positions.items():
            glyphs.append(Glyph(GlyphKind.POINT, 0, "arc-node", (x,0,x,0), colors[name],
                                False, label=name, size=8))
        return Layout(glyphs, (0.,1.), (0.,1.), source_rows())
    if mark in (CatalogMark.PARALLEL, CatalogMark.BUMP):
        fields = [layer.y, *layer.series_fields]
        glyphs = []
        paths = [[] for _ in range(n)]
        bump = mark is CatalogMark.BUMP
        if bump:
            for rank in range(n):
                level = 1 - rank / (n - 1) if n > 1 else .5
                glyphs.append(Glyph(GlyphKind.SEGMENT, 0, "rank", (0, level, 1, level),
                                    INK, False, label=str(rank + 1)))
        for index, field in enumerate(fields):
            values = column(field)
            low, high = min(values), max(values)
            x = index / (len(fields) - 1) if len(fields) > 1 else .5
            ranks = {}
            if bump:
                x = (index + .5) / len(fields)
                ranks = {row: pos for pos, row in enumerate(sorted(range(n), key=values.__getitem__, reverse=True))}
            part = "stage" if bump else "dimension"
            glyphs.append(Glyph(GlyphKind.SEGMENT, 0, part, (x, 0, x, 0 if bump else 1),
                                INK, False, label=field))
            for row, value in enumerate(values):
                if bump:
                    y = 1 - ranks[row] / (n - 1) if n > 1 else .5
                elif low == high:
                    y = .5
                elif isfinite(high - low):
                    y = (value - low) / (high - low)
                else:
                    y = (.5*value - .5*low) / (.5*high - .5*low)
                paths[row].append((x, y))
        for row, path in enumerate(paths):
            kind = GlyphKind.POLYLINE if len(path) > 1 else GlyphKind.POINT
            glyphs.append(Glyph(kind, row, "record", (*path[0], *path[-1]),
                                PALETTE[row % len(PALETTE)], vertices=tuple(path),
                                source_rows=(row,), label=str(categories[row])))
        return Layout(glyphs, (0., 1.), (0., 1.), source_rows())
    values = column(layer.y)
    if mark is CatalogMark.FUNNEL:
        largest = max(values)
        if min(values) < 0 or largest <= 0:
            raise ValueError("funnel needs nonnegative values and at least one positive stage")
        measures = data.column(layer.y)

        def stage_order_value(row):
            value = measures[row]
            # Decimal compares exactly without materializing a huge power of ten.
            if isinstance(value, (Decimal, Fraction)):
                return value
            if isinstance(value, Integral):
                return int(value)
            # Mixed NumPy scalars can round an adjacent integer during comparison.
            ratio = getattr(value, "as_integer_ratio", None)
            return Fraction(*ratio()) if ratio is not None else float(value)

        order = sorted(range(n), key=stage_order_value, reverse=True)
        bands = []
        rows = [{"row_index": i, "category": categories[i], "value": measures[i],
                 "mark": mark.value} for i in range(n)]
        for rank, row in enumerate(order):
            upper = values[row] / largest
            lower = values[order[min(rank + 1, n - 1)]] / largest
            top, bottom = n - rank, n - rank - 1
            vertices = ((-upper, top), (upper, top), (lower, bottom), (-lower, bottom))
            bands.append(Glyph(GlyphKind.POLYGON, row, "stage", (-upper, bottom, upper, top),
                               PALETTE[rank % len(PALETTE)], upper > 0, vertices,
                               (row,), label=str(categories[row])))
            rows[row]["rank"] = rank + 1
        return Layout(bands, (-1., 1.), (0., float(n)), rows)
    second = column(layer.y2) if layer.y2 else []
    series = [column(f) for f in layer.series_fields]
    ranges = [column(f) for f in layer.range_fields]
    errors = [column(f) for f in layer.error_fields]
    lows = column(layer.stat_low_field) if layer.stat_low_field else []
    highs = column(layer.stat_high_field) if layer.stat_high_field else []
    totals = list(data.column(layer.total_field)) if layer.total_field else []
    if totals and (len(totals) != n or any(v not in (False, True, 0, 1) for v in totals)):
        raise ValueError("waterfall totals must be boolean or 0/1")
    glyphs: List[Glyph] = []
    rows = []
    running = 0  # Preserve integer balances until screen projection.
    previous_right = 0.0
    color = tuple(layer.color)
    extrema = [0.0]

    def emit(kind: GlyphKind, i: int, part: str, a: float, b: float, c: float, d: float, fill=color, interactive=True):
        bounds = (b, a, d, c) if layer.horizontal else (a, b, c, d)
        glyphs.append(Glyph(kind, i, part, bounds, tuple(fill), interactive))

    for i in range(n):
        v = values[i]
        row = {"row_index": i, "category": categories[i], "mark": mark.value, "value": v}
        left, right = i - .4, i + .4
        if mark is WaveAMark.LOLLIPOP:
            emit(GlyphKind.SEGMENT, i, "stem", i, 0., i, v)
            emit(GlyphKind.POINT, i, "head", i, v, i, v)
            extrema.append(v)
        elif mark is WaveAMark.WATERFALL:
            before = running
            running += v
            try:
                finite = isfinite(running)
            except OverflowError:
                finite = False
            if not finite:
                raise ValueError("specialized layout endpoints must be finite")
            total = bool(totals[i]) if totals else False
            start = 0. if total else before
            half = .4 if total or not totals else .24
            left, right = i-half, i+half
            if i:
                emit(GlyphKind.SEGMENT, i, "connector", previous_right, before, left, before, INK, False)
            emit(GlyphKind.RECT, i, "total" if total else "delta", left, start, right, running, TOTAL if total else NEGATIVE if v < 0 else color)
            previous_right = right
            extrema.extend((start, running))
            row.update(start=start, end=running, is_total=total)
        elif mark is WaveAMark.CANDLESTICK:
            opened, low, high = second[i], lows[i], highs[i]
            if low > min(opened, v) or high < max(opened, v) or low > high:
                raise ValueError("candlestick requires low <= open/close <= high")
            fill = color if v >= opened else NEGATIVE
            emit(GlyphKind.SEGMENT, i, "wick", i, low, i, high, fill)
            emit(GlyphKind.RECT, i, "body", left, opened, right, v, fill)
            extrema.extend((low, high))
            row.update(open=opened, close=v, low=low, high=high)
        elif mark is WaveAMark.BULLET:
            thresholds = [r[i] for r in ranges]
            if any(a > b for a,b in zip(thresholds, thresholds[1:])):
                raise ValueError("bullet ranges must be non-decreasing")
            start = 0.
            for j, end in enumerate(thresholds):
                shade = .86 - .30*j/max(1,len(thresholds)-1)
                emit(GlyphKind.RECT, i, f"range:{j}", left, start, right, end, (shade,shade,shade,1.))
                start = end
            emit(GlyphKind.RECT, i, "measure", i-.14, 0., i+.14, v)
            emit(GlyphKind.SEGMENT, i, "target", left, second[i], right, second[i], INK)
            extrema.extend(thresholds + [v,second[i]])
            row.update(target=second[i], ranges=thresholds)
        elif mark in (WaveAMark.GROUPED, WaveAMark.STACKED):
            pos = neg = 0.
            if layer.percent:
                ends = _percent_ends([s[i] for s in series])
            for j,s in enumerate(series):
                value = s[i]
                start = 0.
                a,b = left,right
                if mark is WaveAMark.GROUPED:
                    a = left + .8*j/len(series)
                    b = left + .8*(j+1)/len(series)
                elif layer.percent:
                    start = pos
                    pos = ends[j]
                elif value >= 0:
                    start = pos
                    pos += value
                else:
                    start = neg
                    neg += value
                end = pos if layer.percent else start + value
                # A nonzero source can round to zero during float conversion.
                # Only an actual zero share loses its minimum screen extent.
                field = layer.series_fields[j]
                empty = layer.percent and value == 0 and bool(data.columns[field][i] == 0)
                emit(GlyphKind.RECT, i, field, a, start, b, end,
                     PALETTE[j % len(PALETTE)], interactive=not empty)
                extrema.extend((start,end))
                if errors:
                    error = errors[j][i]
                    if error < 0:
                        raise ValueError("grouped errors must be nonnegative")
                    center = (a+b)/2
                    emit(GlyphKind.SEGMENT, i, f"error:{j}", center, end-error, center, end+error, INK)
                    for tip in (end-error,end+error):
                        emit(GlyphKind.SEGMENT, i, f"error-cap:{j}", center-.04, tip, center+.04, tip, INK)
                    extrema.extend((end-error,end+error))
            row.update(series={f:s[i] for f,s in zip(layer.series_fields,series)})
        elif mark in (WaveAMark.GANTT, WaveAMark.SPAN):
            if mark is WaveAMark.GANTT:
                emit(GlyphKind.RECT, i, "span", min(v,second[i]), n-1-i-.4, max(v,second[i]), n-1-i+.4)
            else:
                emit(GlyphKind.RECT, i, "span", left, min(v,second[i]), right, max(v,second[i]))
            extrema.extend((v,second[i]))
            row.update(start=v, end=second[i])
        elif mark is WaveAMark.PYRAMID:
            emit(GlyphKind.RECT, i, "left", -abs(v), n-1-i-.4, 0., n-1-i+.4, PALETTE[0])
            emit(GlyphKind.RECT, i, "right", 0., n-1-i-.4, abs(second[i]), n-1-i+.4, PALETTE[1])
            extrema.extend((-abs(v),abs(second[i])))
            row.update(left=abs(v), right=abs(second[i]))
        rows.append(row)
    domain = (min(extrema), max(extrema))
    if not all(map(isfinite, domain)):
        raise ValueError("specialized layout endpoints must be finite")
    if domain[0] == domain[1]:
        domain = (domain[0], domain[0]+1.)
    categorical = (-.5, n-.5)
    if mark is WaveAMark.PYRAMID:
        extent = max(abs(domain[0]), abs(domain[1]))
        domain = (-extent,extent)
    if layer.percent:
        domain = (0.,100.)
    if mark is WaveAMark.LOLLIPOP:
        span = domain[1] - domain[0]
        padding = (domain[1] * .05 - domain[0] * .05
                   if span > float_info.max else span * .05)
        domain = (max(-float_info.max, domain[0] - padding),
                  min(float_info.max, domain[1] + padding))
    horizontal = layer.horizontal or mark in (WaveAMark.GANTT, WaveAMark.PYRAMID)
    return Layout(glyphs, domain if horizontal else categorical, categorical if horizontal else domain, rows)
