"""A box layer without a summary transform draws one box per row."""

import xml.etree.ElementTree as ET

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("height", [173, 240, 480])
@pytest.mark.parametrize("opacity", [0., .5, 1.])
def test_row_box_exports_match_svg_height_and_median(height, opacity):
    spec = PlotSpec("")
    spec.add_layer("box", color=(1., 0., 0., .5))
    spec.layers[0].opacity = opacity
    figure = plot(dict(x=[0, 1, 2], y=[0, 1, 2]), spec, width=320, height=height)
    boxes = [e for e in ET.fromstring(figure.to_svg()).iter() if e.get("data-mark") == "box"]
    rgba = figure.to_rgba()
    pdf = figure.to_pdf().decode("latin1")
    fills = [line.split() for line in pdf.splitlines() if " re f Q" in line and " gs " in line]
    medians = [line.split() for line in pdf.splitlines() if " RG 1 w " in line and line.startswith("0.141176")]
    assert len(boxes) == len(fills) == len(medians) == 3
    for box, fill, median in zip(boxes, fills, medians):
        left, top, width, h = (float(box.get(key)) for key in ("x", "y", "width", "height"))
        x, y = left + width/2, top + h/2
        offset = 4 * (int(y) * figure.width + int(x))
        assert rgba[offset:offset+3] == bytes((36, 50, 74))
        sample = 4 * (int(top + 1.5) * figure.width + int(x))
        assert rgba[sample+1] == pytest.approx(255 * (1 - .5 * opacity), abs=1)
        assert f"{fill[1]} << /ca {.5 * opacity:g} >>" in pdf
        assert list(map(float, fill[-7:-3])) == pytest.approx((left, height-top-h, width, h), abs=.002)
        assert list(map(float, median[6:8] + median[9:11])) == pytest.approx(
            (x-9, height-y, x+9, height-y), abs=.002
        )
