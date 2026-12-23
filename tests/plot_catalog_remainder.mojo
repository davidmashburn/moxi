"""Atomic source updates and viewport-fitted arc geometry through PlotView."""
from std.math import abs, sqrt
from std.sys import argv
from moxi import Rect, Point, Color, Event, CLICK_KIND, SvgSceneRenderer, CanvasSceneRenderer, test_check
from moxi.scene import SCENE_TEXT, SCENE_LINE
from moxi.label_font import LABEL_FONT, label_ink
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_marks import PLOT_PARALLEL, PLOT_BUMP, PLOT_ARC_DIAGRAM
from moxi_plot.plot_point import PlotPoint
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_view import PlotView


def require(condition: Bool, message: String) raises:
    if not condition: raise Error(message)


def source() -> PlotDataTable:
    var data = PlotDataTable()
    _ = data.add_string_column("name")
    _ = data.add_string_column("target")
    _ = data.add_float64_column("score")
    _ = data.add_float64_column("next")
    var names: List[String] = ["A", "B", "C"]
    var targets: List[String] = ["C", "A", "B"]
    for row in range(3):
        _ = data.append_with_key(10+row, Float32(row), Float32(row+1))
        _ = data.set_string_field("name", row, names[row])
        _ = data.set_string_field("target", row, targets[row])
        _ = data.set_float64_field("score", row, Float64(row+1))
        _ = data.set_float64_field("next", row, Float64(3-row))
    return data^


def specification(mark: Int) -> PlotSpec:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(mark, "Records", "name", "score", x2_field="target" if mark == PLOT_ARC_DIAGRAM else "")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    if mark != PLOT_ARC_DIAGRAM: spec.layers[0].series_fields_json = "[\"next\"]"
    _ = spec.add_click_select()
    return spec^


def svg(mut view: PlotView) raises -> String:
    var renderer = SvgSceneRenderer(Int(view.runtime.plot.bounds.width), Int(view.runtime.plot.bounds.height))
    renderer.render_scene(view.build_scene())
    return renderer.markup()


def select_first(mut view: PlotView) raises:
    var point = view.runtime.plot.series[0].points[0]
    for candidate in view.runtime.plot.series[0].points:
        if candidate.interactive:
            point = candidate
            break
    require(point.interactive and len(point.vertices) > 0, "missing selectable trace")
    var vertex = point.vertices[24] if view.spec.layers[0].mark == PLOT_ARC_DIAGRAM else point.vertices[0]
    var click = Event()
    click.kind = CLICK_KIND
    click.position = view.runtime.plot.screen_point(PlotPoint(vertex.x, vertex.y))
    require(view.dispatch(click) and view.runtime.selected.row_key == 10, "source-key click failed")


def state(mut view: PlotView) raises -> String:
    # Include committed/pending sources, geometry, selection and scheduler state.
    return String(view.data.version(), "|", view.data_table_csv(), "|", view.spec.to_json(), "|", svg(view),
                  "|", view.runtime.selected.row_key, "|", view.selected_count(), "|", view.reactive_dirty(),
                  "|", view.pending_data_valid, "|", view.pending_spec_valid, "|", view.pending_data.version(),
                  "|", view.pending_data.table.csv(), "|", view.pending_spec.to_json(),
                  "|", view.reactive_work_counters().invalidation_count,
                  "|", view.reactive_work_counters().dirty_consumed)


