"""Replay the sorted stage inspector with the real PlotView event dispatcher."""
from std.time import perf_counter
from moxi import Rect, Point, Color, Event, CLICK_KIND, KEY_DOWN_KIND, KEY_RIGHT, KEY_ENTER, KEY_ESCAPE, SvgSceneRenderer, SCENE_TEXT, SCENE_RECT, test_check
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_view import PlotView
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_marks import PLOT_FUNNEL
from moxi_plot.plot_data import PlotDataTable


def check_legend(view: PlotView, expected: List[String], stride: Int = 1) raises:
    ref plot = view.runtime.plot
    var scene = plot.build_scene()
    var right = plot.plot_area.x
    var seen = 0
    for i in range(scene.count()):
        ref label = scene.commands[i]
        if label.kind != SCENE_TEXT:
            continue
        test_check(seen < len(expected) and label.text == expected[seen])
        ref swatch = scene.commands[i - 1]
        ref stage = plot.series[0].points[seen * stride]
        test_check(swatch.kind == SCENE_RECT and swatch.bounds.width == 9 and swatch.bounds.height == 9)
        test_check(swatch.fill.red == stage.color.red and swatch.fill.green == stage.color.green and swatch.fill.blue == stage.color.blue)
        test_check(swatch.bounds.x >= right and swatch.bounds.x + 13 == label.bounds.x)
        test_check(swatch.bounds.y == label.bounds.y and label.bounds.y >= plot.plot_area.y + plot.plot_area.height + 4)
        test_check(label.bounds.y + 9 <= plot.bounds.y + plot.bounds.height)
        right = label.bounds.x + 7 * Float32(label.text.count_codepoints())
        test_check(right <= plot.plot_area.x + plot.plot_area.width)
        test_check(not plot.hit_test(Point(label.bounds.x, label.bounds.y)).found())
        seen += 1
    test_check(seen == len(expected))


def check_compact(spec: PlotSpec, data: PlotDataTable) raises:
    var view = PlotView(spec, data, Rect(17, 23, 640, 420))
    var csv = view.data_table_csv()
    view.set_bounds(Rect(17, 23, 144, 150))
    check_legend(view, ["B", "A"], 2)
    view.set_bounds(Rect(17, 23, 100, 150))
    check_legend(view, [])
    view.set_bounds(Rect(17, 23, 64, 48))
    check_legend(view, [])
    view.set_bounds(Rect(17, 23, 640, 420))
    check_legend(view, ["B", "C", "A"])
    view.runtime.plot.set_legend_visible(False)
    check_legend(view, [])
    test_check(view.data_table_csv() == csv)
    var long_names = data.clone()
    _ = long_names.set_string_field("stage", 1, "Original stage")
    var narrow = PlotView(spec, long_names, Rect(17, 23, 240, 180))
    check_legend(narrow, ["Orig…", "C", "A"])


def check_series_legends(spec: PlotSpec, data: PlotDataTable) raises:
    # PlotSpec rejects mixed specialized layers. The lower-level Plot API
    # permits another series and must keep both series labels in that case.
    var invalid = spec.clone()
    _ = invalid.add_line("Trend")
    test_check(not invalid.validate_data(data))
    for mixed in [False, True]:
        var other = spec.clone()
        if not mixed:
            other.layers[0].layout_version = PlotLayoutVersion.ROW
            other.layers[0].x_field = "x"
        test_check(other.validate_data(data))
        var view = PlotView(other, data, Rect(0, 0, 640, 420))
        if mixed:
            _ = view.runtime.plot.add_series("Trend", Color(1, 0, 0, 1))
        var scene = view.build_scene()
        var found_pipeline = False
        var found_trend = False
        for command in scene.commands:
            if command.kind == SCENE_TEXT:
                found_pipeline = found_pipeline or command.text == "Pipeline"
                found_trend = found_trend or command.text == "Trend"
                test_check(command.text != "A" and command.text != "B" and command.text != "C")
        test_check(found_pipeline and found_trend == mixed)


