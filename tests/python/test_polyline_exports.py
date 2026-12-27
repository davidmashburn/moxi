"""A connected specialized stroke blends once, even at a shared vertex."""

import re

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["parallel", "bump", "arc_diagram"])
def test_one_stroke_per_specialized_path(mark):
    spec = PlotSpec("")
    if mark == "arc_diagram":
        spec.specialize(spec.add_catalog_mark(mark, x_field="source", y_field="weight", x2_field="target"))
        data = dict(source=["A", "B"], target=["B", "C"], weight=[1, 2])
    else:
        spec.specialize(spec.add_catalog_mark(mark, x_field="name", y_field="a"), series_fields=["b", "c"])
        data = dict(name=["target", "min", "max"], a=[.5, 0, 1], b=[.5, 0, 1], c=[.5, 0, 1])
    spec.layers[0].line_width = 4
    spec.layers[0].opacity = .5
    figure = plot(data, spec, width=320, height=480)
    svg = figure.to_svg()
    pdf = figure.to_pdf().decode("latin1")
    strokes = [line for line in pdf.splitlines() if " RG " in line and " 1 J " not in line and line.endswith(" S Q")]
    edges = [line for line in strokes if line.count(" l") > 1]
    assert len(strokes) - len(edges) == {"parallel": 3, "arc_diagram": 0, "bump": 6}[mark]
    assert len(edges) == svg.count(b"<polyline") == (2 if mark == "arc_diagram" else 3)
    assert "/CA 0.5 " in pdf
    for line in edges:
        assert line.count(" l") == (48 if mark == "arc_diagram" else 2)
        assert " w 4 M " in line
    if mark == "arc_diagram":
        assert {line.split(" RG ")[1].split()[0] for line in edges} == {"8", "12"}


def test_bitmap_parallel_path_blends_once_at_shared_vertex():
    spec = PlotSpec("")
    spec.specialize(spec.add_catalog_mark("parallel", x_field="team", y_field="a"), series_fields=["b", "c"])
    spec.layers[0].line_width = 6
    spec.layers[0].opacity = .5
    figure = plot(dict(team=["target", "min", "max"], a=[.5, 0, 1], b=[.5, 0, 1], c=[.5, 0, 1]),
                  spec, width=320, height=480)
    assert b'points="54,234 178,234 302,234"' in figure.to_svg()
    rgba = figure.to_rgba()

    def pixel(x):
        start = (234 * 320 + x) * 4
        return rgba[start:start + 4]

    assert 64 < pixel(150)[0] < 255
    # Both the first and middle axes lie behind this stroke.
    assert pixel(150) == pixel(190)
    assert pixel(54) == pixel(178) != pixel(150)


def test_joined_arc_pdf_uses_decimal_operands_near_zero():
    spec = PlotSpec("")
    spec.specialize(spec.add_catalog_mark("arc_diagram", x_field="source", y_field="weight", x2_field="target"))
    data = dict(source=["A", "B", "A"], target=["C", "A", "B"], weight=[0, 1, 2])
    pdf = plot(data, spec, width=145, height=18).to_pdf()
    paths = [line for line in pdf.splitlines() if b" RG " in line and line.count(b" l") > 1]
    assert paths
    assert not any(re.search(rb"\d[eE][+-]?\d", path) for path in paths)
