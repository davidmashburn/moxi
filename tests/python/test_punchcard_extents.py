"""Positive punchcard counts keep their source identity at all scales."""

import pytest

from moxi import PlotSpec, plot
from moxi.figure import _Raster


def _punchcard(count):
    spec = PlotSpec("")
    layer = spec.add_catalog_mark("punchcard", x_field="day", y_field="hour")
    spec.specialize(layer, series_fields=["count"])
    columns = {"day": ["Tue", "Mon", "Tue"], "hour": ["AM", "AM", "PM"],
               "count": [0, count, 20]}
    return plot(columns, spec, width=320, height=240)


@pytest.mark.parametrize("count", [5e-324, 1e-323])
def test_tiny_positive_punchcard_retains_minimum_marker_and_source(count):
    reference = _punchcard(1)
    tiny = _punchcard(count)
    center = next(reference._render_geometries())[1].points[0]
    assert reference.hit_test(*center, tolerance=0)["row_index"] == 1
    assert tiny.hit_test(*center, tolerance=0) == reference.hit_test(*center, tolerance=0)
    assert _punchcard(0).hit_test(*center, tolerance=0) is None
    assert tiny.table()[1]["count"] == count
    assert tiny.to_svg() == reference.to_svg()
    assert tiny.to_rgba() == reference.to_rgba()
    assert tiny.to_pdf() == reference.to_pdf()


def test_large_punchcard_limits_raster_work_to_image(monkeypatch):
    original = _Raster.blend

    def checked_blend(self, x, y, color):
        assert 0 <= x < self.width and 0 <= y < self.height
        original(self, x, y, color)

    monkeypatch.setattr(_Raster, "blend", checked_blend)
    assert _punchcard(10000).to_rgba() == _punchcard(5000).to_rgba()
