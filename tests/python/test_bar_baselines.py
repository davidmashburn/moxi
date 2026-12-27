"""Ordinary bars use the visible zero on their fitted vertical scale."""

import sys
import xml.etree.ElementTree as ET

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["bar", "column"])
@pytest.mark.parametrize("values", [
    [-2., 0., 3.], [-2., 1., 3.], [0., 0., 0.], [1., 2., 3.], [-3., -2., -1.],
    [-5e-324, 0., 5e-324], [-sys.float_info.max, 0., sys.float_info.max],
    [0., 1., 4.], [-4., -1., 0.],
])
def test_bar_endpoints_and_zero_rows(mark, values):
    spec = PlotSpec("")
    spec.add_layer(mark, color=(1., 0., 0., 1.))
    figure = plot(dict(x=[0, 1, 2], y=values), spec, width=320, height=241)
    _, top, _, height, *_ = figure._layout()
    points = figure._screen_geometry(figure.spec.layers[0]).points
    if 0. in values:
        zero = points[values.index(0.)][1]
    elif min(values) < 0. < max(values):
        # Linear interpolation between the observed endpoints.
        zero = points[0][1] + (points[-1][1] - points[0][1]) * (-values[0]) / (values[-1] - values[0])
    else:
        zero = top if max(values) < 0. else top + height
    bars = ET.fromstring(figure.to_svg()).findall(f".//{{*}}rect[@data-mark='{mark}']")
    rectangles = [line.split() for line in figure.to_pdf().decode("latin1").splitlines()
                  if line.startswith("1 0 0 rg ") and line.endswith(" re f")]
    assert len(bars) == len(rectangles) == len(points) == len(values)
    rgba = figure.to_rgba()
    for index, ((x, y), bar, rect) in enumerate(zip(points, bars, rectangles)):
        assert figure.hit_test(x, y, 0)["row_index"] == index
        assert float(bar.get("y")) == pytest.approx(min(y, zero), abs=.001)
        assert float(bar.get("height")) == pytest.approx(abs(zero - y), abs=.001)
        assert figure.height - float(rect[5]) == pytest.approx(max(y, zero), abs=.001)
        assert float(rect[7]) == pytest.approx(abs(zero - y), abs=.001)
        painted = []
        for row in range(figure.height):
            offset = 4 * (row * figure.width + int(x))
            if rgba[offset:offset+3] == b"\xff\x00\x00":
                painted.append(row)
        if values[index] == 0.:
            assert not painted
        else:
            assert min(painted) == pytest.approx(min(y, zero), abs=1.)
            assert max(painted) == pytest.approx(max(y, zero), abs=1.)
