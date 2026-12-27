"""Wave B real Scene/Canvas, keyed interaction and atomic replacement harness."""
from std.memory import bitcast
from std.math import isfinite
from std.time import perf_counter
from moxi import Rect, Point, Color, Event, CLICK_KIND, KEY_DOWN_KIND, KEY_RIGHT, KEY_ENTER, KEY_ESCAPE, SCENE_TEXT, CanvasSceneRenderer, SvgSceneRenderer, test_check
from moxi.label_font import LABEL_FONT
from moxi_plot.plot_spec import plot_spec_from_json, plot_from_spec
from moxi_plot.plot_point import PlotPoint, PlotGlyphKind
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_view import PlotView
from moxi_plot.plot_marks import PLOT_POLAR, PLOT_POLAR_BAR, PLOT_NIGHTINGALE, PLOT_CONTOUR, PLOT_CONTOURF, PLOT_PIE, PLOT_DONUT, PLOT_RADIALBAR, PLOT_BEESWARM, PLOT_VIOLIN, PLOT_RIDGELINE, PLOT_GAUGE, PLOT_RADAR
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi.plot_selection import PlotSelection


def capture(mut view: PlotView, path: String) raises:
    var canvas = CanvasSceneRenderer(640,480,Color(1,1,1,1))
    canvas.render_scene(view.build_scene())
    test_check(canvas.error_count() == 0)
    canvas.write_png(path)


def check_gauge_value(value: Float64, expected: String, width: Int, height: Int) raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_GAUGE, "gauge", "x", "measurement")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var data = PlotDataTable()
    _ = data.add_float64_column("measurement")
    _ = data.append(0, 0)
    _ = data.set_float64_field("measurement", 0, value)
    var plot = plot_from_spec(spec, data, Rect(0, 0, Float32(width), Float32(height)))
    test_check(len(plot.series[0].points) == 5)
    var scene = plot.build_scene()
    var canvas = CanvasSceneRenderer(width, height, Color(1,1,1,1))
    canvas.render_scene(scene)
    test_check(canvas.error_count() == 0)
    var center = plot.screen_point(PlotPoint(0, 0))
    test_check(canvas.pixel(Int(center.x), Int(center.y)).blue > .8)
    var count = 0
    for command in scene.commands:
        if command.kind != SCENE_TEXT or not command.has_text_style or command.text_style.family != LABEL_FONT:
            continue
        count += 1
        test_check(command.text == expected)
        var box = command.bounds
        var pivot = plot.screen_point(PlotPoint(0, 0))
        test_check(abs(box.x + box.width / 2 - pivot.x) < .01)
        test_check(box.y > pivot.y + box.width / 2)
        test_check(box.y + box.height <= plot.plot_area.y + plot.plot_area.height)
        var ink = 0
        for y in range(Int(box.y), Int(box.y + box.height)):
            for x in range(Int(box.x), Int(box.x + box.width)):
                if canvas.pixel(x, y).red > .5:
                    ink += 1
        test_check(ink > 10)
    test_check(count == (0 if expected == "" else 1))


def check_radar_labels() raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_RADAR, "radar", "indicator", "y")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    spec.layers[0].series_fields_json = "[\"y\",\"other\"]"
    spec.title = "Indicators"
    var data = PlotDataTable()
    _ = data.add_string_column("indicator")
    _ = data.add_float_column("other")
    var names: List[String] = ["Speed", "Range", "Weight", "Price", "Power"]
    for i in range(len(names)):
        _ = data.append_with_key(50 + i, 0, Float32(i))
        _ = data.set_string_field("indicator", i, names[i])
        _ = data.set_float_field("other", i, Float32(i * 2))
    var view = PlotView(spec, data, Rect(0, 0, 640, 480))
    var selected = PlotSelection()
    _ = selected.add(52)
    view.runtime.set_linked_selection(selected)
    for bounds in [Rect(7, 11, 180, 150), Rect(0, 0, 110, 104), Rect(12, 15, 320, 480), Rect(0, 0, 640, 480)]:
        view.set_bounds(bounds)
        test_check(view.runtime.selection().contains(52))
        ref plot = view.runtime.plot
        test_check(len(plot.series[0].layout_labels) == len(names))
        var boxes = List[Rect]()
        var scene = plot.build_scene()
        for command in scene.commands:
            if command.kind != SCENE_TEXT or not command.has_text_style or command.text_style.family != LABEL_FONT:
                continue
            # Legend text now shares the portable font; this loop checks the
            # five spoke labels. Independent SVG checks cover legend entries.
            if command.id < 710000 or command.id >= 710000 + len(names):
                continue
            var box = command.bounds
            test_check(box.x >= bounds.x and box.x + box.width <= bounds.x + bounds.width)
            test_check(box.y >= plot.plot_area.y and box.y + box.height <= bounds.y + bounds.height - 24)
            for previous in boxes:
                var overlap = previous.intersection(box)
                test_check(overlap.width == 0 or overlap.height == 0)
            if bounds.width >= 180:
                test_check(command.text == names[len(boxes)])
            boxes.append(box)
        test_check(len(boxes) == len(names))


