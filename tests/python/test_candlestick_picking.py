"""Candlestick picking follows the visible minimum body extent."""
import math
import re
import xml.etree.ElementTree as ET

import pytest

from moxi import PlotSpec, plot


def candle(specialized, shape, sliced, *, delta=0, width=640):
    data = dict(category=[1, 100, 10000] if shape == "sparse" else ["A", "B", "C"],
                open=[3, 6, 5], close=[7, 2, 5 + delta], low=[1, 1, 3], high=[8, 8, 7])
    if delta:
        data["category"] = [0, 1, 10000]
    if shape == "flat":
        data.update({field: [5, 5, 5] for field in ("open", "close", "low", "high")})
    if sliced:
        data = {field: values[1:] for field, values in data.items()}
    spec = PlotSpec("candlestick")
    identity = spec.add_catalog_mark("candlestick", x_field="category", y_field="close",
                                     y2_field="open", stat_low_field="low", stat_high_field="high")
    if specialized:
        spec.specialize(identity)
    return plot(data, spec, width=width), data


@pytest.mark.parametrize("specialized", [False, True])
@pytest.mark.parametrize("shape", ["regular", "sparse", "flat"])
@pytest.mark.parametrize("sliced", [False, True])
def test_doji_visible_strip_is_pickable(specialized, shape, sliced):
    figure, data = candle(specialized, shape, sliced)
    row = len(data["category"]) - 1
    bodies = [(getattr(g, "source_row", index), bounds)
              for _, g in figure._render_geometries()
              for index, bounds in enumerate(g.rects)]
    left, top, right, bottom, _ = next(bounds for source, bounds in bodies if source == row)
    assert top == bottom
    x, y = left + (right - left) / 4, top + .5
    # Verify this is inside an exported one-pixel body, away from its wick.
    svg = ET.fromstring(figure.to_svg())
    rects = svg.findall('.//{*}rect[@data-mark="candlestick"]')
    assert any(abs(float(r.attrib["x"]) - left) < .001 and
               abs(float(r.attrib["y"]) - top) < .001 and
               float(r.attrib["height"]) == 1 for r in rects)
    px, py = int(x), int(y)
    rgba = figure.to_rgba()
    assert rgba[(py * figure.width + px) * 4:(py * figure.width + px) * 4 + 3] != b'\xff\xff\xff'
    assert re.search(rb'\s1 re f', figure.to_pdf())
    for tolerance in (0, 8):
        hit = figure.hit_test(x, y, tolerance)
        assert hit is not None
        assert (hit["row_index"], hit["part"]) == (row, "body" if specialized else "mark")
        assert "source_rows" not in hit
    assert figure.hit_test(x, top + 1.5, 0) is None
    assert figure.table()[row]["category"] == data["category"][row]


@pytest.mark.parametrize("specialized", [False, True])
@pytest.mark.parametrize("shape", ["regular", "sparse", "flat"])
@pytest.mark.parametrize("sliced", [False, True])
def test_wicks_bodies_and_export_controls(specialized, shape, sliced):
    figure, data = candle(specialized, shape, sliced)
    for _, geometry in figure._render_geometries():
        for group in (geometry.rects, geometry.segments):
            for index, bounds in enumerate(group):
                a, b, c, d = bounds[:4]
                assert all(math.isfinite(value) for value in bounds)
                hit = figure.hit_test((a + c) / 2, (b + d) / 2, 1)
                assert hit is not None
                assert hit["row_index"] == getattr(geometry, "source_row", index)
    assert [row["category"] for row in figure.table()] == data["category"]
    assert figure.to_png().startswith(b'\x89PNG')
    assert figure.to_svg().startswith(b'<svg')
    assert figure.to_pdf().startswith(b'%PDF')


@pytest.mark.parametrize("specialized", [False, True])
@pytest.mark.parametrize("delta", [-.001, .001])
def test_subpixel_candle_has_pickable_width_and_height(specialized, delta):
    figure, _ = candle(specialized, "sparse", False, delta=delta,
                       width=74 if specialized else 320)
    left, top, right, bottom, _ = [
        rect for _, geometry in figure._render_geometries() for rect in geometry.rects
    ][-1]
    assert 0 < right - left < 1
    assert 0 < bottom - top < 1
    # Probe the painted strip outside both raw bounds and off the wick.
    x, y = (right + left + 1) / 2, (bottom + top + 1) / 2
    hit = figure.hit_test(x, y, 0)
    assert hit is not None and hit["row_index"] == 2
    assert figure.hit_test(left + 1.01, y, 0) is None
    assert figure.hit_test(x, top + 1.01, 0) is None


@pytest.mark.parametrize("opacity,expected", [(1.0, 1), (.25, 1), (0.0, 0)])
def test_overlapping_candle_bodies_pick_last_visible_row(opacity, expected):
    data = dict(category=[0, 1, 10000], open=[3, 6, 5], close=[7, 2, 6],
                low=[1, 1, 3], high=[8, 8, 7], alpha=[1, opacity, 0])
    spec = PlotSpec("overlap")
    spec.add_catalog_mark("candlestick", x_field="category", y_field="close",
                          y2_field="open", stat_low_field="low", stat_high_field="high",
                          opacity_field="alpha")
    figure = plot(data, spec, width=640)
    bodies = ET.fromstring(figure.to_svg()).findall('.//{*}rect[@data-mark="candlestick"]')
    x = float(bodies[1].get("x")) + float(bodies[1].get("width")) / 2
    y = float(bodies[1].get("y")) + float(bodies[1].get("height")) / 2
    assert float(bodies[0].get("x")) < x < float(bodies[0].get("x")) + float(bodies[0].get("width"))
    assert figure.hit_test(x, y, tolerance=0)["row_index"] == expected

    # An isolated invisible row must not win through its anchor or wick either.
    _, geometry = next(iter(figure._render_geometries()))
    assert figure.hit_test(*geometry.points[2]) is None
    x0, y0, _, _ = geometry.segments[2]
    assert figure.hit_test(x0, y0) is None