def check_invalid_updates(mark: Int, queue_data: Bool = False, queue_spec: Bool = False) raises:
    var data = source()
    var spec = specification(mark)
    var view = PlotView(spec, data, Rect(0,0,640,420))
    select_first(view)
    var changed = data.clone()
    _ = changed.set_float64_field("score", 0, 4)
    var queued_spec = spec.clone()
    queued_spec.title = "Queued valid spec"
    if queue_spec: require(view.request_spec(queued_spec, changed), "valid spec was rejected")
    elif queue_data: require(view.request_data(changed), "valid data was rejected")
    var before = state(view)
    # Both the primary measure and the additional parallel/bump dimension must
    # reject invalid input before touching a pending replacement.
    var fields: List[String] = ["score"]
    if mark != PLOT_ARC_DIAGRAM: fields.append("next")
    for field in fields:
        var invalid = data.clone()
        _ = invalid.set_float64_field(field, 0, Float64(1)/Float64(0))
        require(not spec.validate_data(invalid), "invalid fixture unexpectedly validated")
        require(not view.replace_data(invalid), "replace_data accepted infinity")
        require(state(view) == before, "replace_data changed retained state")
        require(not view.request_data(invalid), "request_data accepted infinity")
        require(state(view) == before, "request_data changed retained state")
        require(not view.request_spec(spec, invalid), "request_spec accepted infinity")
        require(state(view) == before, "request_spec changed retained state")
        view.replace_spec(spec, invalid)
        require(state(view) == before, "replace_spec changed retained state")
    require(view.rebuild_if_dirty() == (queue_spec or queue_data), "pending rebuild was lost or introduced")
    if queue_spec or queue_data:
        require(view.data.table.csv() == changed.csv(), "rebuild committed the rejected source")
        require(not view.pending_spec_valid and not view.pending_data_valid and not view.reactive_dirty(), "rebuild left pending state")
    else:
        require(state(view) == before, "clean rebuild changed state")
        require(view.replace_data(changed), "valid eager update was rejected")
        require(view.data.table.csv() == changed.csv(), "valid eager source missing")
    require(len(view.runtime.plot.series[0].points) > 0, "valid update erased geometry")


def check_circles(view: PlotView) raises:
    var area = view.runtime.plot.plot_area
    for edge in view.runtime.plot.series[0].points:
        if not edge.interactive: continue
        require(len(edge.vertices) == 49, "arc vertex count changed")
        var first = view.runtime.plot.screen_point(PlotPoint(edge.vertices[0].x,edge.vertices[0].y))
        var last = view.runtime.plot.screen_point(PlotPoint(edge.vertices[48].x,edge.vertices[48].y))
        var center = Point((first.x+last.x)*0.5, first.y)
        var radius = (last.x-first.x)*0.5
        for vertex in edge.vertices:
            # Check raw vertices too: screen_point clamps outside the domain.
            require(vertex.x >= 0 and vertex.x <= 1 and vertex.y >= -0.00001 and vertex.y <= 1.00001, "arc exceeds the layout domain")
            var screen = view.runtime.plot.screen_point(PlotPoint(vertex.x,vertex.y))
            var dx = screen.x-center.x
            var dy = screen.y-center.y
            require(abs(sqrt(dx*dx+dy*dy)-radius)<0.002, "arc became an ellipse or a clipped semicircle")
            require(screen.x >= area.x-0.002 and screen.x <= area.x+area.width+0.002 and screen.y >= area.y-0.002 and screen.y <= area.y+area.height+0.002, "arc escaped the plot area")


def export(mut view: PlotView, output: String, name: String) raises:
    with open(output+"/"+name+".svg", "w") as f: f.write(svg(view))
    var canvas = CanvasSceneRenderer(Int(view.runtime.plot.bounds.width), Int(view.runtime.plot.bounds.height), Color(1,1,1,1))
    canvas.render_scene(view.build_scene())
    require(canvas.error_count() == 0, "native Canvas export failed")
    canvas.write_png(output+"/"+name+".png")


def check_resize(output: String) raises:
    var view = PlotView(specification(PLOT_ARC_DIAGRAM), source(), Rect(0,0,640,420))
    check_circles(view)
    select_first(view)
    export(view, output, "arc-default")
    var original_csv = view.data_table_csv()
    for bounds in [Rect(0,0,960,420), Rect(0,0,420,640), Rect(0,0,1200,240), Rect(0,0,640,420)]:
        view.set_bounds(bounds)
        require(view.runtime.selected.row_key == 10 and view.selected_count() == 1, "resize lost stable selection")
        require(view.data_table_csv() == original_csv, "resize changed the source")
        check_circles(view)
        var fresh = PlotView(specification(PLOT_ARC_DIAGRAM), source(), bounds)
        select_first(fresh)
        require(svg(view) == svg(fresh), "resized and fresh exports disagree")
        export(view, output, String("arc-resized-", Int(bounds.width), "x", Int(bounds.height)))


