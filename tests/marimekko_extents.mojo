"""Specialized Marimekko cells retain pixel extents and skip collapsed hits."""
from moxi import Rect, test_check, SCENE_RECT
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_spec import plot_spec_from_json,plot_from_spec

def check_cells(
    data: PlotDataTable, expected_keys: List[Int],
    collapsed_height: Int = -1, zoomed_out: Bool = False,
):
    var document = String("{\"version\":1,\"title\":\"Wave C: marimekko\",\"composition\":\"layer\",\"facet\":{\"row\":\"\",\"column\":\"\"},\"shared_scales\":{\"x\":true,\"y\":true},\"layers\":[{\"id\":1,\"mark\":\"marimekko\",\"label\":\"marimekko\",\"x\":\"category\",\"y\":\"north\",\"x2\":\"\",\"y2\":\"\",\"color_field\":\"\",\"fill_field\":\"\",\"stroke_field\":\"\",\"size_field\":\"\",\"opacity_field\":\"\",\"text_field\":\"\",\"stat_low_field\":\"\",\"stat_high_field\":\"\",\"median_field\":\"\",\"line_width\":2.0,\"size\":6.0,\"opacity\":1.0,\"tooltip\":\"\",\"color\":[0.25,0.75,1.0,1.0],\"layout_version\":1,\"series_fields\":[\"north\",\"south\"],\"range_fields\":[],\"error_fields\":[],\"total_field\":\"\",\"horizontal\":false,\"percent\":false,\"triangles\":[],\"levels\":[]}],\"encodings\":[{\"layer\":1,\"channel\":\"x\",\"field\":\"category\",\"type\":\"quantitative\",\"literal\":\"\",\"has_literal\":false},{\"layer\":1,\"channel\":\"y\",\"field\":\"north\",\"type\":\"quantitative\",\"literal\":\"\",\"has_literal\":false}],\"transforms\":[],\"scales\":[],\"interactions\":[{\"kind\":\"hover\",\"x_only\":false,\"y_only\":false,\"crosshair\":true,\"tooltip\":true,\"additive\":false},{\"kind\":\"click_select\",\"x_only\":false,\"y_only\":false,\"crosshair\":false,\"tooltip\":false,\"additive\":true},{\"kind\":\"keyboard\",\"x_only\":false,\"y_only\":false,\"crosshair\":false,\"tooltip\":false,\"additive\":false}],\"annotations\":[]}")
    var spec = plot_spec_from_json(document)
    test_check(spec.validate_data(data))
    var plot = plot_from_spec(spec,data,Rect(0,0,640,480))
    plot.set_legend_visible(False)
    if zoomed_out:
        plot.set_y_domain(0, 100)
    var scene = plot.build_scene()
    test_check(plot.series[0].count() == len(expected_keys))
    for i in range(plot.series[0].count()):
        var p = plot.series[0].points[i]
        test_check(p.row_key == expected_keys[i])
        var a = plot.screen_point(p)
        var q = p
        q.x = p.x2
        q.y = p.y2
        var b = plot.screen_point(q)
        var width = abs(b.x-a.x)
        var height = abs(b.y-a.y)
        if i == collapsed_height:
            test_check(height == 0 and p.y2 > p.y)
        var rendered = False
        for command in scene.commands:
            if command.kind==SCENE_RECT and command.id==500000+i:
                rendered = True
                test_check(width>0 and height>0)
                test_check(abs(command.bounds.width-width)<1e-7)
                test_check(abs(command.bounds.height-height)<1e-7)
        if width==0 or height==0:
            test_check(not rendered)
            q.x = (p.x+p.x2)/2
            q.y = (p.y+p.y2)/2
            for tolerance in [0,6]:
                var hit = plot.hit_test(plot.screen_point(q),Float32(tolerance))
                test_check(not hit.found() or hit.point_index != i)
        else:
            test_check(rendered)
            q.x = (p.x+p.x2)/2
            q.y = (p.y+p.y2)/2
            var inside = plot.hit_test(plot.screen_point(q), 0)
            test_check(inside.found() and inside.row_key == p.row_key)