def main() raises:
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_FUNNEL, "Pipeline", "stage", "y")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    _ = spec.add_click_select()
    _ = spec.add_keyboard()
    var data = PlotDataTable()
    _ = data.add_string_column("stage")
    var stages: List[String] = ["A", "B", "C"]
    var values: List[Float32] = [3, 9, 6]
    for i in range(3):
        _ = data.append_with_key(10 + i, Float32(i), values[i])
        _ = data.set_string_field("stage", i, stages[i])
    test_check(spec.validate_data(data))
    check_compact(spec, data)
    check_series_legends(spec, data)
    var view = PlotView(spec, data, Rect(0, 0, 640, 420))
    var svg = SvgSceneRenderer(640, 420)
    svg.render_scene(view.build_scene())
    with open("native.svg", "w") as output:
        output.write(svg.markup())
    var semantics = view.runtime.plot.accessibility()
    test_check(semantics.node_for_id(500000).label == "B")
    var keys: List[Int] = [11, 12, 10]
    var click = Event()
    click.kind = CLICK_KIND
    for rank in range(3):
        var p = view.runtime.plot.series[0].points[rank]
        test_check(p.row_key == keys[rank] and len(p.vertices) == 4)
        p.x = 0
        p.y = 2.5 - Float32(rank)
        click.position = view.runtime.plot.screen_point(p)
        test_check(view.dispatch(click))
        test_check(view.runtime.selected.row_key == keys[rank])
    var selected = SvgSceneRenderer(640, 420)
    selected.render_scene(view.build_scene())
    with open("selected.svg", "w") as output:
        output.write(selected.markup())
    with open("source.csv", "w") as output:
        output.write(view.data_table_csv())
    _ = data.patch_key(10, 0, 12)
    test_check(view.replace_data(data))
    test_check(view.runtime.plot.series[0].points[0].row_key == 10)
    click.position = Point(click.position.x, view.runtime.plot.plot_area.y + 10)
    test_check(view.dispatch(click))
    test_check(view.runtime.selected.row_key == 10)
    var key = Event()
    key.kind = KEY_DOWN_KIND
    key.key = KEY_ESCAPE
    test_check(view.dispatch(key))
    key.key = KEY_RIGHT
    test_check(view.dispatch(key))
    test_check(view.runtime.hovered.row_key == 10)
    key.key = KEY_RIGHT
    test_check(view.dispatch(key))
    test_check(view.runtime.hovered.row_key == 11)
    key.key = KEY_ENTER
    test_check(view.dispatch(key))
    test_check(view.runtime.selected.row_key == 11)
    check_legend(view, ["A", "B", "C"])
    var updated = SvgSceneRenderer(640, 420)
    updated.render_scene(view.build_scene())
    with open("updated.svg", "w") as output:
        output.write(updated.markup())
    print("Clicked B, C, A by stable key. Updated A to 12 and selected it at the top.")
    # Stable ties, zero-area stages and invalid measures use the same public entry.
    _ = data.patch_key(10, 0, 9)
    _ = data.patch_key(12, 2, 0)
    test_check(view.replace_data(data))
    test_check(view.runtime.plot.series[0].points[0].row_key == 10)
    test_check(view.runtime.plot.series[0].points[1].row_key == 11)
    test_check(not view.runtime.plot.series[0].points[2].interactive)
    check_legend(view, ["A", "B", "C"])
    _ = data.patch_key(10, 0, -1)
    test_check(not spec.validate_data(data))
    _ = data.patch_key(10, 0, 0)
    _ = data.patch_key(11, 1, 0)
    test_check(not spec.validate_data(data))
    _ = data.patch_key(10, 0, 3)
    _ = data.patch_key(11, 1, 9)
    _ = data.patch_key(12, 2, 6)
    var start = perf_counter()
    var commands = 0
    for _ in range(100):
        var sample = PlotView(spec, data, Rect(0, 0, 640, 420))
        commands += sample.build_scene().count()
    print("100 native PlotView builds and Scenes: ", perf_counter() - start, "; commands=", commands)
    # Adjacent Float64 values must sort before conversion to screen coordinates.
    _ = data.add_float64_column("amount")
    _ = data.set_float64_field("amount", 0, 1.0)
    _ = data.set_float64_field("amount", 1, 1.000000001)
    _ = data.set_float64_field("amount", 2, 1.0e100)
    var wide = PlotSpec()
    _ = wide.add_catalog_mark(PLOT_FUNNEL, "Pipeline", "stage", "amount")
    wide.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    test_check(wide.validate_data(data))
    var sorted = PlotView(wide, data, Rect(0, 0, 640, 420))
    test_check(sorted.runtime.plot.series[0].points[0].row_key == 12)
    test_check(sorted.runtime.plot.series[0].points[1].row_key == 11)
    _ = data.add_int_column("count")
    for i in range(3):
        _ = data.set_int_field("count", i, Int64(9007199254740992) + Int64(i == 1))
    wide.layers[0].y_field = "count"
    var counts = PlotView(wide, data, Rect(0, 0, 640, 420))
    test_check(counts.runtime.plot.series[0].points[0].row_key == 11)
    test_check(counts.runtime.plot.series[0].points[1].row_key == 10)
    test_check(counts.runtime.plot.series[0].points[2].row_key == 12)
    check_legend(counts, ["B", "A", "C"])
