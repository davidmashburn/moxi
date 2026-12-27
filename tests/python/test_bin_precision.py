"""Binned plots retain the same proportions and picks under changes of units."""
import math
import sys

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("mark", ["histogram", "density", "heatmap", "hexbin"])
@pytest.mark.parametrize("low,step,span", [
    (1e20, 0.0, 0), (1e20, math.ulp(1e20), 1), (-1e20, math.ulp(1e20), 11),
    (0.0, math.ulp(0.0), 1), (0.0, sys.float_info.max / 4, 4),
    (-sys.float_info.max, sys.float_info.max / 2, 4),
])
def test_bins_preserve_scaled_samples_and_picks(mark, low, step, span):
    def draw(values):
        spec = PlotSpec("Bins")
        if mark in ("heatmap", "hexbin"):
            getattr(spec, "add_" + mark)("cells", "x", "y", 4, 4)
        else:
            getattr(spec, "add_" + mark)("counts", "x", 4)
        return plot(dict(x=values, y=values[::-1]), spec, width=200, height=150)

    units = [0, span // 4, span // 4, span // 2, span]
    reference = draw(units)
    # Adding a step at a time avoids overflowing a positive intermediate.
    samples = [low]
    for _ in range(span):
        samples.append(samples[-1] + step)
    actual = draw([samples[i] for i in units])
    assert actual.to_svg() == reference.to_svg()
    assert actual.to_rgba() == reference.to_rgba()
    for x in range(15, 200, 23):
        for y in range(15, 150, 19):
            expected = reference.hit_test(x, y)
            hit = actual.hit_test(x, y)
            if expected is None:
                assert hit is None
            else:
                assert hit is not None
                for coordinate in ("x", "y"):
                    assert hit.pop(coordinate) == pytest.approx(expected.pop(coordinate), abs=1e-10)
                assert hit == expected
