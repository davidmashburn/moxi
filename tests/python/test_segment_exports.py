"""PDF segment visibility follows the per-row SVG style."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["graph", "sankey", "arc_diagram", "chord", "barbs", "effect_scatter"])
def test_pdf_segment_alpha_is_local_to_the_source_row(mark):
    spec = PlotSpec()
    spec.add_catalog_mark(mark, x2_field="x2", y2_field="y2", opacity_field="fade", color=(1, 0, 1e-5, .5))
    spec.layers[0].opacity = .5
    figure = plot(dict(x=[0, 0], y=[1, 2], x2=[1, 1], y2=[1, 2], fade=[.5, 0]), spec)
    pdf = figure.to_pdf().decode("latin1")
    assert "/GS0 << /CA 0.125 >>" in pdf
    assert "/GS1 << /CA 0 >>" in pdf
    strokes = [line for line in pdf.splitlines() if "1 0 0.00001 RG" in line]
    assert len(strokes) == 2
    for index, stroke in enumerate(strokes):
        assert stroke.startswith(f"q /GS{index} gs ") and stroke.endswith(" l S Q")


def test_pdf_candle_body_and_wick_use_the_same_alpha():
    spec = PlotSpec()
    spec.add_catalog_mark("candlestick", y2_field="open", stat_low_field="low", stat_high_field="high",
                          color=(1, 0, 0, .5))
    spec.layers[0].opacity = .5
    figure = plot(dict(x=[0], y=[2], open=[1], low=[0], high=[3]), spec)
    pdf = figure.to_pdf().decode("latin1")
    assert "/GS0 << /CA 0.25 >>" in pdf
    assert "/Fill0 << /ca 0.25 >>" in pdf
    assert "q /GS0 gs 1 0 0 RG" in pdf
    assert "q /Fill0 gs 1 0 0 rg" in pdf


def test_pdf_hidden_specialized_lollipop_does_not_leave_a_stem():
    spec = PlotSpec()
    layer_id = spec.add_catalog_mark("lollipop", x_field="category", y_field="value", color=(1, 0, 0, 1))
    spec.specialize(layer_id)
    spec.layers[0].opacity = 0
    pdf = plot(dict(category=["A"], value=[1]), spec).to_pdf().decode("latin1")
    assert "/GS0 << /CA 0 >>" in pdf
    strokes = [line for line in pdf.splitlines() if "1 0 0 RG " in line]
    assert len(strokes) == 2  # Both the stem and the round marker.
    assert all(line.startswith("q /GS0 gs ") and line.endswith(" S Q") for line in strokes)