def check_radial_weights(mark: Int, first: Int, last: Int) raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(mark, "weights", "x", "weight")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var data = PlotDataTable()
    test_check(data.add_float64_column("weight"))
    for i in range(3):
        _ = data.append_with_key(91 - 17*i, Float32(i), 0)
        test_check(data.set_float64_field("weight", i, 0))
    var zeros = spec.clone()
    test_check(not zeros.validate_data(data))
    var least = bitcast[DType.float64](UInt64(1))
    var rounded = Float64(bitcast[DType.float32](UInt32(1))) * .625
    var original = String()
    # For 1:2 the scaled pair narrows to equal Float32 weights or two zeros.
    for unit in [Float64(1), rounded, least]:
        test_check(data.set_float64_field("weight", 0, Float64(first)*unit))
        test_check(data.set_float64_field("weight", 2, Float64(last)*unit))
        test_check(spec.validate_data(data))
        var view = PlotView(spec, data, Rect(0, 0, 640, 480))
        ref plot = view.runtime.plot
        var bar = mark == PLOT_RADIALBAR
        test_check(len(plot.series[0].points) == (5 if bar else 2))
        # At 150 degrees clockwise the second wedge owns the hit. On the
        # outer ring at 225 degrees only the decorative track is present.
        var probe = PlotPoint(-.59, -.59) if bar else PlotPoint(.375, -.64952)
        var hit = view.runtime.hit_test(plot.screen_point(probe), 0)
        if bar:
            test_check(not hit.found())
            test_check(view.runtime.hit_test(plot.screen_point(PlotPoint(-.17, 0)), 0).row_key == 57)
        else:
            test_check(hit.found() and hit.row_key == 57)
        var scene = view.build_scene()
        var centered = 0
        for command in scene.commands:
            if command.center_sample_fill:
                test_check(command.has_typed_path)
                centered += 1
        test_check(centered == (5 if bar else 0))
        var svg = SvgSceneRenderer(640, 480)
        svg.render_scene(scene)
        if unit == 1:
            original = svg.markup()
        else:
            test_check(svg.markup() == original)
    test_check(data.set_float64_field("weight", 0, 1))
    for invalid in [-least, Float64(1e15)+1]:
        var rejected = spec.clone()
        test_check(data.set_float64_field("weight", 1, invalid))
        test_check(not rejected.validate_data(data))


def check_radial_frame() raises:
    var data = PlotDataTable()
    _ = data.append_with_key(91, 0, 50)
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_GAUGE, "gauge")
    var bounds = Rect(12, 15, 640, 480)
    var standard = plot_from_spec(spec, data, bounds)
    test_check(standard.plot_area.height == 400)
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var view = PlotView(spec, data, bounds)
    # A half-scale needle is vertical. Check the shaft away from pivot and bands.
    var canvas = CanvasSceneRenderer(680, 520, Color(1, 1, 1, 1))
    canvas.render_scene(view.build_scene())
    var shaft = view.runtime.plot.screen_point(PlotPoint(0, .5))
    test_check(canvas.pixel(Int(shaft.x), Int(shaft.y)).blue > .8)
    test_check(view.runtime.plot.plot_area.height == 416)
    var selection = PlotSelection()
    _ = selection.add(91)
    view.runtime.set_linked_selection(selection)
    for size in [Rect(7, 13, 300, 480), Rect(12, 15, 800, 400), bounds]:
        view.set_bounds(size)
        ref plot = view.runtime.plot
        var center = plot.screen_point(PlotPoint(0, 0))
        test_check(abs(center.x - (size.x + size.width / 2 + 8)) < .01)
        test_check(abs(center.y - (size.y + size.height / 2 - 4)) < .01)
        var radius = min(size.width - 80, size.height - 64) * .45
        test_check(abs(plot.screen_point(PlotPoint(1, 0)).x - center.x - radius) < .01)
        test_check(abs(center.y - plot.screen_point(PlotPoint(0, 1)).y - radius) < .01)
        test_check(view.runtime.selection().contains(91))
        test_check(view.runtime.hit_test(Point(center.x, center.y - radius * .6), 1).row_key == 91)
    view.runtime.plot.set_x_domain(-2, 3)
    view.set_bounds(Rect(0, 0, 400, 300))
    test_check(view.runtime.plot.x_scale.data_min == -2 and view.runtime.plot.x_scale.data_max == 3)


