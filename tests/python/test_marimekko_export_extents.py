"""Regression: specialized Marimekko exports preserve computed cell extents."""
import math
import re
import struct
import zlib
from xml.etree import ElementTree as ET

import pytest

from moxi import PlotSpec, plot


def _skewed(axis):
    columns = ({"category": ["bulk", "empty", "thin"], "a": [100000., 0., 0.], "b": [0., 0., 1.]}
               if axis == "width" else {"category": ["A"], "a": [1.], "b": [100000.]})
    spec = PlotSpec("")
    layer = spec.add_catalog_mark("marimekko", x_field="category", y_field="a")
    spec.specialize(layer, series_fields=["a", "b"])
    return plot(columns, spec, width=640, height=480)


@pytest.mark.parametrize("axis", ["width", "height"])
@pytest.mark.parametrize("format", ["svg", "pdf"])
def test_specialized_marimekko_preserves_subpixel_extent(axis, format):
    figure = _skewed(axis)
    index = -1 if axis == "width" else 0
    left, top, right, bottom, _ = [g for _, g in figure._render_geometries()][index].rects[0]
    expected = right-left if axis == "width" else bottom-top
    assert 0 < expected < .01
    if format == "svg":
        elements = ET.fromstring(figure.to_svg()).findall('.//{*}rect[@data-mark="marimekko"]')
        observed = float(elements[index].get(axis))
    else:
        rectangles = re.findall(rb" rg ([-+0-9.e]+) ([-+0-9.e]+) ([-+0-9.e]+) ([-+0-9.e]+) re f", figure.to_pdf())[1:]
        observed = float(rectangles[index][2 if axis == "width" else 3])
    assert observed == pytest.approx(expected, rel=2e-5, abs=1e-8)


def _png_pixel(figure, x, y):
    blob = figure.to_png()
    at, packed = 8, bytearray()
    while at < len(blob):
        size = struct.unpack(">I", blob[at:at+4])[0]
        if blob[at+4:at+8] == b"IDAT":
            packed.extend(blob[at+8:at+8+size])
        at += size+12
    raw = zlib.decompress(packed)
    stride = 1 + figure.width*4
    assert raw[y*stride] == 0  # The deterministic writer uses unfiltered RGBA rows.
    start = y*stride + 1 + x*4
    return raw[start:start+4]


@pytest.mark.parametrize("axis", ["width", "height"])
def test_specialized_marimekko_png_does_not_spill_beyond_plot(axis):
    figure = _skewed(axis)
    left, top, width, height, *_ = figure._layout()
    x, y = ((math.ceil(left+width), math.floor(top+height/2)) if axis == "width"
            else (math.floor(left+width/2), math.ceil(top+height)))
    assert figure.hit_test(x+.5, y+.5, tolerance=0) is None
    # Compare with an otherwise identical zero cell, retaining the axis line.
    columns = {key: list(values) for key, values in figure.data.columns.items()}
    columns["b" if axis == "width" else "a"][-1 if axis == "width" else 0] = 0.
    control = plot(columns, figure.spec, width=figure.width, height=figure.height)
    assert _png_pixel(figure, x, y) == _png_pixel(control, x, y)


def test_tiny_marimekko_pdf_uses_decimal_operands():
    figure = _skewed("width")
    columns = {"category": ["bulk", "thin"], "a": [1e10, 1.], "b": [0., 0.]}
    tiny = plot(columns, figure.spec, width=640, height=480)
    left, _, right, _, _ = list(tiny._render_geometries())[-1][1].rects[0]
    assert 0 < right-left < .0001
    widths = re.findall(rb" rg [^ ]+ [^ ]+ ([^ ]+) [^ ]+ re f", tiny.to_pdf())
    assert b"e" not in widths[-1].lower()
    assert float(widths[-1]) == pytest.approx(right-left, rel=1e-5)


def test_collapsed_fractional_cell_does_not_overpaint_its_neighbor():
    # Exact integer totals keep the final 1/6 + 4/6 + 1/6 boundary just below
    # one with both sequential and compensated implementations of sum().
    spec = _skewed("width").spec
    columns = {"category": ["one", "two", "three", "thin"],
               "a": [1., 4., 1., 0.], "b": [0., 0., 0., 1e-300]}
    figure = plot(columns, spec, width=640, height=480)
    control = plot(dict(columns, b=[0.] * 4), spec, width=640, height=480)
    cell = list(figure._render_geometries())[-1][1]
    x0, _, x1, _, _ = cell.rects[0]
    assert x0 == x1 and not x0.is_integer()
    assert cell.source_row == 3 and cell.part == "cell:b"
    assert figure.hit_test(621.5, 234.5, tolerance=0)["row_index"] == 2
    assert figure.to_rgba() == control.to_rgba()
    assert figure.to_png() == control.to_png()
