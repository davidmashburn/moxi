"""Ordinary candle bodies fit their exported viewport and keep source ownership."""
import xml.etree.ElementTree as ET
import pytest
from moxi import PlotSpec, plot


def candle(specialized=False, kind="category", count=3, sliced=False, size=(640, 480)):
    n = count + int(sliced)
    xs = ([f"K{i}" for i in range(n)] if kind == "category" else
          [i + 1 for i in range(n)] if kind == "numeric" else
          [i ** 3 + 1 for i in range(n)])
    data = dict(category=xs, open=[3] * n, close=[7] * n, low=[1] * n, high=[8] * n)
    data["open"][-1] = data["close"][-1] = 5
    if sliced:
        data = {key: value[1:] for key, value in data.items()}
    spec = PlotSpec("Candles")
    identity = spec.add_catalog_mark("candlestick", x_field="category", y_field="close",
                                     y2_field="open", stat_low_field="low", stat_high_field="high")
    if specialized:
        spec.specialize(identity)
    return plot(data, spec, width=size[0], height=size[1]), data


@pytest.mark.parametrize("specialized", [False, True])
@pytest.mark.parametrize("kind", ["category", "numeric", "sparse"])
@pytest.mark.parametrize("count", [1, 2, 3, 4, 8, 20])
@pytest.mark.parametrize("sliced", [False, True])
@pytest.mark.parametrize("size", [(320, 240), (640, 480), (960, 720)])
def test_candle_bodies_fit_viewport_and_keep_source_rows(specialized, kind, count, sliced, size):
    figure, data = candle(specialized, kind, count, sliced, size)
    bodies = [(getattr(g, "source_row", index), r)
              for _, g in figure._render_geometries() for index, r in enumerate(g.rects)]
    assert len(bodies) == count
    for row, (left, top, right, bottom, _) in bodies:
        assert 0 <= left < right <= figure.width
        # Probe both body edges, including the portions formerly outside the canvas.
        for fraction in (.02, .98):
            x = left + fraction * (right - left)
            y = (top + bottom) / 2 if bottom > top else top + .5
            hit = figure.hit_test(x, y, 0)
            assert hit is not None
            # Subpixel sparse bodies can overlap after the existing 1px minimum.
            owners = [source for source, (a, _, c, _, _) in bodies
                      if a <= x <= a + max(1., c-a)]
            if owners == [row]:
                assert hit["row_index"] == row
    assert [r["row_index"] for r in figure.table()] == list(range(count))
    assert [r["category"] for r in figure.table()] == data["category"]


@pytest.mark.parametrize("specialized", [False, True])
def test_candle_svg_body_extents_match_pickable_geometry(specialized):
    figure, _ = candle(specialized)
    rectangles = ET.fromstring(figure.to_svg()).findall('.//{*}rect[@data-mark="candlestick"]')
    bodies = [r for _, g in figure._render_geometries() for r in g.rects]
    assert len(rectangles) == len(bodies) == 3
    for rect, (left, top, right, bottom, _) in zip(rectangles, bodies):
        x, width = float(rect.get("x")), float(rect.get("width"))
        assert x == pytest.approx(left, abs=.001)
        assert width == pytest.approx(right-left, abs=.001)
        assert 0 <= x and x + width <= figure.width


@pytest.mark.parametrize("kind,count,expected", [
    ("category", 8, (-.35, 7.35)),
    ("sparse", 3, (.6, 9.4)),
])
def test_existing_domains_are_preserved_when_bodies_already_fit(kind, count, expected):
    figure, _ = candle(kind=kind, count=count)
    assert figure._raw_geometry(figure.spec.layers[0]).x_domain == pytest.approx(expected)