def check_gauge_values() raises:
    check_radial_frame()
    check_gauge_value(67, "67.0", 180, 150)
    check_gauge_value(67, "", 110, 104)
    check_gauge_value(125.25, "125.3", 320, 240)
    check_gauge_value(-12.25, "-12.3", 320, 240)
    check_gauge_value(-.01, "0.0", 320, 240)
    check_gauge_value(16777217.25, "16777217.3", 640, 480)


def check_case(name: String, document: String, data: PlotDataTable, output: String) raises:
    var spec = plot_spec_from_json(document)
    test_check(spec.validate() and spec.validate_data(data))
    if spec.layers[0].mark == PLOT_GAUGE:
        check_gauge_values()
    elif spec.layers[0].mark == PLOT_RADAR:
        check_radar_labels()
    print("spec|",name,"|",spec.to_json())
    var view = PlotView(spec,data,Rect(0,0,640,480))
    var plot = plot_from_spec(spec,data,Rect(0,0,640,480))
    test_check(plot.series[0].has_layout_domain and plot.build_render_packet().fallback_required)
    var accessible = plot.accessibility()
    print("summary|",name,"|",accessible.nodes[1].value)
    var identities = List[Int]()
    for i in range(len(plot.series[0].points)):
        var p = plot.series[0].points[i]
        print("glyph|",name,"|",p.glyph.value,"|",p.row_key,"|",p.part,"|",p.x,"|",p.y,"|",p.x2,"|",p.y2)
        print("style|",name,"|",i,"|",p.color.red,"|",p.color.green,"|",p.color.blue,"|",p.color.alpha,"|",p.text)
        for vertex in p.vertices:
            if plot.series[0].kind == PLOT_RIDGELINE:
                test_check(vertex.y >= plot.series[0].layout_y_min and vertex.y <= plot.series[0].layout_y_max)
            print("vertex|",name,"|",i,"|",vertex.x,"|",vertex.y)
        for key in p.source_keys:
            print("source|",name,"|",i,"|",key)
            var present = False
            for previous in identities:
                present = present or previous == key
            if not present:
                identities.append(key)
    test_check(len(identities) > 0)
    capture(view,output+"/"+name+"-canvas.png")
    var svg = SvgSceneRenderer(640,480)
    svg.render_scene(view.build_scene())
    with open(output+"/"+name+"-scene.svg","w") as f:
        f.write(svg.markup())
    # Find an actual hit on emitted geometry; overlapping shapes choose the last
    # nearest glyph. Assert source membership, never infer a hit from its bounds.
    var hit_position = Point(-100,-100)
    var found = False
    for p in plot.series[0].points:
        if not p.interactive or found:
            continue
        var candidate = PlotPoint((p.x+p.x2)*.5,(p.y+p.y2)*.5)
        if p.glyph.value == PlotGlyphKind.POLYGON.value and len(p.vertices) > 0:
            candidate.x = p.vertices[0].x
            candidate.y = p.vertices[0].y
        var screen = plot.screen_point(candidate)
        var hit = view.runtime.hit_test(screen,1)
        if hit.found():
            hit_position = screen
            found = True
    test_check(found)
    var hit = view.runtime.hit_test(hit_position,1)
    var ink_spec = plot_spec_from_json(document)
    ink_spec.layers[0].color = Color(1, 1, 1, 0)
    test_check(ink_spec.validate() and ink_spec.validate_data(data))
    var ink_view = PlotView(ink_spec,data,Rect(0,0,640,480))
    var ink_hit = ink_view.runtime.hit_test(hit_position,1)
    if spec.layers[0].mark == PLOT_GAUGE:
        # The dark dial draws the transparent accent. The light dial chooses opaque ink.
        test_check(not ink_hit.found())
        ink_view.runtime.plot.background = Color(1, 1, 1, 1)
        test_check(ink_view.runtime.hit_test(hit_position,1).row_key == hit.row_key)
    elif (
        spec.layers[0].mark == PLOT_POLAR or spec.layers[0].mark == PLOT_BEESWARM
        or spec.layers[0].mark == PLOT_VIOLIN or spec.layers[0].mark == PLOT_RIDGELINE
    ):
        test_check(not ink_hit.found())
    else:
        test_check(ink_hit.found() and ink_hit.row_key == hit.row_key)
    var layer_id = view.runtime.plot.series[0].id
    var initial_opacity = view.runtime.plot.series[0].opacity
    test_check(view.runtime.plot.set_series_opacity(layer_id, 0))
    var hidden = view.runtime.hit_test(hit_position,1)
    test_check(view.runtime.plot.set_series_opacity(layer_id, 0.25))
    var translucent = view.runtime.hit_test(hit_position,1)
    test_check(not hidden.found())
    test_check(translucent.found() and translucent.row_key == hit.row_key)
    test_check(view.runtime.plot.set_series_opacity(layer_id, initial_opacity))
    var member = False
    for key in identities:
        member = member or key == hit.row_key
    test_check(member)
    if spec.layers[0].mark == PLOT_DONUT:
        test_check(not view.runtime.hit_test(plot.screen_point(PlotPoint(0,0)),1).found())
    var click = Event()
    click.kind = CLICK_KIND
    click.position = hit_position
    test_check(view.dispatch(click) and view.selected_count() == 1)
    print("selection|",name,"|",hit.row_key,"|",hit_position.x,"|",hit_position.y)
    test_check(view.accessibility().count() >= len(identities)+2)
    capture(view,output+"/"+name+"-selected.png")
    with open(output+"/"+name+"-table.csv","w") as f:
        f.write(view.data_table_csv())
    var changed = data.clone()
    var field = spec.layers[0].y_field
    if spec.layers[0].mark == PLOT_CONTOUR or spec.layers[0].mark == PLOT_CONTOURF:
        field = spec.layers[0].y2_field
    _ = changed.set_float_field(field,0,data.float_field_at(field,0)+1.5)
    test_check(view.replace_data(changed))
    test_check(view.selected_count() == 0)
    capture(view,output+"/"+name+"-updated.png")
    var invalid = data.clone()
    _ = invalid.set_float_field(field,0,Float32(1)/Float32(0))
    test_check(not view.replace_data(invalid))
    test_check(not view.request_data(invalid))
    test_check(not view.request_spec(spec,invalid))
    view.replace_spec(spec,invalid)
    capture(view,output+"/"+name+"-rejected.png")
    test_check(view.replace_data(data))
    capture(view,output+"/"+name+"-restored.png")
    var key = Event()
    key.kind = KEY_DOWN_KIND
    key.key = KEY_RIGHT
    for expected in identities:
        test_check(view.dispatch(key))
        test_check(view.runtime.hovered.row_key == expected)
    key.key = KEY_ENTER
    test_check(view.dispatch(key) and view.selected_count() == 1)
    var linked = view.runtime.selection()
    view.runtime.set_linked_selection(linked)
    test_check(view.selected_count() == 1)
    key.key = KEY_ESCAPE
    test_check(view.dispatch(key) and view.selected_count() == 0)
    view.set_bounds(Rect(0,0,800,400))
    test_check(view.runtime.plot.plot_area.width != plot.plot_area.width)
    for sample in range(30):
        var start = perf_counter()
        var next = plot_from_spec(spec,data,Rect(0,0,640,480))
        var scene = next.build_scene()
        print("benchmark|",name,"|",sample,"|",perf_counter()-start,"|",scene.count())


