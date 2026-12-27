"""Run with pixi run mojo run -I src tests/plot_tricontour.mojo."""
from moxi import Color, test_check, Rect, CanvasSceneRenderer
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_layout_c import _c_layout, _c_orient, _c_mesh
from moxi_plot.plot_marks import PLOT_TRICONTOUR
from moxi_plot.plot_spec_types import PlotLayer, PlotLayoutVersion
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_view import PlotView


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

    check_triangle_precision()


def check_triangle_precision() raises:
    # Use stored Float32 vertices as inputs to an independent Float64 oracle.
    # Midpoints are exact in Float64, then rounded once to the public type.
    var scales: List[Float32] = [1e-24, 1e-20, 1, 1e20]
    for scale in scales:
        for shifted in [False, True]:
            var tx = 8*scale if shifted else Float32(0)
            var ty = -4*scale if shifted else Float32(0)
            var data = PlotDataTable()
            _ = data.add_float_column("x")
            _ = data.add_float_column("y")
            _ = data.add_float_column("z")
            for i in range(3):
                _ = data.append_with_key(100+7*i, 0, 0)
                _ = data.set_float_field("x", i, tx+(scale if i==1 else Float32(0)))
                _ = data.set_float_field("y", i, ty+(scale if i==2 else Float32(0)))
                _ = data.set_float_field("z", i, Float32(1) if i==1 else Float32(-1))
            var x: List[Float32] = [data.float_field_at("x",0), data.float_field_at("x",1), data.float_field_at("x",2)]
            var y: List[Float32] = [data.float_field_at("y",0), data.float_field_at("y",1), data.float_field_at("y",2)]
            test_check(x[0]!=x[1] and y[0]!=y[2])
            test_check(_c_orient(x,y,0,1,2)>0 and _c_orient(x,y,2,1,0)<0)
            var rx = Float32((Float64(x[0])+Float64(x[1]))/2)
            var ry = Float32((Float64(y[1])+Float64(y[2]))/2)
            for winding in ["[[0,1,2]]", "[[2,1,0]]"]:
                var layer = PlotLayer(1,PLOT_TRICONTOUR,"mesh","x","y",Color(0,0,0,1))
                layer.series_fields_json = '["z"]'
                layer.triangles_json = winding
                layer.levels_json = "[0]"
                var mesh = _c_layout(layer,data,1)
                test_check(mesh.count()==1)
                var p = mesh.points[0]
                test_check(p.x==rx and p.x2==rx and min(p.y,p.y2)==y[0] and max(p.y,p.y2)==ry)
                var keys: List[Int] = [100,107,114] if winding=="[[0,1,2]]" else [114,107,100]
                test_check(p.row_key==keys[0] and p.source_keys==keys and p.part=="triangle:0:level:0.0")
                # Exercise the consuming plot transform and an offscreen renderer.
                var spec = PlotSpec()
                _ = spec.add_catalog_mark(PLOT_TRICONTOUR,"mesh","x","y")
                spec.layers[0] = layer
                spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
                test_check(spec.validate_data(data))
                var view = PlotView(spec,data,Rect(0,0,640,480))
                test_check(view.runtime.plot.series[0].count()==1)
                var screen = view.runtime.plot.screen_point(p)
                var area = view.runtime.plot.plot_area
                test_check(abs(screen.x-(area.x+area.width/2))<0.01)
                var renderer = CanvasSceneRenderer(640,480)
                renderer.render_scene(view.build_scene())
                test_check(renderer.error_count()==0)
                var before = view.data_table_csv()
                var revision = view.runtime.plot.revision
                var valid = data.clone()
                # A true zero-area mesh retains distinct vertices and both axes.
                _ = data.set_float_field("x",2,tx+2*scale)
                for i in range(3):
                    _ = data.set_float_field("y",i,data.float_field_at("x",i))
                test_check(not view.replace_data(data) and not view.request_data(data))
                test_check(view.data_table_csv()==before and view.runtime.plot.revision==revision)
                test_check(not view.request_spec(spec, data))
                test_check(not view.reactive_dirty())
                view.replace_spec(spec, data)
                test_check(view.data_table_csv() == before and view.runtime.plot.revision == revision)
                # A view can start with an empty series from an invalid mesh.
                # Replaying that mesh must leave its queued repair intact.
                var broken = PlotView(spec, data, Rect(0, 0, 640, 480))
                test_check(broken.request_data(valid))
                test_check(not broken.replace_data(data.clone()))
                test_check(broken.reactive_dirty() and broken.pending_data_valid)
                test_check(broken.rebuild_if_dirty())
                test_check(broken.data_table_csv() == before)
                test_check(broken.runtime.plot.series[0].count() == 1)
                # A rejected proposal must also leave an accepted update queued.
                var queued = spec.clone()
                queued.title = "Accepted mesh"
                test_check(view.request_spec(queued, valid))
                test_check(not view.request_spec(spec, data))
                view.replace_spec(spec, data)
                test_check(not view.request_data(data))
                test_check(view.rebuild_if_dirty())
                test_check(view.spec.title == "Accepted mesh")
                test_check(view.data_table_csv() == before and view.runtime.plot.series[0].count() == 1)
                revision = view.runtime.plot.revision
                # Restore the third vertex for the opposite winding.
                _ = data.set_float_field("x",2,tx)
                _ = data.set_float_field("y",0,ty)
                _ = data.set_float_field("y",1,ty)
                _ = data.set_float_field("y",2,ty+scale)
                # Finite vertices with an unrepresentable Float32 plot extent.
                _ = data.set_float_field("x",0,-3e38)
                _ = data.set_float_field("x",1,3e38)
                _ = data.set_float_field("x",2,-3e38)
                var overflow_rejected = False
                try:
                    var unsupported = _c_layout(layer,data,1)
                except e:
                    overflow_rejected = String(e)=="triangle coordinate range overflow"
                test_check(overflow_rejected)
                test_check(not view.replace_data(data) and not view.request_data(data))
                test_check(view.data_table_csv()==before and view.runtime.plot.revision==revision)
                test_check(not view.request_spec(spec, data))
                test_check(not view.reactive_dirty())
                view.replace_spec(spec, data)
                test_check(view.data_table_csv() == before and view.runtime.plot.revision == revision)
                _ = data.set_float_field("x",0,tx)
                _ = data.set_float_field("x",1,tx+scale)
                _ = data.set_float_field("x",2,tx)
        var mx: List[Float32] = [0,scale,0,scale]
        var my: List[Float32] = [0,0,scale,scale]
        var adjacent: List[Float32] = [0,1,2,2,1,3]
        _c_mesh(mx,my,adjacent)
        var duplicate: List[Float32] = [0,1,2,2,1,0]
        var rejected = False
        try: _c_mesh(mx,my,duplicate)
        except: rejected = True
        test_check(rejected)
