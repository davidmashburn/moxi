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


@pytest.mark.parametrize("mark", ["error_bar", "lollipop"])
def test_pdf_range_stems_include_both_caps_and_scoped_opacity(mark):
    spec = PlotSpec("Ranges")
    if mark == "error_bar":
        spec.add_error_bar(color=(1., 0., 0., .8))
        styles = [("1 0 0", "0.4")] * 3
    else:
        spec.add_catalog_mark(mark, color_field="c", opacity_field="a")
        styles = [("0 0.35 1", "0"), ("0.5 0.35 0.5", "0.25"), ("1 0.35 0", "0.5")]
    layer = spec.layers[0]
    layer.line_width = 3.
    layer.opacity = .5
    figure = plot(dict(x=[0, 1, 2], y=[2, 5, 3], y2=[4, 3, 4], a=[0., .5, 1.], c=[0, 1, 2]), spec)
    pdf = figure.to_pdf().decode("latin1")
    commands = [line for line in pdf.splitlines() if " RG 3 w " in line]
    assert len(commands) == 3
    for line, (ink, opacity), (x, lo, hi) in zip(commands, styles, figure._screen_geometry(layer).errors):
        state = line.split()[1]
        assert f"{state} << /CA {opacity} >>" in pdf
        bottom, top = figure.height - lo, figure.height - hi
        assert line == (
            f"q {state} gs {ink} RG 3 w {x:g} {bottom:g} m {x:g} {top:g} l S "
            f"{x-4:g} {bottom:g} m {x+4:g} {bottom:g} l S "
            f"{x-4:g} {top:g} m {x+4:g} {top:g} l S Q"
        )


def test_pdf_error_bar_opacity_is_a_decimal_operand():
    spec = PlotSpec("Ranges")
    spec.add_error_bar(color=(0., 0., 1., 1e-6))
    figure = plot(dict(x=[1], y=[3], y2=[4]), spec)
    assert b"/CA 0.000001 " in figure.to_pdf()
