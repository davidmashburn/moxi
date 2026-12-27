"""Ordinary PDF paths preserve the line's effective stroke and joins."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize(("alpha", "opacity", "expected"), [
    (1., 0., "0"), (.8, .5, "0.4"), (1., 1e-5, "0.00001"), (1., 1., "1"),
])
def test_pdf_polyline_is_painted_once_with_scoped_opacity(alpha, opacity, expected):
    spec = PlotSpec("")
    spec.add_line(color=(1e-6, 0., 1., alpha))
    spec.layers[0].opacity = opacity
    spec.layers[0].line_width = 3.
    spec.add_line(y_field="other", color=(1., 0., 0., 1.))
    figure = plot(dict(x=[0, 1, 0, 1], y=[0, 1, 0, 1], other=[1, 0, 1, 0]), spec)
    pdf = figure.to_pdf().decode("latin1")
    strokes = [line for line in pdf.splitlines() if " RG " in line and line.count(" l ") > 1]
    assert len(strokes) == 2
    for command, rgb, value in zip(strokes, ("0.000001 0 1", "1 0 0"), (expected, "1")):
        state = command.split()[1]
        assert f"{state} << /CA {value} >>" in pdf
        assert command.startswith(f"q {state} gs {rgb} RG ")
        assert " w 4 M " in command
        assert command.count(" l ") == 3
        assert command.count(" S") == 1
        assert command.endswith(" S Q")
