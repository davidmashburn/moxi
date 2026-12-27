"""Rendering a centered stream preserves its shape at tiny positive scales."""

import math

import pytest

from moxi import PlotSpec, plot


def streams(scale, a=(1, 2, 3), b=(2, 3, 4)):
    spec = PlotSpec("")
    layer = spec.add_catalog_mark("streamgraph", x_field="name", y_field="a")
    spec.specialize(layer, series_fields=["a", "b"])
    data = dict(name=["West", "East", "South"],
                a=[v * scale for v in a], b=[v * scale for v in b])
    return plot(data, spec, width=320, height=240)


@pytest.mark.parametrize("a,b", [((1, 2, 3), (2, 3, 4)), ((1, 0, 1), (0, 0, 1))])
@pytest.mark.parametrize("export", ["to_svg", "to_pdf", "to_rgba"])
def test_stream_exports_are_scale_invariant(a, b, export):
    tiny = streams(math.ulp(0.0), a, b)
    assert getattr(tiny, export)() == getattr(streams(1, a, b), export)()


def test_stream_pick_between_the_two_bands():
    hit = streams(math.ulp(0.0)).hit_test(100, 132, tolerance=0)
    assert hit["part"] == "a"
    assert hit["source_rows"] == [0, 1]