def check_fresh_wide(output: String) raises:
    var view = PlotView(specification(PLOT_ARC_DIAGRAM), source(), Rect(0,0,960,420))
    check_circles(view)
    for row in range(3):
        var edge = view.runtime.plot.series[0].points[row]
        var apex = edge.vertices[24]
        var click = Event()
        click.kind = CLICK_KIND
        click.position = view.runtime.plot.screen_point(PlotPoint(apex.x,apex.y))
        require(view.dispatch(click) and view.runtime.selected.row_key == 10+row, "wide arc apex lost source identity")
    export(view, output, "arc-fresh-wide")



def compact_source(mark: Int) -> PlotDataTable:
    var data = PlotDataTable()
    _ = data.add_string_column("name")
    _ = data.add_string_column("target")
    for dim in range(8):
        _ = data.add_float64_column(String("Dimension_",dim+1,"_concentration"))
    var count = 10 if mark == PLOT_ARC_DIAGRAM else 12
    for row in range(count):
        _ = data.append_with_key(10+row,Float32(row),Float32(row+1))
        _ = data.set_string_field("name",row,String("Node_",row+1,"_with_a_long_name"))
        _ = data.set_string_field("target",row,String("Node_",(row+1)%count+1,"_with_a_long_name"))
        for dim in range(8):
            _ = data.set_float64_field(String("Dimension_",dim+1,"_concentration"),row,Float64((row+dim*3)%count+1))
    return data^


def compact_spec(mark: Int) -> PlotSpec:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(mark,"Records","name","Dimension_1_concentration",x2_field="target" if mark == PLOT_ARC_DIAGRAM else "")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    if mark != PLOT_ARC_DIAGRAM:
        var fields = "["
        for dim in range(1,8):
            if dim > 1: fields += ","
            fields += String("\"Dimension_",dim+1,"_concentration\"")
        spec.layers[0].series_fields_json = fields+"]"
    _ = spec.add_click_select()
    return spec^


def compact_export(mut view: PlotView,output: String,name: String) raises -> String:
    var bounds = view.runtime.plot.bounds
    var scene = view.build_scene()
    var width = Int(bounds.x+bounds.width+17)
    var height = Int(bounds.y+bounds.height+23)
    var renderer = SvgSceneRenderer(width,height)
    renderer.render_scene(scene)
    var markup = renderer.markup()
    with open(output+"/"+name+".svg","w") as f: f.write(markup)
    var canvas = CanvasSceneRenderer(width,height,Color(1,1,1,1))
    canvas.render_scene(scene)
    require(canvas.error_count() == 0,"compact Canvas export failed")
    canvas.write_png(output+"/"+name+".png")
    var labels = ""
    var leaders = ""
    for line in scene.commands:
        if line.kind != SCENE_LINE or line.id < 760000 or line.id >= 860000: continue
        leaders += String(line.id,"\t",line.point_start.x,"\t",line.point_start.y,"\t",line.point_end.x,"\t",line.point_end.y,"\n")
        for fraction in [Float32(0.25),Float32(0.5),Float32(0.75)]:
            var probe = Point(line.point_start.x+(line.point_end.x-line.point_start.x)*fraction,
                line.point_start.y+(line.point_end.y-line.point_start.y)*fraction)
            var visible = False
            var background = view.runtime.plot.background
            for dy in range(-1,2):
                for dx in range(-1,2):
                    var pixel = canvas.pixel(Int(probe.x)+dx,Int(probe.y)+dy)
                    visible = visible or abs(pixel.red-background.red)>0.05 or abs(pixel.green-background.green)>0.05 or abs(pixel.blue-background.blue)>0.05
            require(visible,"attachment leader missing from Canvas")
    with open(output+"/"+name+".leaders.tsv","w") as f: f.write(leaders)
    var count = 0
    for command in scene.commands:
        if command.kind != SCENE_TEXT or command.id < 500000 or command.id >= 600000: continue
        count += 1
        var cell = command.bounds
        labels += String(command.id,"\t",command.text,"\t",command.text_style.family,"\t",cell.x,"\t",cell.y,"\t",cell.width,"\t",cell.height,"\n")
        if command.has_text_style and command.text_style.family == LABEL_FONT:
            var index = command.id-500000
            var source = view.runtime.plot.series[0].points[index]
            if source.part != "rank":
                var anchor = view.runtime.plot.screen_point(source)
                var attached = False
                for line in scene.commands:
                    if line.kind == SCENE_LINE and line.id == 760000+index:
                        require(abs(line.point_start.x-anchor.x)<0.0001 and abs(line.point_start.y-anchor.y)<0.0001,"leader starts at wrong source")
                        require(abs(line.point_end.x-cell.x-cell.width/2)<0.0001 and abs(line.point_end.y-cell.y+2)<0.0001,"leader ends at wrong label")
                        attached = True
                require(attached,"portable horizontal label has no source attachment")
            for pixel in label_ink(command.text,cell.x,cell.y):
                require(pixel.x >= bounds.x and pixel.y >= bounds.y and pixel.x+1 <= bounds.x+bounds.width and pixel.y+1 <= bounds.y+bounds.height,"annotation ink escaped viewport")
                # Canvas unit rectangles sample one pixel beyond the cell origin;
                # the theme axis alpha composites over the opaque plot surface.
                require(pixel.x+2 <= bounds.x+bounds.width and pixel.y+2 <= bounds.y+bounds.height,"rendered annotation ink escaped viewport")
                var color = canvas.pixel(Int(pixel.x)+1,Int(pixel.y)+1)
                var alpha = command.fill.alpha
                var background = view.runtime.plot.background
                var red = command.fill.red*alpha+background.red*(1-alpha)
                var green = command.fill.green*alpha+background.green*(1-alpha)
                var blue = command.fill.blue*alpha+background.blue*(1-alpha)
                require(abs(color.red-red)<0.01 and abs(color.green-green)<0.01 and abs(color.blue-blue)<0.01,"annotation ink missing from PNG")
    with open(output+"/"+name+".labels.tsv","w") as f: f.write(labels)
    print("ANNOTATIONS",name,"count",count,"fallbacks",canvas.fallback_count)
    return markup


