"""Bitmap line opacity applies per stroke, including independently painted caps."""

import pytest

from moxi import PlotSpec, plot
from moxi.figure import _Raster


@pytest.mark.parametrize("mark", ["error_bar", "lollipop"])
@pytest.mark.parametrize("width", [2., 4.])
def test_range_strokes_apply_opacity_once_per_path(mark, width):
    spec = PlotSpec("")
    if mark == "error_bar":
        spec.add_error_bar(color=(1., 0., 0., .5))
    else:
        spec.add_catalog_mark(mark, color=(1., 0., 0., .5))
    layer = spec.layers[0]
    layer.line_width = width
    layer.opacity = .5
    figure = plot(dict(x=[0, 1, 2], y=[1, 2, 3], y2=[4, 5, 6]), spec, width=320, height=240)
    rgba = figure.to_rgba()
    x, y0, y1 = figure._screen_geometry(layer).errors[1]

    def green(x, y):
        return rgba[4 * (int(y) * figure.width + int(x)) + 1]

    assert green(x, (y0 + y1)/2) == pytest.approx(191, abs=1)
    for y in (y0, y1):
        assert green(x + 3, y) == pytest.approx(191, abs=1)
        assert green(x, y) == pytest.approx(143, abs=1)


def test_repeated_translucent_strokes_never_reuse_old_coverage():
    bitmap = _Raster(12, 12)
    ink = (255, 0, 0, 128)
    for _ in range(3):
        bitmap.line((1, 2), (9, 2), 2., ink)
        for _ in range(254):
            bitmap.line((1, 8), (9, 8), 2., ink)
    assert bitmap.pixels[4 * (2 * 12 + 5) + 1] in (30, 31)
