"""Run with pixi run mojo run -I src tests/plot_tricontour.mojo."""
from moxi import Color, test_check
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_layout_c import _c_layout
from moxi_plot.plot_marks import PLOT_TRICONTOUR
from moxi_plot.plot_spec_types import PlotLayer


def main() raises:
    var data = PlotDataTable()
    var x: List[Float32] = [0.1, 1, 3]
    var y: List[Float32] = [0.1, 0, 3]
    _ = data.add_float_column("x")
    _ = data.add_float_column("y")
    _ = data.add_float_column("z")
    for i in range(3):
        _ = data.append_with_key(100 + 7*i, 0, 0)
        _ = data.set_float_field("x", i, x[i])
        _ = data.set_float_field("y", i, y[i])
        _ = data.set_float_field("z", i, Float32(0) if i == 0 else Float32(2))

    var layer = PlotLayer(1, PLOT_TRICONTOUR, "mesh", "x", "y", Color(0, 0, 0, 1))
    layer.series_fields_json = '["z"]'
    layer.triangles_json = "[[2,0,1]]"
    layer.levels_json = "[0,0.000001,2]"
    # A point at the minimum must disappear, but the tiny segment above it stays.
    var mesh = _c_layout(layer, data, 1)
    test_check(mesh.count() == 1)
    var p = mesh.points[0]
    test_check(p.row_key == 114 and p.source_keys == [114, 100, 107])
    test_check(p.x > x[0] and p.x2 > x[0] and p.x != p.x2)

    # A crossing through a vertex uses that vertex's exact stored coordinates.
    _ = data.set_float_field("z", 1, -2)
    layer.levels_json = "[0]"
    mesh = _c_layout(layer, data, 1)
    test_check(mesh.count() == 1)
    p = mesh.points[0]
    test_check(
        (p.x == x[0] and p.y == y[0] and p.x2 == 2 and p.y2 == 1.5)
        or (p.x2 == x[0] and p.y2 == y[0] and p.x == 2 and p.y == 1.5)
    )

    # Finite Float32 samples can have an infinite difference. On the unit
    # triangle the zero contour is vertical in either winding.
    for i in range(3):
        _ = data.set_float_field("x", i, Float32(1) if i == 1 else Float32(0))
        _ = data.set_float_field("y", i, Float32(1) if i == 2 else Float32(0))
        _ = data.set_float_field("z", i, Float32(2e38) if i == 1 else Float32(-2e38))
    for triangle in ["[[0,1,2]]", "[[2,1,0]]"]:
        layer.triangles_json = triangle
        mesh = _c_layout(layer, data, 1)
        test_check(mesh.count() == 1)
        p = mesh.points[0]
        test_check(p.x == 0.5 and p.x2 == 0.5)
        test_check(min(p.y, p.y2) == 0 and max(p.y, p.y2) == 0.5)
        var keys: List[Int] = [100, 107, 114] if triangle == "[[0,1,2]]" else [114, 107, 100]
        test_check(p.row_key == keys[0] and p.source_keys == keys)

    # The numerator can overflow too. With z = -3e38 + 5e38*x,
    # level 1e38 crosses at x = 0.8 (allow for Float32 level parsing).
    _ = data.set_float_field("z", 0, -3e38)
    _ = data.set_float_field("z", 2, -3e38)
    layer.levels_json = "[1e38]"
    mesh = _c_layout(layer, data, 1)
    test_check(mesh.count() == 1)
    p = mesh.points[0]
    test_check(abs(p.x - 0.8) < 1e-6 and abs(p.x2 - 0.8) < 1e-6)
    test_check(min(p.y, p.y2) == 0 and abs(max(p.y, p.y2) - 0.2) < 1e-6)
