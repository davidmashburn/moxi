"""A reversed linear range changes the projection, never the input order."""

import pytest

from moxi import Figure, PlotSpec


@pytest.mark.parametrize("mark", ["scatter", "line", "bar"])
@pytest.mark.parametrize("reverse_x,reverse_y", [(False, False), (True, False), (False, True), (True, True)])
def test_reversed_exports_and_hits(mark, reverse_x, reverse_y):
    spec = PlotSpec("")
    getattr(spec, "add_" + mark)()
    source = {"x": [0., 4., 10.], "y": [-5., 3., 15.]}
    mirrored = {"x": [-x if reverse_x else x for x in source["x"]],
                "y": [-y if reverse_y else y for y in source["y"]]}
    control = Figure(mirrored, spec.to_json(), 421, 239)
    original = Figure(source, spec.to_json(), 421, 239)
    spec.set_scale("x", reverse=reverse_x)
    spec.set_scale("y", reverse=reverse_y)
    figure = Figure(source, spec.to_json(), 421, 239)
    assert figure.to_svg() == control.to_svg()
    assert figure.to_pdf() == control.to_pdf()
    assert figure.to_rgba() == control.to_rgba()
    assert figure.to_png() == control.to_png()
    for row, point in enumerate(control._points(control.spec.layers[0])):
        assert figure.hit_test(*point, tolerance=0.01)["row_index"] == row
    if reverse_x or reverse_y:
        old = original._points(original.spec.layers[0])[0]
        hit = figure.hit_test(*old, tolerance=0.01)
        if reverse_x and reverse_y:
            assert hit["row_index"] == 2
        else:
            assert hit is None


def test_reversal_follows_live_shared_axes_and_last_setting():
    spec = PlotSpec("")
    spec.add_scatter("a", "x", "a")
    spec.add_line("b", "z", "b")
    figure = Figure({"x": [0., 0.], "z": [10., 10.], "a": [0., 1.], "b": [10., 11.]},
                    spec, 421, 239)
    original = figure.to_svg()
    left, top, width, height, *_ = figure._layout()
    before = [figure._points(layer) for layer in spec.layers]
    spec.set_scale("x", reverse=True)
    spec.set_scale("y", reverse=True)
    for layer, points in zip(spec.layers, before):
        for row, (x, y) in enumerate(points):
            reflected = (2 * left + width - x, 2 * top + height - y)
            assert figure._points(layer)[row] == pytest.approx(reflected)
            hit = figure.hit_test(*reflected, tolerance=0.01)
            assert (hit["layer"], hit["row_index"]) == (layer.id, row)
    spec.set_scale("x")
    spec.set_scale("y")
    assert figure.to_svg() == original


def test_area_closes_on_reflected_edge():
    spec = PlotSpec("")
    spec.add_area()
    spec.set_scale("y", reverse=True)
    figure = Figure({"x": [0., 1.], "y": [1., 2.]}, spec, 421, 239)
    _, top, *_ = figure._layout()
    (x0, _), (x1, _) = figure._points(spec.layers[0])
    assert f"L {x1:g} {top:g} L {x0:g} {top:g} Z".encode() in figure.to_svg()
    rgba = figure.to_rgba()
    for y, filled in [(30, True), (190, False)]:
        index = (y * figure.width + 225) * 4
        assert (rgba[index:index + 3] != bytes([255] * 3)) == filled


def test_reversed_box_body_keeps_group_identity():
    spec = PlotSpec("")
    spec.add_box("values", "y", "group")
    spec.set_scale("x", reverse=True)
    spec.set_scale("y", reverse=True)
    figure = Figure({"group": ["a"] * 5 + ["b"] * 5, "y": list(range(10))}, spec, 421, 239)
    boxes = figure._screen_geometry(spec.layers[0]).boxes
    assert boxes[0][0] > boxes[1][0]
    for i, (x0, x1, q1, q3, *_) in enumerate(boxes):
        assert x0 < x1 and q1 < q3
        hit = figure.hit_test((x0 + x1) / 2, (q1 + q3) / 2, tolerance=0)
        assert hit["source_rows"] == list(range(i * 5, i * 5 + 5))