def table() -> PlotDataTable:
    var data = PlotDataTable()
    _ = data.add_string_column("category")
    _ = data.add_float64_column("north")
    _ = data.add_float64_column("south")
    return data^

def regression_0():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,6)
    _ = data.set_float64_field("south",0,2)
    _ = data.append_with_key(107,0,0)
    _ = data.set_string_field("category",1,"B")
    _ = data.set_float64_field("north",1,2)
    _ = data.set_float64_field("south",1,4)
    _ = data.append_with_key(114,0,0)
    _ = data.set_string_field("category",2,"C")
    _ = data.set_float64_field("north",2,3)
    _ = data.set_float64_field("south",2,1)
    check_cells(data, [100, 100, 107, 107, 114, 114])

def regression_1():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"bulk")
    _ = data.set_float64_field("north",0,100000.0)
    _ = data.set_float64_field("south",0,0.0)
    _ = data.append_with_key(107,0,0)
    _ = data.set_string_field("category",1,"empty")
    _ = data.set_float64_field("north",1,0.0)
    _ = data.set_float64_field("south",1,0.0)
    _ = data.append_with_key(114,0,0)
    _ = data.set_string_field("category",2,"thin")
    _ = data.set_float64_field("north",2,0.0)
    _ = data.set_float64_field("south",2,1.0)
    check_cells(data, [100, 114])

def regression_2():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,1.0)
    _ = data.set_float64_field("south",0,100000.0)
    check_cells(data, [100, 100])

def regression_3():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"one")
    _ = data.set_float64_field("north",0,1.0)
    _ = data.set_float64_field("south",0,0.0)
    _ = data.append_with_key(107,0,0)
    _ = data.set_string_field("category",1,"two")
    _ = data.set_float64_field("north",1,4.0)
    _ = data.set_float64_field("south",1,0.0)
    _ = data.append_with_key(114,0,0)
    _ = data.set_string_field("category",2,"three")
    _ = data.set_float64_field("north",2,1.0)
    _ = data.set_float64_field("south",2,0.0)
    _ = data.append_with_key(121,0,0)
    _ = data.set_string_field("category",3,"thin")
    _ = data.set_float64_field("north",3,0.0)
    _ = data.set_float64_field("south",3,1e-20)
    check_cells(data, [100, 107, 114, 121])

def regression_4():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,1.0)
    _ = data.set_float64_field("south",0,0.0)
    _ = data.append_with_key(107,0,0)
    _ = data.set_string_field("category",1,"B")
    _ = data.set_float64_field("north",1,0.0)
    _ = data.set_float64_field("south",1,1.0)
    check_cells(data, [100, 107])

def regression_5():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"bulk")
    _ = data.set_float64_field("north",0,100000.0)
    _ = data.set_float64_field("south",0,0.0)
    _ = data.append_with_key(107,0,0)
    _ = data.set_string_field("category",1,"thin")
    _ = data.set_float64_field("north",1,0.0)
    _ = data.set_float64_field("south",1,1.0)
    _ = data.append_with_key(114,0,0)
    _ = data.set_string_field("category",2,"bulk2")
    _ = data.set_float64_field("north",2,100000.0)
    _ = data.set_float64_field("south",2,0.0)
    check_cells(data, [100, 107, 114])

def regression_6():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,100000.0)
    _ = data.set_float64_field("south",0,1.0)
    check_cells(data, [100, 100])

def collapsed_first_share():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,1e-20)
    _ = data.set_float64_field("south",0,1.0)
    # Both cells exist, but only the second has a representable height on screen.
    check_cells(data, [100, 100], 0)

def collapsed_last_share():
    var data = table()
    _ = data.append_with_key(100,0,0)
    _ = data.set_string_field("category",0,"A")
    _ = data.set_float64_field("north",0,1.0)
    _ = data.set_float64_field("south",0,1e-7)
    # The last share still exists in data space. Zooming out leaves only
    # the first share visible, even at the edge shared with the second.
    check_cells(data, [100, 100], 1, True)

def main():
    collapsed_last_share()
    regression_0()
    regression_1()
    regression_2()
    regression_3()
    regression_4()
    regression_5()
    regression_6()
    collapsed_first_share()
    print("marimekko-extents-passed")