def check_resize_selection():
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_BEESWARM, "swarm")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var data = PlotDataTable()
    _ = data.append(0, 0)
    _ = data.append(0, 0.01)
    _ = data.append(0, 1)
    var view = PlotView(spec, data, Rect(0, 0, 640, 80))
    var selection = PlotSelection()
    _ = selection.add(data.key_at(0))
    view.runtime.set_linked_selection(selection)
    var old_index = view.runtime.selected.point_index
    view.runtime.hovered = view.runtime.selected
    view.runtime.dragging = True
    view.set_bounds(Rect(0, 0, 640, 480))
    test_check(view.runtime.selected.point_index != old_index)
    test_check(view.runtime.selected.row_key == data.key_at(0))
    test_check(len(view.runtime.selected_hits) == 1)
    test_check(view.runtime.plot.series[0].points[view.runtime.selected.point_index].row_key == data.key_at(0))
    test_check(view.runtime.plot.series[0].points[view.runtime.selected_hits[0].point_index].row_key == data.key_at(0))
    test_check(view.runtime.selection().contains(data.key_at(0)))
    test_check(not view.runtime.hovered.found() and not view.runtime.dragging)
    # The viewport and hidden series survive subsequent recompilation too.
    view.runtime.plot.set_x_domain(-2, 2)
    view.runtime.plot.set_y_domain(-1, 2)
    view.runtime.plot.series[0].visible = False
    view.set_bounds(Rect(0, 0, 800, 400))
    test_check(view.runtime.plot.x_scale.data_min == -2)
    test_check(view.runtime.plot.y_scale.data_max == 2)
    test_check(not view.runtime.plot.series[0].visible)
    test_check(len(view.runtime.selected_hits) == 0)
    test_check(view.runtime.selection().contains(data.key_at(0)))


