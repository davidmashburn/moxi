"""A transparent heat layer must not paint or intercept its occupied cells."""

import xml.etree.ElementTree as ET

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["heatmap", "hexbin", "row"])
@pytest.mark.parametrize("alpha,opacity", [(0., 1.), (1., 0.), (5e-324, .25), (.5, .5), (1., 1.)])
def test_heat_visibility_matches_svg(mark, alpha, opacity):
    spec = PlotSpec("")
    color = (1., 0., 0., alpha)
    if mark == "row":
        spec.add_layer("heatmap", color=color)
    else:
        getattr(spec, "add_" + mark)("", "x", "y", 2, 2, color=color)
    spec.layers[-1].opacity = opacity
    figure = plot(dict(x=[0, 1, 2], y=[0, 2, 1]), spec, width=320, height=240)
    cells = [el for el in ET.fromstring(figure.to_svg()).iter() if el.get("data-mark")]
    assert len(cells) == (3 if mark == "row" else 2)
    visible = alpha * opacity > 0
    rgba = figure.to_rgba()
    for index, cell in enumerate(cells):
        x = float(cell.get("x")) + float(cell.get("width")) / 2
        y = float(cell.get("y")) + float(cell.get("height")) / 2
        assert (cell.get("fill") != "rgba(255,0,0,0)") == visible
        offset = (int(y) * figure.width + int(x)) * 4
        assert (rgba[offset:offset + 4] != bytes([255] * 4)) == visible
        hit = figure.hit_test(x, y)
        if visible:
            assert hit["layer"] == spec.layers[-1].id and hit["row_index"] == index
        else:
            assert hit is None
    assert (b"1 0 0 rg " in figure.to_pdf()) == visible


@pytest.mark.parametrize("mark", ["heatmap", "hexbin", "row"])
@pytest.mark.parametrize("hidden", [False, True])
def test_heat_cell_over_scatter(mark, hidden):
    spec = PlotSpec("")
    rear = spec.add_layer("scatter", color=(0., 0., 1., 1.))
    if mark == "row":
        spec.add_layer("heatmap", color=(1., 0., 0., 1.))
    else:
        getattr(spec, "add_" + mark)("", "x", "y", 1, 1, color=(1., 0., 0., 1.))
    front = spec.layers[-1]
    front.opacity = 0. if hidden else 1.
    figure = plot(dict(x=[0, 1, 2], y=[0, 1, 2]), spec)
    x, y = figure._points(spec.layers[0])[1]
    hit = figure.hit_test(x, y, tolerance=.01)
    assert hit["layer"] == (rear if hidden else front.id)
    assert hit["row_index"] == (1 if hidden or mark == "row" else 0)
    offset = (int(y) * figure.width + int(x)) * 4
    assert (figure.to_rgba()[offset:offset + 4] == bytes([0, 0, 255, 255])) == hidden


@pytest.mark.parametrize("mark", ["heatmap", "hexbin", "row"])
@pytest.mark.parametrize("alpha,opacity", [(1., 1.), (.5, .5), (.05, .25)])
def test_cell_intensity_modulates_layer_alpha_in_every_export(mark, alpha, opacity):
    spec = PlotSpec("")
    color = (1., 0., 0., alpha)
    if mark == "row":
        spec.add_layer("heatmap", color=color)
        values = list(range(6))
        intensities = [.2, 2/6, 3/6, 4/6, 5/6, 1.]
    else:
        getattr(spec, "add_" + mark)("", "x", "y", 3, 3, color=color)
        values = [0.] * 25 + [1., 2., 2., 2.]
        intensities = [1., .05, .12]
    spec.layers[0].opacity = opacity
    figure = plot(dict(x=values, y=values), spec, width=320, height=240)
    cells = [el for el in ET.fromstring(figure.to_svg()).iter()
             if el.tag.endswith("rect") and "data-mark" in el.attrib]
    pdf = figure.to_pdf().decode("latin1")
    fills = [line.split() for line in pdf.splitlines() if "1 0 0 rg " in line]
    rgba = figure.to_rgba()
    assert len(fills) == len(cells) == len(intensities)
    for cell, fill, intensity in zip(cells, fills, intensities):
        assert float(cell.attrib["opacity"]) == pytest.approx(intensity, abs=1e-6)
        expected = alpha * opacity * intensity
        x, y, width, height = (float(cell.attrib[name]) for name in ("x", "y", "width", "height"))
        offset = 4 * (int(y + height/2) * figure.width + int(x + width/2))
        assert rgba[offset+1] == pytest.approx(255 * (1 - expected), abs=1)
        assert fill[0] == "q" and fill[-1] == "Q"
        assert f"{fill[1]} << /ca {expected:g} >>" in pdf
        assert list(map(float, fill[-7:-3])) == pytest.approx(
            [x, figure.height-y-height, width, height], abs=.001
        )


def test_generic_hexbin_points_keep_marker_geometry():
    def render(mark):
        spec = PlotSpec("")
        spec.add_layer(mark, color=(1., 0., 0., .5))
        return plot(dict(x=[0, 1, 2], y=[0, 1, 2]), spec, width=320, height=240)

    points = render("hexbin")
    markers = render("scatter")
    circles = [item for item in ET.fromstring(points.to_svg()).iter() if item.tag.endswith("circle")]
    assert [float(item.attrib["r"]) for item in circles] == [3., 3., 3.]
    assert points.to_rgba() == markers.to_rgba()
    assert points.to_pdf() == markers.to_pdf()
