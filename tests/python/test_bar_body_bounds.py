"""Ordinary bar bodies stay within the plotted domain."""
import xml.etree.ElementTree as ET

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["grouped_bar", "stacked_bar", "waterfall"])
@pytest.mark.parametrize("width", [320, 640])
@pytest.mark.parametrize("categories", [["A", "B", "C"], [1, 2], [0.01], list(range(14))])
def test_bar_edges_match_export_and_source(mark, width, categories):
    grouped = mark != "waterfall"
    rows = [(x, group) for x in categories for group in (("a", "b") if grouped else ("a",))]
    data = dict(x=[x for x, _ in rows], group=[group for _, group in rows],
                y=[3 if i % 2 == 0 else -1 for i in range(len(rows))])
    spec = PlotSpec("Categories")
    spec.add_catalog_mark(mark, color_field="group" if grouped else "")
    figure = plot(data, spec, width=width)
    rects = ET.fromstring(figure.to_svg()).findall(f".//{{*}}rect[@data-mark='{mark}']")
    assert len(rects) == len(rows)
    for row, rect in enumerate(rects):
        x, y, w, h = (float(rect.attrib[key]) for key in ("x", "y", "width", "height"))
        assert 0 <= x < x + w <= width
        for part in (.02, .98):
            hit = figure.hit_test(x + w * part, y + h / 2, 0)
            assert hit is not None and hit["row_index"] == row
    if len(categories) == 14:
        assert figure._raw_geometry(figure.spec.layers[0]).x_domain == pytest.approx((-.65, 13.65))


@pytest.mark.parametrize("width, groups", [(320, 64), (640, 140)])
def test_minimum_width_grouped_bars_keep_their_painted_edges(width, groups):
    data = dict(x=[x for x in ("A", "B", "C") for _ in range(groups)],
                group=list(range(groups)) * 3, y=[1] * (groups * 3))
    spec = PlotSpec("Dense groups")
    spec.add_catalog_mark("grouped_bar", color_field="group")
    figure = plot(data, spec, width=width, height=240)
    rects = ET.fromstring(figure.to_svg()).findall(".//{*}rect[@data-mark='grouped_bar']")
    assert len(rects) == 3 * groups
    for index in (groups * 2 - 1, groups * 3 - 1):
        x, y, w, h = (float(rects[index].attrib[key]) for key in ("x", "y", "width", "height"))
        assert w == 1 and x + w <= width - 18
        hit = figure.hit_test(x + .98 * w, y + h / 2, 0)
        assert hit is not None and hit["row_index"] == index


@pytest.mark.parametrize("mark", ["grouped_bar", "stacked_bar", "waterfall"])
@pytest.mark.parametrize("alpha", [[0., .25], [.25, 0.]])
def test_bar_picking_uses_the_painted_rows_opacity(mark, alpha):
    spec = PlotSpec("Row opacity")
    spec.add_catalog_mark(mark, color_field="group" if mark != "waterfall" else "",
                          opacity_field="alpha")
    data = dict(x=["A", "B"], group=["a", "b"], y=[1, 2], alpha=alpha)
    figure = plot(data, spec)
    rects = ET.fromstring(figure.to_svg()).findall(f".//{{*}}rect[@data-mark='{mark}']")
    assert len(rects) == 2
    for row, rect in enumerate(rects):
        x, y, w, h = (float(rect.attrib[k]) for k in ("x", "y", "width", "height"))
        hit = figure.hit_test(x + w / 2, y + h / 2, 0)
        if alpha[row]:
            assert hit is not None and hit["row_index"] == row
        else:
            assert hit is None


