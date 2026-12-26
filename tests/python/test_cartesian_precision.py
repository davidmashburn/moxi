"""Finite Cartesian coordinates retain the same margins after a change of units."""
import math
import sys

import pytest

from moxi import Figure, PlotSpec

_MAX = sys.float_info.max
_TINY = math.ulp(0.0)
_BASIC = [0.0, 1.0, 2.0, 4.0]


def _figure(mark, coordinates):
    spec = PlotSpec("")
    data = {"x": coordinates, "y": coordinates[::-1]}
    if mark == "box":
        data["group"] = ["A", "B", "B", "A"]
        spec.add_box("a", "x", "group")
    elif mark == "ecdf":
        spec.add_ecdf("a", "x")
    elif mark.startswith("shared"):
        spec.add_scatter("a", "x", "y")
        spec.add_line("b", "s", "t")
        spec.shared_scales = {"x": mark != "shared-y", "y": mark != "shared-x"}
        data = {"x": coordinates[:2], "y": coordinates[:2][::-1],
                "s": coordinates[2:], "t": coordinates[2:][::-1]}
    else:
        spec.add_layer(mark, "a", "x", "y")
    return Figure(data, spec, 314, 173)


@pytest.mark.parametrize("mark", ["line", "scatter", "step", "ecdf", "shared", "shared-x", "shared-y", "box"])
@pytest.mark.parametrize("values,reference", [
    ([_MAX] * 4, [0.0] * 4),
    ([-_MAX] * 4, [0.0] * 4),
    ([-_MAX, -_MAX / 2, 0.0, _MAX], _BASIC),
    ([v * (_MAX * 0.25) for v in _BASIC], _BASIC),
    ([v * _TINY for v in _BASIC], _BASIC),
    ([1e20 + v * math.ulp(1e20) for v in _BASIC], _BASIC),
])
def test_projection_preserves_proportions(mark, values, reference):
    actual = _figure(mark, values)
    expected = _figure(mark, reference)
    for layer in actual.spec.layers:
        if mark == "box":
            boxes = actual._screen_geometry(layer).boxes
            reference_boxes = expected._screen_geometry(layer).boxes
            assert len(boxes) == len(reference_boxes) == 2
            for box, other in zip(boxes, reference_boxes):
                assert box == pytest.approx(other, abs=1e-9)
            continue
        points = actual._screen_geometry(layer).points
        control = expected._screen_geometry(layer).points
        assert len(points) == len(control) > 0
        for point, (x, y) in zip(points, control):
            assert point == pytest.approx((x, y), abs=1e-9)
            assert actual.hit_test(x, y) == pytest.approx(expected.hit_test(x, y), abs=1e-9)
    assert actual.to_svg() == expected.to_svg()