def _check_grouped_density(mark: Int, origin: Float64) raises:
    # The distant constant group keeps the global sample step representable
    # even when the two interleaved groups collapse after Float32 conversion.
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(mark, "distribution", "group", "value")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    var data = PlotDataTable()
    _ = data.add_string_column("group")
    test_check(data.add_int_column("value"))
    for i in range(18):
        var group = "C" if i >= 16 else ("A" if i % 2 == 0 else "B")
        var value = Float64(300) if i >= 16 else Float64((i // 8) * 2 + (0 if i % 2 == 0 else 6))
        test_check(data.append_with_key(1700 + 37 * i, 0, 0))
        test_check(data.set_string_field("group", i, group))
        test_check(data.set_int_field("value", i, Int64(origin + 1000000 * value)))
    test_check(spec.validate_data(data))
    var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
    test_check(plot.x_scale.domain_is_valid() and plot.y_scale.domain_is_valid())
    ref series = plot.series[0]
    test_check(len(series.points) == 3)
    for g in range(3):
        ref point = series.points[g]
        var count = 2 if g == 2 else 8
        test_check(len(point.source_keys) == count)
        for i in range(count):
            var row = 16 + i if g == 2 else 2 * i + g
            test_check(point.source_keys[i] == 1700 + 37 * row)
        test_check(point.row_key == point.source_keys[0])
        test_check(len(point.vertices) == (60 if mark == PLOT_VIOLIN else 32))
        var low = Float64(1e30)
        var high = Float64(-1e30)
        for vertex in point.vertices:
            var pos = Float64(vertex.y) if mark == PLOT_VIOLIN else Float64(vertex.x)
            low = min(low, pos)
            high = max(high, pos)
        test_check((high > low) == (g != 2))
    var target = Point(141, 408.7) if mark == PLOT_VIOLIN else Point(75, 160)
    test_check(plot.hit_test(target, 0).row_key == 1700)


def check_distribution_projection() raises:
    for density in [PLOT_VIOLIN, PLOT_RIDGELINE]:
        for offset in [Float64(0), Float64(1e14), Float64(-1e14)]:
            _check_grouped_density(density, offset)
    # Constant groups stay flat. Distinct samples span the padded domain
    # even when projecting the raw coordinates to Float32 would erase them.
    for mark in [PLOT_VIOLIN, PLOT_RIDGELINE, PLOT_BEESWARM]:
        for origin in [Float64(0), Float64(33554432), Float64(-33554432), Float64(1e14), Float64(-1e14)]:
            for step in [Float64(0), Float64(1), bitcast[DType.float64](UInt64(1))]:
                var spec = PlotSpec()
                _ = spec.add_catalog_mark(mark, "distribution", "group", "value")
                spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
                var data = PlotDataTable()
                _ = data.add_string_column("group")
                _ = data.add_float64_column("value")
                for i in range(3):
                    _ = data.append_with_key(600+i, 0, 0)
                    _ = data.set_string_field("group", i, "A")
                    _ = data.set_float64_field("value", i, origin+Float64(i)*step)
                test_check(spec.validate_data(data))
                var plot = plot_from_spec(spec, data, Rect(0, 0, 640, 480))
                test_check(plot.x_scale.domain_is_valid())
                test_check(plot.y_scale.domain_is_valid())
                test_check(len(plot.series[0].points) == (3 if mark == PLOT_BEESWARM else 1))
                var low = Float32(1e30)
                var high = Float32(-1e30)
                for point in plot.series[0].points:
                    if mark == PLOT_BEESWARM:
                        low = min(low, point.y)
                        high = max(high, point.y)
                    var screen = plot.screen_point(point)
                    test_check(isfinite(screen.x) and isfinite(screen.y))
                    test_check(len(point.source_keys) == (1 if mark == PLOT_BEESWARM else 3))
                    for vertex in point.vertices:
                        var coordinate = vertex.x if mark == PLOT_RIDGELINE else vertex.y
                        low = min(low, coordinate)
                        high = max(high, coordinate)
                        screen = plot.screen_point(PlotPoint(vertex.x, vertex.y))
                        test_check(isfinite(screen.x) and isfinite(screen.y))
                if origin + 2 * step != origin:
                    var span = plot.y_scale.data_max - plot.y_scale.data_min
                    if mark == PLOT_RIDGELINE:
                        span = plot.x_scale.data_max - plot.x_scale.data_min
                    test_check(abs((high - low) / span - 1 / Float32(1.1)) < .001)
                else:
                    test_check(high == low)
                var canvas = CanvasSceneRenderer(640, 480, Color(1,1,1,1))
                canvas.render_scene(plot.build_scene())
                test_check(canvas.error_count() == 0)


from moxi_plot.plot_marks import PLOT_STREAMGRAPH


def check_stream_scales() raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_STREAMGRAPH, "stream", "x", "a")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    spec.layers[0].series_fields_json = "[\"a\",\"b\"]"
    var least = bitcast[DType.float64](UInt64(1))
    var single = Float64(bitcast[DType.float32](UInt32(1)))
    for unit in [Float64(1), single * .625, Float64(1e-200), least, single]:
        var data = PlotDataTable()
        test_check(data.add_float64_column("a"))
        test_check(data.add_float64_column("b"))
        for i in range(3):
            _ = data.append_with_key(50 + i, Float32(i), 0)
            test_check(data.set_float64_field("a", i, unit * Float64(i + 1)))
            test_check(data.set_float64_field("b", i, unit * Float64(i + 2)))
        test_check(spec.validate_data(data))
        var view = PlotView(spec, data, Rect(0, 0, 640, 480))
        var area = view.runtime.plot.plot_area
        # The first band occupies 1/7, 2/7 and 3/7 of the peak stack.
        ref polygon = view.runtime.plot.series[0].points[0].vertices
        test_check(abs((polygon[0].y - polygon[3].y) / view.runtime.plot.series[0].layout_y_max - Float32(1) / 3.85) < .00001)
        for column in range(2):
            for row in range(2):
                var x = area.x + area.width * Float32(.30 if column == 0 else .60)
                var y = area.y + area.height * Float32(.34 if row == 0 else .61)
                test_check(view.runtime.hit_test(Point(x, y), 0).row_key == 50 + column)
        var scene = view.build_scene()
        var ticks = 0
        for command in scene.commands:
            if command.kind == SCENE_TEXT and command.id >= 720 and command.id < 726:
                if unit == 1e-200:
                    test_check("e-20" in command.text)
                ticks += 1
        test_check(ticks == 6)
        var names: List[String] = ["a", "b"]
        for field in names:
            var bad = data.clone()
            test_check(bad.set_float64_field(field, 0, -unit))
            test_check(not view.replace_data(bad))
            test_check(view.runtime.hit_test(Point(area.x + area.width * .30, area.y + area.height * .34), 0).row_key == 50)


def radar_spec(supplied: Bool) -> PlotSpec:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_RADAR, "radar", "indicator", "weight")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    spec.layers[0].series_fields_json = "[\"weight\",\"other\"]"
    if supplied:
        spec.layers[0].y2_field = "maximum"
    return spec^


