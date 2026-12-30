"""Missing Cartesian observations do not invent values or connect across gaps."""

import math

import pytest

from moxi import Figure, PlotSpec


def chart(mark, x, y):
    spec = PlotSpec("")
    spec.add_layer(mark)
    return Figure({"x": x, "y": y}, spec, 240, 160)


@pytest.mark.parametrize("mark", ["line", "scatter"])
@pytest.mark.parametrize("missing", [None, math.nan, math.inf, -math.inf])
def test_pairwise_domains_and_source_rows(mark, missing):
    figure = chart(mark, [0, 999, 2, missing, 4], [0, missing, 100, -999, 101])
    layer = figure.spec.layers[0]
    raw = figure._raw_geometry(layer)
    assert raw.points == [(0, 0), (2, 100), (4, 101)]
    assert raw.x_domain == pytest.approx((-0.2, 4.2))
    assert raw.y_domain == pytest.approx((-5.05, 106.05))
    points = figure._points(layer)
    assert [figure.hit_test(*pt, tolerance=0)["row_index"] for pt in points] == [0, 2, 4]
    assert len(figure.table()) == 5
    for export in (figure.to_svg(), figure.to_pdf()):
        assert b"nan" not in export.lower() and b"infinity" not in export.lower()
    assert figure.to_png().startswith(b"\x89PNG")


def test_line_gaps_are_separate_strokes_in_every_export():
    figure = chart("line", [0, 1, 2, 3, 4], [1, 1, None, 1, 1])
    svg = figure.to_svg()
    assert svg.count(b"<polyline ") == 2
    assert figure.to_pdf().count(b" 4 M ") == 2
    points = figure._points(figure.spec.layers[0])
    x, y = (points[1][0] + points[2][0]) / 2, points[1][1]
    assert figure.hit_test(x, y) is None
    rgba = figure.to_rgba()
    pixel = 4 * (int(y) * figure.width + int(x))
    assert rgba[pixel:pixel+4] == bytes([255] * 4)


def test_shared_scales_keep_category_positions_across_different_gaps():
    spec = PlotSpec("")
    spec.add_line("a", "category", "a")
    spec.add_scatter("b", "category", "b")
    figure = Figure({"category": ["A", None, "B", "C", math.nan, "A"],
                     "a": [1, 900, None, 3, -900, 4],
                     "b": [None, -800, 10, 20, 800, 30]}, spec)
    line, scatter = (figure._screen_geometry(layer) for layer in spec.layers)
    assert line.x_domain == scatter.x_domain == (-0.1, 2.1)
    assert line.y_domain == scatter.y_domain == pytest.approx((-0.45, 31.45))
    assert line.points[0][0] == line.points[-1][0] == scatter.points[-1][0]
    assert line.points[1][0] == scatter.points[1][0]
    assert figure.hit_test(*scatter.points[0])["row_index"] == 2


@pytest.mark.parametrize("mark", ["line", "scatter"])
def test_with_no_valid_pairs_there_are_no_marks_or_hits(mark):
    figure = chart(mark, [0, None], [math.nan, 0])
    empty = chart(mark, [], [])
    assert figure.hit_test(100, 75, tolerance=1000) is None
    assert figure.to_svg() == empty.to_svg()
    assert figure.to_rgba() == empty.to_rgba()
    assert figure.to_pdf() == empty.to_pdf()
