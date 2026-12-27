"""Picking follows the styles used to paint point and line anchors."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["line", "scatter"])
@pytest.mark.parametrize("alpha,opacity,visible", [
    (1., 0., False), (0., 1., False), (5e-324, .25, False),
    (1., .25, True), (1., 1., True),
])
def test_cartesian_anchor_ignores_unpainted_layer(mark, alpha, opacity, visible):
    spec = PlotSpec("Repeated observations")
    back = spec.add_scatter()
    add = spec.add_line if mark == "line" else spec.add_scatter
    front = add(color=(1., 0., 0., alpha))
    spec.layers[-1].opacity = opacity
    data = dict(x=[1, 2, 3], y=[2, 4, 1])
    figure = plot(data, spec)
    x, y = figure._points(spec.layers[-1])[1]
    for delta in (0, 4):
        hit = figure.hit_test(x + delta, y, tolerance=delta)
        assert (hit["layer"], hit["row_index"]) == (front if visible else back, 1)
    assert figure.hit_test(x + 4, y, tolerance=3) is None
    spec.layers[0].opacity = 0.
    if not visible:
        assert figure.hit_test(x, y) is None


@pytest.mark.parametrize("mark", ["beeswarm", "punchcard", "effect_scatter"])
def test_catalog_marker_visibility_is_per_row(mark):
    spec = PlotSpec("Individual observations")
    spec.add_catalog_mark(mark, opacity_field="alpha")
    data = dict(x=[1, 2, 3], y=[2, 4, 1], alpha=[0., .5, 0.])
    figure = plot(data, spec)
    points = figure._points(spec.layers[0])
    assert figure.hit_test(*points[0]) is None
    assert figure.hit_test(*points[1])["row_index"] == 1
    assert figure.hit_test(*points[2]) is None
    assert [row["row_index"] for row in figure.table()] == [0, 1, 2]


@pytest.mark.parametrize("first,second", [(0., 1.), (1., 0.)])
def test_catalog_polyline_uses_one_stroke_for_all_anchors(first, second):
    spec = PlotSpec("Single stroke")
    spec.add_catalog_mark("bump", opacity_field="alpha")
    figure = plot(dict(x=[1, 2], y=[3, 4], alpha=[first, second]), spec)
    point = figure._points(spec.layers[0])[1]
    hit = figure.hit_test(*point)
    if first:
        assert hit["row_index"] == 1
    else:
        assert hit is None


@pytest.mark.parametrize("mark", ["scatter", "line"])
@pytest.mark.parametrize("alpha,opacity", [(0., 1.), (1., 0.), (.8, .5), (1., 1.)])
def test_pdf_point_uses_round_marker_and_effective_opacity(mark, alpha, opacity):
    spec = PlotSpec("")
    spec.add_layer(mark, color=(1e-5, .5, 1., alpha))
    layer = spec.layers[0]
    layer.size, layer.opacity = 15., opacity
    figure = plot(dict(x=[1], y=[2]), spec)
    pdf = figure.to_pdf().decode("latin1")
    x, y = figure._points(layer)[0]
    point = f"{x:g} {figure.height-y:g}"
    assert f"/GS0 << /CA {alpha*opacity:g} >>" in pdf
    assert f"q /GS0 gs 0.00001 0.5 1 RG 1 J 15 w {point} m {point} l S Q" in pdf