@pytest.mark.parametrize("width,groups", [(320, 128), (640, 280)])
@pytest.mark.parametrize("front_alpha", [0.0, 0.25, 1.0])
def test_dense_grouped_bar_overlap_picks_last_visible_body(width, groups, front_alpha):
    data = dict(x=[x for x in ("A", "B", "C") for _ in range(groups)],
                group=list(range(groups)) * 3, y=[1] * (groups * 3),
                alpha=[1, front_alpha] + [1] * (groups * 3 - 2))
    spec = PlotSpec("Dense groups")
    spec.add_catalog_mark("grouped_bar", color_field="group", opacity_field="alpha")
    figure = plot(data, spec, width=width, height=240)
    rects = ET.fromstring(figure.to_svg()).findall(".//{*}rect[@data-mark='grouped_bar']")
    left, front, third = (float(rect.attrib["x"]) for rect in rects[:3])
    right = left + float(rects[0].attrib["width"])
    y = float(rects[0].attrib["y"]) + float(rects[0].attrib["height"]) / 2
    assert left < front < right < third
    assert figure.hit_test((left + front) / 2, y, 0)["row_index"] == 0
    assert figure.hit_test((front + right) / 2, y, 0)["row_index"] == (1 if front_alpha else 0)


@pytest.mark.parametrize("mark", ["stacked_bar", "waterfall"])
@pytest.mark.parametrize("amount", [0, 1e-8])
@pytest.mark.parametrize("front_alpha", [0.0, 0.25, 1.0])
def test_minimum_height_overlap_picks_last_visible_body(mark, amount, front_alpha):
    spec = PlotSpec("Overlapping bodies")
    spec.add_catalog_mark(mark, opacity_field="alpha")
    data = dict(x=["A", "A", "B"], y=[1, amount, 1], alpha=[1, front_alpha, 1])
    figure = plot(data, spec, width=320, height=240)
    rects = ET.fromstring(figure.to_svg()).findall(f".//{{*}}rect[@data-mark='{mark}']")
    x, y, w, h = (float(rects[1].attrib[k]) for k in ("x", "y", "width", "height"))
    assert h == 1
    assert figure.hit_test(x + w / 2, y + h / 2, 0)["row_index"] == (1 if front_alpha else 0)
    assert figure.hit_test(x + w / 2, y + 2, 0)["row_index"] == 0


@pytest.mark.parametrize("alpha", [0, 0.25, 1])
@pytest.mark.parametrize("width", [320, 640])
@pytest.mark.parametrize("overlay", [None, "line", "scatter"])
def test_stacked_layers_pick_the_visible_source(alpha, width, overlay):
    spec = PlotSpec("Layered totals")
    back = spec.add_catalog_mark("stacked_bar", y_field="back")
    if overlay:
        (spec.add_line if overlay == "line" else spec.add_scatter)("context", "index", "back")
    front = spec.add_catalog_mark("stacked_bar", y_field="front", opacity_field="alpha")
    data = dict(index=[0, 1, 2], x=["A", "A", "B"], back=[2, 1, 3], front=[1, 2, 3], alpha=[1, alpha, 1])
    figure = plot(data, spec, width=width, height=240)
    rects = ET.fromstring(figure.to_svg()).findall(".//{*}rect[@data-mark='stacked_bar']")
    assert len(rects) == 6
    x, y, w, h = (float(rects[0].attrib[k]) for k in ("x", "y", "width", "height"))
    # The lower rear bar overlaps two distinct front rows.
    for fraction, expected in [(0.25, (front, 1) if alpha else (back, 0)), (0.75, (front, 0))]:
        for tolerance in (0, 8):
            hit = figure.hit_test(x + w / 2, y + h * fraction, tolerance)
            assert (hit["layer"], hit["row_index"]) == expected


def test_later_candle_body_but_not_wick_replaces_bar_hit():
    spec = PlotSpec("Layers")
    back = spec.add_catalog_mark("stacked_bar", y_field="bar")
    front = spec.add_catalog_mark("candlestick", y_field="close", y2_field="open",
                                  stat_low_field="low", stat_high_field="high")
    data = dict(x=["A", "B"], bar=[10, 10], open=[6, 6], close=[7, 7], low=[0, 0], high=[10, 10])
    figure = plot(data, spec, width=640, height=480)
    # Use the exact wick coordinate. SVG rounds it, which can hide a distance-zero tie.
    _, candle = list(figure._render_geometries())[-1]
    x, bottom, _, top = candle.segments[0]
    for value, expected in [(2, back), (6.5, front)]:
        hit = figure.hit_test(x, bottom + (top - bottom) * value / 10, 0)
        assert (hit["layer"], hit["row_index"]) == (expected, 0)
