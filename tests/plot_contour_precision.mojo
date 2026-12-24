"""Native typed-scalar precision, affine geometry, labels and atomic updates."""
from std.math import isfinite
from moxi import Rect, Color, test_check, CanvasSceneRenderer
from moxi_plot.plot_data import PlotDataTable, COLUMN_INT64, COLUMN_TIMESTAMP, COLUMN_DURATION
from moxi_plot.plot_wave_b import _b_series
from moxi_plot.plot_marks import PLOT_CONTOUR, PLOT_CONTOURF
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_view import PlotView
from moxi_plot.plot_point import PlotPoint


def grid(base: Float64, step: Float64, wide: Bool=True) raises -> PlotDataTable:
    var data=PlotDataTable()
    if wide: _=data.add_float64_column("z")
    else: _=data.add_float_column("z")
    for i in range(4):
        _=data.append_with_key(200+7*i,Float32(i%2),Float32(i//2))
        if wide: _=data.set_float64_field("z",i,base+step*Float64(i%2))
        else: _=data.set_float_field("z",i,Float32(base+step*Float64(i%2)))
    return data^


def spec_for(mark: Int) -> PlotSpec:
    var spec=PlotSpec()
    _=spec.add_catalog_mark(mark,"grid","x","y",y2_field="z")
    spec.layers[0].layout_version=PlotLayoutVersion.SPECIALIZED
    return spec^


def check_ramp(name: String, base: Float64, step: Float64, wide: Bool=True) raises:
    var data=grid(base,step,wide)
    var low=base if wide else Float64(Float32(base))
    var high=base+step if wide else Float64(Float32(base+step))
    for mark in [PLOT_CONTOUR,PLOT_CONTOURF]:
        var spec=spec_for(mark)
        test_check(spec.validate_data(data))
        var s=_b_series(spec.layers[0],data,1,640,480)
        var count=7 if mark==PLOT_CONTOUR else 8
        print("ramp|",name,"|mark|",mark,"|count|",s.count())
        test_check(s.count()==count)
        var semantics=String("points=",count)
        for i in range(count):
            var p=s.points[i]
            var k=i+1 if mark==PLOT_CONTOUR else i
            var a=low+(high-low)*Float64(k)/8
            var b=low+(high-low)*Float64(k+1)/8
            var expected=String("z = ",a) if mark==PLOT_CONTOUR else String("z in [",a,", ",b,"]" if k==7 else ")")
            test_check(p.text==expected)
            test_check(p.part==String("level:" if mark==PLOT_CONTOUR else "band:",k))
            test_check(p.row_key==200 and p.source_keys_text()=="200,207,221,214")
            test_check(p.tooltip.find(expected)>=0)
            test_check(isfinite(p.x) and isfinite(p.x2))
            # Independent affine-field oracle: z=low+(high-low)*x.
            test_check(abs(Float64(p.x)-(a-low)/(high-low))<1e-6)
            var right=a if mark==PLOT_CONTOUR else b
            test_check(abs(Float64(p.x2)-(right-low)/(high-low))<1e-6)
            test_check(min(p.y,p.y2)==0 and max(p.y,p.y2)==1)
            semantics+=String("; ",expected)
        var view=PlotView(spec,data,Rect(0,0,640,480))
        test_check(view.runtime.plot.accessibility().node_for_id(10001).value==semantics)
        var canvas=CanvasSceneRenderer(640,480,Color(1,1,1,1))
        canvas.render_scene(view.build_scene())
        test_check(canvas.error_count()==0)
        # Different versions are required for a meaningful replacement check.
        _=data.set_float64_field("z",0,base) if wide else data.set_float_field("z",0,Float32(base))
        test_check(view.replace_data(data))
        test_check(view.runtime.plot.series[0].count()==count)


def check_rejected(name: String, data: PlotDataTable) raises:
    for mark in [PLOT_CONTOUR,PLOT_CONTOURF]:
        var spec=spec_for(mark)
        test_check(not spec.validate_data(data))
        var good=grid(-2,4)
        var view=PlotView(spec,good,Rect(0,0,640,480))
        var before=view.data_table_csv()
        var revision=view.runtime.plot.revision
        test_check(not view.replace_data(data))
        test_check(not view.request_data(data))
        test_check(view.data_table_csv()==before)
        test_check(view.runtime.plot.revision==revision)
        test_check(view.runtime.plot.series[0].count()==(7 if mark==PLOT_CONTOUR else 8))
        print("rejected|",name,"|mark|",mark,"|old_plot_preserved|true")


def check_maximum_plateau(high: Float64) raises:
    var data = PlotDataTable()
    _ = data.add_float64_column("z")
    for i in range(6):
        _ = data.append_with_key(200+7*i, Float32(i%3), Float32(i//3))
        _ = data.set_float64_field("z", i, Float64(-1e15) if i%3 == 0 else high)
    var spec = spec_for(PLOT_CONTOURF)
    test_check(spec.validate_data(data))
    var view = PlotView(spec, data, Rect(0,0,640,480))
    ref series = view.runtime.plot.series[0]
    test_check(series.count() == 9)
    ref plateau = series.points[8]
    test_check(plateau.part == "band:7" and plateau.source_keys_text() == "207,214,235,228")
    test_check(plateau.text.endswith(String(", ", high, "]")))
    var center = view.runtime.plot.screen_point(PlotPoint(1.5,0.5))
    var hit = view.runtime.hit_test(center,1)
    test_check(hit.found() and hit.row_key == 207)


def check_integer_grid_limits() raises:
    for kind in [COLUMN_INT64, COLUMN_TIMESTAMP, COLUMN_DURATION]:
        for sign in [-1, 1]:
            var data = PlotDataTable()
            test_check(data.add_column("z",kind))
            var limit = Int64(sign) * 1000000000000000
            for i in range(4):
                _ = data.append_with_key(200+7*i,Float32(i%2),Float32(i//2))
                test_check(data.set_int_field("z",i,0))
            test_check(data.set_int_field("z",0,limit+Int64(sign)))
            check_rejected("integer-outside",data)
            for i in range(4):
                test_check(data.set_int_field("z",i,limit if i%2 == 0 else limit-Int64(sign)*8))
            for mark in [PLOT_CONTOUR,PLOT_CONTOURF]:
                var spec = spec_for(mark)
                test_check(spec.validate_data(data))
                # A range of eight at the cap must not collapse to a flat grid.
                var view = PlotView(spec,data,Rect(0,0,640,480))
                test_check(view.runtime.plot.series[0].count()==(7 if mark==PLOT_CONTOUR else 8))


def main() raises:
    check_integer_grid_limits()
    check_maximum_plateau(0.01)
    check_maximum_plateau(0.1)
    for sign in [-1, 1]:
        var outside = grid(-2,4)
        _ = outside.set_float64_field("z",0,Float64(sign)*(Float64(1e15)+0.125))
        check_rejected("one-ulp-outside",outside)
    check_ramp("ordinary-f32",-2,4,False)
    check_ramp("ordinary-f64",-2,4)
    check_ramp("decimal-f64",0.1,0.2)
    check_ramp("near-zero",0,2e-50)
    check_ramp("near-one",1,2e-6)
    check_ramp("near-million",1e6,2e-6)
    check_ramp("negative-million",-1e6,2e-6)
    check_ramp("f32-neighbor",1e6,0.0625,False)
    var constant=grid(1e6,0)
    for mark in [PLOT_CONTOUR,PLOT_CONTOURF]:
        var spec=spec_for(mark)
        test_check(spec.validate_data(constant))
        var s=_b_series(spec.layers[0],constant,1,640,480)
        test_check(s.count()==0)
    var adjacent=grid(1e6,1.1641532182693481e-10)
    _=adjacent.set_float64_field("z",0,1e6)
    check_rejected("adjacent-f64",adjacent)
    var missing=grid(-2,4)
    _=missing.set_float64_field("z",0,-2,False)
    check_rejected("null",missing)
    var infinity=grid(-2,4)
    var zero=Float64(0)
    _=infinity.set_float64_field("z",0,Float64(1)/zero)
    check_rejected("infinity",infinity)
    var nan=grid(-2,4)
    _=nan.set_float64_field("z",0,zero/zero)
    check_rejected("nan",nan)
    var excessive=grid(-2,4)
    _=excessive.set_float64_field("z",0,1e20)
    check_rejected("existing-magnitude-limit",excessive)
    var duplicate=grid(-2,4)
    _=duplicate.set_float_field("x",1,0)
    check_rejected("duplicate-grid-position",duplicate)
    print("PASS native grid precision")