def radar_data(unit: Float64) -> PlotDataTable:
    var data = PlotDataTable()
    _ = data.add_string_column("indicator")
    _ = data.add_float64_column("weight")
    _ = data.add_float64_column("other")
    _ = data.add_float64_column("maximum")
    for i in range(4):
        _ = data.append_with_key(101 + i, Float32(i), 0)
        _ = data.set_string_field("indicator", i, String("indicator-", i))
        _ = data.set_float64_field("weight", i, unit)
        _ = data.set_float64_field("other", i, 2 * unit)
        _ = data.set_float64_field("maximum", i, 2 * unit)
    return data^


def check_radar_weights() raises:
    var least = bitcast[DType.float64](UInt64(1))
    var rounded = Float64(bitcast[DType.float32](UInt32(1))) * .625
    for supplied in [False, True]:
        var spec = radar_spec(supplied)
        for unit in [Float64(1), rounded, least]:
            var data = radar_data(unit)
            test_check(spec.validate_data(data))
            var view = PlotView(spec, data, Rect(0, 0, 640, 480))
            # The first series lies inside the second polygon. Each indicator
            # still owns its exact hit and identifies just one source row.
            ref plot = view.runtime.plot
            var count = 0
            for p in plot.series[0].points:
                if p.glyph.value != PlotGlyphKind.POINT.value:
                    continue
                var hit = plot.hit_test(plot.screen_point(p), 0)
                test_check(hit.found() and hit.row_key == p.row_key)
                ref owner = plot.series[0].points[hit.point_index]
                test_check(owner.part == p.part and len(owner.source_keys) == 1)
                test_check(owner.source_keys[0] == p.row_key)
                if p.row_key == 102:
                    test_check(p.x == Float32(.5 if p.part == "indicator:0" else 1.0))
                count += 1
            test_check(count == 8)
        var fields: List[String] = ["weight", "other"]
        if supplied:
            fields.append("maximum")
        var good = radar_data(1)
        var current = PlotView(spec, good, Rect(0, 0, 640, 480))
        for field in fields:
            for value in [-least, Float64(1e15) + 1]:
                var bad = good.clone()
                _ = bad.set_float64_field(field, 0, value)
                test_check(not current.replace_data(bad))
                test_check(not current.request_data(bad))
                test_check(not current.pending_data_valid)
                var found_east = False
                for p in current.runtime.plot.series[0].points:
                    if p.part == "indicator:0" and p.row_key == 102:
                        test_check(p.x == .5)
                        found_east = True
                test_check(found_east)


