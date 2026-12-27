"""Vector bar fills follow the same opacity and top edge as SVG."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["bar", "column", "histogram"])
@pytest.mark.parametrize("alpha,opacity", [(0., 1.), (1., 0.), (.25, 1.), (.5, .5)])
def test_bar_fill_is_local_to_each_pdf_rectangle(mark, alpha, opacity):
    spec = PlotSpec()
    color = (1e-5, .5, 1., alpha)
    if mark == "histogram":
        spec.add_histogram("", "x", 3, color=color)
    else:
        spec.add_bar("", "x", "y", color=color)
        spec.layers[0].mark = mark
    spec.layers[0].opacity = opacity
    pdf = plot(dict(x=[0, 1, 2], y=[1, 2, 3]), spec).to_pdf().decode("latin1")
    assert f"/Fill0 << /ca {alpha * opacity:g} >>" in pdf
    bars = [line for line in pdf.splitlines() if "0.00001 0.5 1 rg" in line]
    assert len(bars) == 3
    assert all(line.startswith("q /Fill0 gs ") and line.endswith(" re f Q") for line in bars)


def test_short_pdf_histogram_bars_extend_downward_from_their_top():
    spec = PlotSpec()
    spec.add_histogram("", "x", 3, color=(.25, 0., .5, 1.))
    figure = plot(dict(x=[0] * 2000 + [1]), spec)
    cells = figure._screen_geometry(spec.layers[0]).rects
    pdf = figure.to_pdf().decode("latin1")
    bars = [line.split() for line in pdf.splitlines() if line.startswith("0.25 0 0.5 rg ")]
    assert len(bars) == len(cells) == 3
    assert sum(y1 - y0 < 1 for _, y0, _, y1, _ in cells) == 2
    for bar, (_, y0, _, y1, _) in zip(bars, cells):
        assert float(bar[7]) == pytest.approx(max(1, y1 - y0), abs=.001)
        assert figure.height - float(bar[5]) - float(bar[7]) == pytest.approx(y0, abs=.001)
