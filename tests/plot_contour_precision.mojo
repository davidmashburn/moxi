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
        var previous_red = Float32(0)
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
            # On a unit ramp the midpoint between the two drawn x bounds
            # determines the color, even when the eight widths are unequal.
            var midpoint = (Float64(p.x)+Float64(p.x2))/2
            test_check(abs(Float64(p.color.red)-(0.18+0.80*midpoint)) < 1e-6)
            test_check(p.color.red > previous_red)
            previous_red = p.color.red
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


def check_embedded(base: Float64, mirror: Bool, odd: Bool) raises:
    # All nine global boundaries are distinct. At the local minimum the
    # rounded mean selects two diagonals for even lows and two points for odd.
    var low = 3 if odd else 2
    var a = low+1 if mirror else low
    var b = low if mirror else low+1
    var offsets: List[Int] = [a,b,0,b,a,8]
    var data = PlotDataTable()
    _ = data.add_float64_column("z")
    for i in range(6):
        _ = data.append_with_key(200+7*i,Float32(i%3),Float32(i//3))
        _ = data.set_float64_field("z",i,base+Float64(offsets[i])/8)
    for mark in [PLOT_CONTOUR,PLOT_CONTOURF]:
        var spec = spec_for(mark)
        test_check(spec.validate_data(data))
        var view = PlotView(spec,data,Rect(0,0,640,480))
        ref series = view.runtime.plot.series[0]
        var line = mark == PLOT_CONTOUR
        var expected = String("level:" if line else "band:",low)
        var lower = base+Float64(low)/8
        var label = String("z = ",lower) if line else String("z in [",lower,", ",lower+0.125,")")
        var count = 0
        for p in series.points:
            if p.row_key != 200:
                continue
            test_check(p.part == expected and p.text == label)
            test_check(p.source_keys_text() == "200,207,228,221")
            if line:
                var x = Float32(1 if mirror else 0)
                if count == 1:
                    x = 1-x
                test_check(p.x == x and p.y == Float32(count))
                test_check(p.x2 == 1-x and p.y2 == 1-Float32(count))
            count += 1
        test_check(count == ((0 if line else 1) if odd else 2))
        if count > 0:
            var snapshot = view.runtime.plot.accessibility()
            test_check(snapshot.node_for_id(10001).value.startswith(String("points=",series.count(),"; ",label)))
            for i in range(4):
                test_check(snapshot.node_for_id(500000+i).label == label)
        var center = view.runtime.plot.screen_point(PlotPoint(0.5,0.5))
        var hit = view.runtime.hit_test(center,1)
        if odd and line:
            test_check(not hit.found())
        else:
            test_check(hit.found() and hit.row_key == 200)
            test_check(view.runtime.plot.series[0].points[hit.point_index].part == expected)


def check_endpoint_order(base: Float64) raises:
    # The exact mean exceeds level 4, but this is a single crossing pair.
    var data = grid(base,1)
    _ = data.set_float64_field("z",2,base+0.125)
    var spec = spec_for(PLOT_CONTOUR)
    var s = _b_series(spec.layers[0],data,1,640,480)
    test_check(s.count() == 7)
    ref p = s.points[3]
    test_check(p.part == "level:4" and p.x == 0.5 and p.y == 0)
    test_check(abs(p.x2-Float32(3)/7) < 1e-6 and p.y2 == 1)


def check_saddle(base: Float64, step: Float64, mirror: Bool, tie: Bool) raises:
    print("saddle",base,step,"mirror",mirror,"tie",tie)
    var data = grid(base,8*step)
    var corner = 0 if tie else 1
    var z: List[Int] = [0,8,8,corner]
    for i in range(4):
        var j = i ^ 1 if mirror else i
        _ = data.set_float64_field("z",i,base+Float64(z[j])*step)
    var lines = spec_for(PLOT_CONTOUR)
    test_check(lines.validate_data(data))
    var segments = _b_series(lines.layers[0],data,1,640,480)
    var left = 0
    var right = 0
    for p in segments.points:
        test_check(p.row_key == 200 and p.source_keys_text() == "200,207,221,214")
        if p.part != "level:4":
            continue
        # A walk around a bottom-right high on a tie goes bottom to
        # right. A reflected cell swaps which pair starts on the bottom.
        if mirror != tie:
            test_check((p.y == 0 and p.x2 == 1) or (p.y == 1 and p.x2 == 0))
        else:
            test_check((p.x == 1 and p.y2 == 1) or (p.x == 0 and p.y2 == 0))
        # Undo the reflection and start each segment at its vertical edge.
        var x = 1-p.x if mirror else p.x
        var x2 = 1-p.x2 if mirror else p.x2
        var y = p.y
        var y2 = p.y2
        if x != 0 and x != 1:
            x, x2 = x2, x
            y, y2 = y2, y
        if x == 0:
            left += 1
            test_check(y == 0.5 and x2 == 0.5 and y2 == Float32(1 if tie else 0))
        else:
            right += 1
            var crossing = Float32(0.5) if tie else Float32(4)/7
            test_check(x == 1 and abs(y-crossing) < 1e-6 and abs(x2-crossing) < 1e-6)
            test_check(y2 == Float32(0 if tie else 1))
    test_check(left == 1 and right == 1)

    var fill = spec_for(PLOT_CONTOURF)
    test_check(fill.validate_data(data))
    var view = PlotView(fill,data,Rect(0,0,640,480))
    var center = view.runtime.plot.screen_point(PlotPoint(0.5,0.5))
    var hit = view.runtime.hit_test(center,1)
    test_check(hit.found() and hit.row_key == 200)
    ref bands = view.runtime.plot.series[0]
    test_check(bands.points[hit.point_index].part == ("band:3" if tie else "band:4"))
    var total = Float64(0)
    var upper = Float64(0)
    var middle = Float64(0)
    for p in bands.points:
        test_check(p.row_key == 200 and p.source_keys_text() == "200,207,221,214")
        var twice_area = Float64(0)
        for i in range(len(p.vertices)):
            var a = p.vertices[i]
            var b = p.vertices[(i+1)%len(p.vertices)]
            twice_area += Float64(a.x)*Float64(b.y)-Float64(a.y)*Float64(b.x)
        var area = abs(twice_area)/2
        total += area
        if p.part >= "band:4":
            upper += area
        if p.part == "band:4":
            middle += area
    # At level 4 the isolated corners are two high triangles on an exact
    # tie, otherwise two low triangles. Level 5 also tests the second cut.
    test_check(abs(total-1) < 1e-6)
    test_check(abs(upper-(Float64(1)/4 if tie else Float64(307)/392)) < 1e-6)
    test_check(abs(middle-(Float64(7)/64 if tie else Float64(61)/98)) < 1e-6)


def main() raises:
    var offset = Float64(562949953421312)  # 2^49, spacing 1/8
    for mirror in [False,True]:
        check_embedded(offset,mirror,False)
        check_embedded(offset,mirror,True)
        for tie in [False,True]:
            check_saddle(0,1,mirror,tie)
            check_saddle(offset,0.125,mirror,tie)
            check_saddle(-offset-1,0.125,mirror,tie)
    check_ramp("eight-ulp",offset,1)
    check_ramp("negative-eight-ulp",-offset-1,1)
    check_ramp("uneven-ten-ulp",offset,1.25)
    check_ramp("eight-subnormal-steps",0,4e-323)
    check_endpoint_order(offset)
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