def polar_spec(mark: Int) -> PlotSpec:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(mark, "polar", "angle", "radius")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    return spec^


def polar_data(unit: Float64) -> PlotDataTable:
    var data = PlotDataTable()
    _ = data.add_float64_column("angle")
    _ = data.add_float64_column("radius")
    for i in range(2):
        _ = data.append_with_key(101 + i, Float32(i), 0)
        _ = data.set_float64_field("angle", i, Float64(i))
        _ = data.set_float64_field("radius", i, Float64(i + 1) * unit)
    return data^


def same_polar_geometry(left: PlotView, right: PlotView) -> Bool:
    ref a = left.runtime.plot.series[0].points
    ref b = right.runtime.plot.series[0].points
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if (a[i].glyph.value != b[i].glyph.value or a[i].row_key != b[i].row_key
            or a[i].x != b[i].x or a[i].y != b[i].y
            or a[i].x2 != b[i].x2 or a[i].y2 != b[i].y2
            or len(a[i].vertices) != len(b[i].vertices)):
            return False
        for j in range(len(a[i].vertices)):
            if (a[i].vertices[j].x != b[i].vertices[j].x
                or a[i].vertices[j].y != b[i].vertices[j].y):
                return False
    return True


def check_polar_weights() raises:
    var least = bitcast[DType.float64](UInt64(1))
    for mark in [PLOT_POLAR, PLOT_POLAR_BAR, PLOT_NIGHTINGALE]:
        var spec = polar_spec(mark)
        var ordinary = polar_data(1)
        var baseline = PlotView(spec, ordinary, Rect(0, 0, 640, 480))
        test_check(len(baseline.runtime.plot.series[0].points) > 0)
        for unit in [Float64(1e-45), Float64(1e-50), least]:
            var data = polar_data(unit)
            test_check(spec.validate_data(data))
            var view = PlotView(spec, data, Rect(0, 0, 640, 480))
            test_check(same_polar_geometry(baseline, view))
        var bad = ordinary.clone()
        _ = bad.set_float64_field("radius", 0, -least)
        test_check(not baseline.replace_data(bad))
        for value in [Float64(1e15) + 1, -Float64(1e15) - 1]:
            bad = ordinary.clone()
            _ = bad.set_float64_field("angle", 0, value)
            test_check(not baseline.request_data(bad))
    var angles = polar_data(1)
    _ = angles.set_float64_field("radius", 1, 1)
    _ = angles.set_float64_field("angle", 0, 100000000)
    _ = angles.set_float64_field("angle", 1, 100000001)
    var polar = PlotView(polar_spec(PLOT_POLAR), angles, Rect(0, 0, 640, 480))
    ref points = polar.runtime.plot.series[0].points
    var dx = points[2].x - points[1].x
    var dy = points[2].y - points[1].y
    # Squared chord for two points one radian apart on the unit circle.
    test_check(abs(dx * dx + dy * dy - .9193954) < 1e-5)


def gauge_spec() -> PlotSpec:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_GAUGE, "gauge", "x", "measurement")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    spec.layers[0].stat_low_field = "minimum"
    spec.layers[0].stat_high_field = "maximum"
    return spec^


def gauge_data(low: Float64, high: Float64, value: Float64, integer: Bool = False) -> PlotDataTable:
    var data = PlotDataTable()
    for field in [String("minimum"), String("maximum"), String("measurement")]:
        if integer:
            _ = data.add_int_column(field)
        else:
            _ = data.add_float64_column(field)
    _ = data.append_with_key(701, 0, 0)
    if integer:
        _ = data.set_int_field("minimum", 0, Int64(low))
        _ = data.set_int_field("maximum", 0, Int64(high))
        _ = data.set_int_field("measurement", 0, Int64(value))
    else:
        _ = data.set_float64_field("minimum", 0, low)
        _ = data.set_float64_field("maximum", 0, high)
        _ = data.set_float64_field("measurement", 0, value)
    return data^


