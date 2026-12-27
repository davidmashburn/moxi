"""Polygon fills retain the source color and opacity in the PDF stream."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["pie", "donut", "radialbar"])
def test_pdf_polygon_uses_row_and_layer_opacity(mark):
    spec = PlotSpec()
    spec.add_catalog_mark(mark, opacity_field="fade", color=(1e-5, 0, 1, .5))
    spec.layers[0].opacity = .5
    figure = plot(dict(x=[0, 1], y=[1, 1], fade=[.5, 0]), spec)
    pdf = figure.to_pdf().decode("latin1")
    assert "/Fill0 << /ca 0.125 >>" in pdf
    assert "/Fill1 << /ca 0 >>" in pdf
    paths = [line for line in pdf.splitlines() if "0.00001 0 1 rg" in line]
    assert len(paths) == 2
    for index, path in enumerate(paths):
        assert path.startswith(f"q /Fill{index} gs ") and path.endswith(" h f Q")


def test_pdf_specialized_funnel_uses_fill_opacity():
    spec = PlotSpec()
    layer_id = spec.add_catalog_mark("funnel", color=(1, 0, 0, .5))
    spec.layers[0].opacity = .5
    spec.specialize(layer_id)
    figure = plot(dict(x=["A", "B", "C"], y=[3, 2, 1]), spec)
    pdf = figure.to_pdf().decode("latin1")
    # The specialized funnel uses its own opaque palette before layer opacity.
    assert figure.to_svg().count(b",0.5)\" data-mark=\"funnel") == 3
    assert "/Fill0 << /ca 0.5 >>" in pdf
    assert pdf.count("q /Fill0 gs ") == 3