def check_compact(mark: Int,output: String) raises:
    var data = compact_source(mark)
    var spec = compact_spec(mark)
    var wide = Rect(17,23,960,420)
    var view = PlotView(spec,data,wide)
    select_first(view)
    var original_csv = view.data_table_csv()
    var original_points = view.runtime.plot.series[0].count()
    var initial = compact_export(view,output,String("compact-",mark,"-initial"))
    var sizes = [Rect(17,23,320,240),Rect(17,23,240,180),Rect(17,23,80,60),wide]
    for step in range(len(sizes)):
        view.set_bounds(sizes[step])
        require(view.runtime.selected.row_key == 10 and view.selected_count() == 1,"compact resize lost selection")
        require(view.data_table_csv() == original_csv,"compact resize changed CSV")
        require(view.runtime.plot.series[0].count() == original_points,"annotation sampling removed geometry")
        var restored = compact_export(view,output,String("compact-",mark,"-",step))
        if step == len(sizes)-1:
            require(initial == restored,"restored wide export differs from original")
            var fresh = PlotView(compact_spec(mark),compact_source(mark),wide)
            select_first(fresh)
            require(svg(fresh) == svg(view),"fresh versus restored wide SVG differs")
    with open(output+String("/compact-",mark,".csv"),"w") as f: f.write(original_csv)


def main() raises:
    var output = argv()[1] if len(argv()) > 1 else "/tmp"
    var failed = False
    for mark in [PLOT_PARALLEL, PLOT_BUMP, PLOT_ARC_DIAGRAM]:
        try:
            check_invalid_updates(mark)
            check_invalid_updates(mark, queue_data=True)
            check_invalid_updates(mark, queue_spec=True)
            print("PASS atomic updates", mark)
        except e:
            print("FAIL atomic updates", mark, e)
            failed = True
    try:
        check_resize(output)
        print("PASS arc resize")
    except e:
        print("FAIL arc resize", e)
        failed = True
    try:
        check_fresh_wide(output)
        print("PASS fresh wide arc")
    except e:
        print("FAIL fresh wide arc", e)
        failed = True
    for mark in [PLOT_PARALLEL,PLOT_BUMP,PLOT_ARC_DIAGRAM]:
        try:
            check_compact(mark,output)
            print("PASS compact preservation",mark)
        except e:
            print("FAIL compact preservation",mark,e)
            failed = True
    test_check(not failed)
