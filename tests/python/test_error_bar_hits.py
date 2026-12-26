"""Error-bar anchors retain their table identity when a value is omitted."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("missing", [None, "bad", float("nan"), float("inf"), -float("inf")])
@pytest.mark.parametrize("x", [[1, 2, 3, 4], ["a", "b", "c", "d"]])
def test_error_bar_hit_keeps_original_row(missing, x):
    spec = PlotSpec("Readings")
    layer = spec.add_error_bar()
    figure = plot(dict(x=x, y=[missing, 4, missing, 6], y2=[0, 3, 2, None]), spec)
    points = figure._points(spec.layers[0])
    assert len(points) == 2
    for point, row in zip(points, (1, 3)):
        hit = figure.hit_test(*point, tolerance=0)
        assert hit["layer"] == layer
        assert hit["row_index"] == row


@pytest.mark.parametrize("mark", ["error_bar", "lollipop"])
@pytest.mark.parametrize("alpha,opacity", [(0., 1.), (1., 0.), (.25, .5)])
def test_invisible_range_does_not_hide_another_anchor(mark, alpha, opacity):
    spec = PlotSpec("Ranges")
    for a in (1., alpha):
        color = (1., 0., 0., a)
        if mark == "error_bar":
            spec.add_error_bar(color=color)
        else:
            spec.add_catalog_mark(mark, color=color)
    spec.layers[-1].opacity = opacity
    figure = plot(dict(x=[0, 1], y=[4, 5], y2=[3, 6]), spec)
    visible = spec.layers[1 if alpha * opacity else 0]
    for row, point in enumerate(figure._points(spec.layers[0])):
        hit = figure.hit_test(*point, tolerance=0)
        assert hit["layer"] == visible.id
        assert hit["row_index"] == row


def test_lollipop_uses_each_stems_opacity():
    spec = PlotSpec("Stems")
    spec.add_catalog_mark("lollipop", opacity_field="a")
    figure = plot(dict(x=[0, 1], y=[4, 5], a=[0., .25]), spec)
    first, second = figure._points(spec.layers[0])
    assert figure.hit_test(*first, tolerance=0) is None
    assert figure.hit_test(*second, tolerance=0)["row_index"] == 1