def needle_equal(left: PlotView, right: PlotView) -> Bool:
    if len(left.runtime.plot.series) == 0 or len(right.runtime.plot.series) == 0:
        return False
    ref a = left.runtime.plot.series[0].points
    ref b = right.runtime.plot.series[0].points
    if len(a) != 5 or len(b) != 5:
        return False
    for i in range(len(a)):
        if a[i].part == "needle":
            return (b[i].part == "needle" and abs(a[i].x - b[i].x) < 1e-6
                    and abs(a[i].y - b[i].y) < 1e-6
                    and abs(a[i].x2 - b[i].x2) < 1e-6
                    and abs(a[i].y2 - b[i].y2) < 1e-6)
    return False


def check_gauge_precision() raises:
    var least = bitcast[DType.float64](UInt64(1))
    var spec = gauge_spec()
    var frame = Rect(0, 0, 640, 480)
    var ordinary = PlotView(spec, gauge_data(0, 1, .25), frame)
    for data in [
        gauge_data(1e8, 1e8 + 16, 1e8 + 4),
        gauge_data(1e9, 1e9 + 16, 1e9 + 4, True),
        gauge_data(0, 4 * least, least),
    ]:
        test_check(spec.validate_data(data))
        var view = PlotView(spec, data, frame)
        test_check(needle_equal(ordinary, view))
    for bad in [
        gauge_data(1e9 + 1, 1e9, 1e9),
        gauge_data(-1e15 - 1, 0, 0),
        gauge_data(0, 1e15 + 1, 0),
    ]:
        test_check(not spec.validate_data(bad))
        test_check(not ordinary.replace_data(bad))
        test_check(not ordinary.request_data(bad))


def main() raises:
    check_gauge_precision()
    check_polar_weights()
    check_radar_weights()
    check_stream_scales()
    check_distribution_projection()
    for mark in [PLOT_PIE, PLOT_DONUT, PLOT_RADIALBAR]:
        check_radial_weights(mark, 1, 2)
        # Dividing by 27 before computing angles adds a wedge subdivision.
        check_radial_weights(mark, 5, 27)
    check_resize_selection()
    check_gauge_values()
    check_radar_labels()


def capture_annotations(name: String, document: String, data: PlotDataTable, output: String, width: Int, height: Int) raises:
    # Headless normal/compact exports keep the same semantic table and keys.
    var spec = plot_spec_from_json(document)
    var view = PlotView(spec, data, Rect(0, 0, Float32(width), Float32(height)))
    var selection = PlotSelection()
    _ = selection.add(data.key_at(0))
    view.runtime.set_linked_selection(selection)
    var names: List[String] = ["value", "other", "third"]
    var colors: List[Color] = [Color(.25,.75,1,1), Color(.95,.45,.30,1), Color(.4,.85,.55,1)]
    test_check(len(view.runtime.plot.series[0].legend_labels) == len(names))
    for i in range(len(names)):
        test_check(view.runtime.plot.series[0].legend_labels[i] == names[i])
        var actual = view.runtime.plot.series[0].legend_colors[i]
        test_check(actual.red == colors[i].red and actual.green == colors[i].green and actual.blue == colors[i].blue)
    var original = SvgSceneRenderer(width, height)
    original.render_scene(view.build_scene())
    var before = view.data_table_csv()
    var count = len(view.runtime.plot.series[0].points)
    view.set_bounds(Rect(0, 0, 800, 500))
    view.set_bounds(Rect(0, 0, Float32(width), Float32(height)))
    test_check(view.runtime.selection().contains(data.key_at(0)))
    test_check(view.data_table_csv() == before)
    test_check(len(view.runtime.plot.series[0].points) == count)
    var scene = view.build_scene()
    var svg = SvgSceneRenderer(width, height)
    svg.render_scene(scene)
    # Restoring bounds must restore the same labels, colors and geometry.
    test_check(svg.markup() == original.markup())
    with open(output+"/"+name+"-scene.svg", "w") as f:
        f.write(svg.markup())
    var canvas = CanvasSceneRenderer(width, height, Color(1, 1, 1, 1))
    canvas.render_scene(scene)
    test_check(canvas.error_count() == 0)
    canvas.write_png(output+"/"+name+"-canvas.png")
