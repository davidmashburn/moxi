"""App-level workflow tests for the native data workbench surface."""

from temporary_files import check_in_temporary_directory
from std.collections import List
from moxi import (
    App,
    ACTION_PRESS,
    ACTION_INCREMENT,
    CompositionEvent,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    DragEvent,
    Event,
    FocusEvent,
    KEY_A,
    KEY_BACKSPACE,
    KEY_C,
    KEY_ENTER,
    KEY_ESCAPE,
    KEY_LEFT,
    KEY_SPACE,
    KEY_V,
    KEY_X,
    KeyEvent,
    MemoryClipboard,
    MOD_COMMAND,
    MOD_SHIFT,
    PlotSelection,
    Point,
    PointerEvent,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Rect,
    Scene,
    ScrollEvent,
    SemanticActionEvent,
    SvgSceneRenderer,
    TextInputEvent,
    test_check,
)
from moxi.event import KEY_F2
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_CLEAR_FILTER_ID,
    DATA_WORKBENCH_EXPORT_CSV_ID,
    DATA_WORKBENCH_EXPORT_SVG_ID,
    DATA_WORKBENCH_FILTER_FIELD_ID,
    DATA_WORKBENCH_HISTOGRAM_CANVAS_ID,
    DATA_WORKBENCH_IMPORT_ID,
    DATA_WORKBENCH_IMPORT_PATH_ID,
    DATA_WORKBENCH_PLOT_ROW_ID,
    DATA_WORKBENCH_SCATTER_CANVAS_ID,
    DATA_WORKBENCH_SORT_ID,
    DATA_WORKBENCH_TABLE_PORTAL_ID,
    DATA_WORKBENCH_TABLE_ROW_BASE,
    DATA_WORKBENCH_THRESHOLD_ID,
    DATA_WORKBENCH_X_FIELD_ID,
    DATA_WORKBENCH_Y_FIELD_ID,
    DataWorkbenchState,
    WorkbenchPlotRows,
    WorkbenchRowOrder,
)
from moxi_demo.workbench_data import WorkbenchData
from moxi_plot import PlotSpec, PlotView


def _click(mut app: App[DataWorkbenchState], target: Int) -> Bool:
    """Activate a mounted control through App's pointer routing."""
    var bounds = app.view.bounds_for(target)
    if bounds.width <= 0.0 or bounds.height <= 0.0:
        return False
    var point = Point(bounds.x + 2.0, bounds.y + 2.0)
    var pressed = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    var released = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    return pressed and released


def _click_point(mut app: App[DataWorkbenchState], point: Point, mods: Int = 0) -> Bool:
    """Send a plot click through the same pointer stream as a host window."""
    var down = PointerEvent(POINTER_DOWN_KIND, point)
    var up = PointerEvent(POINTER_UP_KIND, point)
    down.set_modifiers(mods)
    up.set_modifiers(mods)
    var pressed = app.dispatch(Event(down))
    var released = app.dispatch(Event(up))
    return pressed and released


def _replace_text(
    mut app: App[DataWorkbenchState],
    target: Int,
    text: String,
    end: Int,
) -> Bool:
    """Replace the complete text value through App's targeted text path."""
    var event = Event(TextInputEvent(text, 0, end))
    event.set_target(target)
    return app.dispatch(event)


def _write_file(path: String, contents: String) raises:
    with open(path, "w") as destination:
        destination.write(contents)


def _read_file(path: String) raises -> String:
    with open(path, "r") as source:
        return source.read()


def _check_mounted_workbench_rows(app: App[DataWorkbenchState]):
    """Check every row of a fixture small enough to fit in the viewport."""
    var accessibility = app.accessibility()
    var mounted_count = 0
    for index in range(accessibility.count()):
        var node = accessibility.node(index)
        if node.id < DATA_WORKBENCH_TABLE_ROW_BASE:
            continue
        var source = app.component.data.visible_source_index_at(mounted_count)
        test_check(source >= 0 and node.id == DATA_WORKBENCH_TABLE_ROW_BASE + source)
        mounted_count += 1

        var key = app.component.data.key_at(source)
        var marker = "●" if app.component.data.is_selected_key(key) else "○"
        var x_text = (
            String(app.component.data.value_at(app.component.x_field, source))
            if app.component.data.value_is_valid(app.component.x_field, source)
            else "missing"
        )
        var y_text = (
            String(app.component.data.value_at(app.component.y_field, source))
            if app.component.data.value_is_valid(app.component.y_field, source)
            else "missing"
        )
        var expected_label = String(
            marker,
            "  row ",
            key,
            "   ",
            app.component.x_field,
            " = ",
            x_text,
            "   ",
            app.component.y_field,
            " = ",
            y_text,
        )
        test_check(node.label == expected_label)
        test_check(node.value == String("source row ", source))
    test_check(mounted_count == app.component.data.visible_count())


def _check_histogram_projection(state: DataWorkbenchState):
    # Derive expected bins directly from the currently visible field values.
    var parameters = state._histogram_parameters()
    var empty = PlotSelection()
    test_check(state._histogram_selection_for_observations(empty).count() == 0)
    test_check(state._observations_for_histogram_selection(empty).count() == 0)
    var all_keys = PlotSelection()
    var expected_bins = PlotSelection()
    var expected_rows = PlotSelection()
    var bin_by_source = List[Int]()
    for _ in range(state.data.row_count()):
        bin_by_source.append(-1)
    for i in range(state.data.visible_count()):
        var source = state.data.visible_source_index_at(i)
        if state.data.value_is_valid(state.y_field, source):
            var bin_index = state._histogram_bin_for_value(
                state.data.value_at(state.y_field, source), parameters.minimum, parameters.width
            )
            bin_by_source[source] = bin_index
            _ = expected_rows.add(state.data.key_at(source))
            _ = expected_bins.add(bin_index)
    for i in range(state.data.row_count()):
        var source = state.data.row_count() - i - 1
        var key = state.data.key_at(source)
        _ = all_keys.add(key)
        var single = PlotSelection()
        _ = single.add(key)
        var projected = state._histogram_selection_for_observations(single)
        test_check(projected.count() == Int(bin_by_source[source] >= 0))
        test_check(projected.key_at(0) == bin_by_source[source])
    var bins = state._histogram_selection_for_observations(all_keys)
    test_check(bins.keys == expected_bins.keys)
    var rows = state._observations_for_histogram_selection(bins)
    test_check(rows.keys == expected_rows.keys)
    for bin_index in expected_bins.keys:
        var one_bin = PlotSelection()
        _ = one_bin.add(bin_index)
        var members = PlotSelection()
        for j in range(state.data.visible_count()):
            var row = state.data.visible_source_index_at(j)
            if bin_by_source[row] == bin_index:
                _ = members.add(state.data.key_at(row))
        test_check(state._observations_for_histogram_selection(one_bin).keys == members.keys)


def _plot_markup(scene: Scene) raises -> String:
    var svg = SvgSceneRenderer(1180, 820)
    svg.render_scene(scene)
    return svg.markup()


def _check_plot_frame(mut app: App[DataWorkbenchState], rebuilt: Int) raises:
    var scatter = app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID)
    var histogram = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    test_check(app.component.refresh_plot_scenes(scatter, histogram) == rebuilt)
    var retained = app.component.retained_plot_scene()
    var fresh = app.component.combined_scene(scatter, histogram)
    test_check(_plot_markup(retained) == _plot_markup(fresh))


def _check_sort_dependency() raises:
    var data = WorkbenchData()
    test_check(data.load_csv("key,x,y\n90,1,2\n2,2,8\n400000,3,5\n7,4,1\n").accepted)
    test_check(data.select_key(90))
    var app = App[DataWorkbenchState](
        DataWorkbenchState(data^), Rect(0.0, 0.0, 1180.0, 820.0),
    )
    _check_plot_frame(app, 2)

    # An additional plot consumes the same visible rows in table order.
    # It composes through PlotView just like the existing source-ordered plots.
    var trace_rows = WorkbenchPlotRows(WorkbenchRowOrder.TABLE)
    var spec = PlotSpec("Trace in table order")
    _ = spec.add_line("Trace")
    var projection = trace_rows.project(app.component.data, "x", "y")
    var bounds = Rect(0.0, 0.0, 360.0, 260.0)
    var trace = PlotView(spec, projection, bounds)
    trace.set_linked_selection(app.component.data.selected)
    test_check(trace.refresh_scene(bounds))
    var original_trace = _plot_markup(trace.build_scene())

    test_check(app.dispatch(Event(SemanticActionEvent(DATA_WORKBENCH_SORT_ID, ACTION_PRESS))))
    test_check(app.component.data.visible_key_at(0) == 2)
    test_check(app.component.data.is_selected_key(90))
    _check_plot_frame(app, 0)
    test_check(trace_rows.needs_projection(app.component.data, "x", "y"))
    projection = trace_rows.project(app.component.data, "x", "y")
    test_check(projection.key_at(0) == 2 and projection.key_at(1) == 400000)
    trace.replace_spec(spec, projection)
    trace.set_linked_selection(app.component.data.selected)
    test_check(trace.refresh_scene(bounds))
    test_check(trace.runtime.selection().contains(90))
    var retained_trace = Scene()
    trace.append_retained_scene(retained_trace, 1)
    var fresh_trace = Scene()
    fresh_trace.append_clipped(trace.build_scene(), 1, bounds)
    test_check(_plot_markup(retained_trace) == _plot_markup(fresh_trace))
    test_check(_plot_markup(trace.build_scene()) != original_trace)
    test_check(not trace_rows.needs_projection(app.component.data, "x", "y"))
    test_check(not trace.refresh_scene(bounds))

    # Both event orders publish the final filter before the next scene.
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "2.5", 4))
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    _check_plot_frame(app, 2)
    test_check(app.component.data.hidden_selected_count() == 1)
    test_check(trace_rows.needs_projection(app.component.data, "x", "y"))
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "0.0", 3))
    _check_plot_frame(app, 2)
    test_check(app.component.data.hidden_selected_count() == 0)


def _check_threshold_edits(root: String) raises:
    var path = root + "/threshold.csv"
    var csv = "key,x,y\n"
    for i in range(40):
        csv += String(1000 + 3 * i, ",", i, ",", i + 1, "\n")
    _write_file(path, csv)
    var app = App[DataWorkbenchState](
        DataWorkbenchState(), Rect(0.0, 0.0, 1180.0, 820.0),
    )
    test_check(_replace_text(app, DATA_WORKBENCH_IMPORT_PATH_ID, path, 0))
    test_check(_click(app, DATA_WORKBENCH_IMPORT_ID))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 5))
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "20", 3))
    test_check(app.component.visible_row_count() == 19)
    test_check(_click(app, DATA_WORKBENCH_CLEAR_FILTER_ID))
    var bounds = app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID)
    var point = Point(bounds.x + 20.0, bounds.y + 20.0)
    test_check(app.dispatch(Event(ScrollEvent(point, Point(0.0, 120.0)))))
    var offset = app.component.table_scroll_offset()
    test_check(offset > 0.0)

    # Clear retains the draft. Editing its selection or marked text must
    # leave the rejected import's message and the current viewport intact.
    _write_file(path, "key,x,y\n8,1,2\n9,bad,4\n")
    test_check(_click(app, DATA_WORKBENCH_IMPORT_ID))
    test_check(not app.component.data.last_load_result().accepted)
    var rejected = app.component.status_text()
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_THRESHOLD_ID)))
    test_check(app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND))))
    test_check(app.component.threshold_input.selected_text() == "20")
    test_check(app.dispatch(Event(KeyEvent(KEY_LEFT))))
    test_check(app.component.threshold_input.cursor == 0)
    test_check(app.dispatch(Event(CompositionEvent("3"))))
    test_check(app.component.threshold_input.has_composition())
    test_check(app.dispatch(Event(KeyEvent(KEY_ESCAPE))))
    test_check(not app.component.threshold_input.has_composition())
    test_check(app.dispatch(Event(CompositionEvent("4"))))
    test_check(app.dispatch(Event(CompositionEvent())))
    test_check(app.component.threshold_input.text == "20")
    test_check(not app.component.data.filter_is_active())
    test_check(app.component.visible_row_count() == 40)
    test_check(app.component.table_scroll_offset() == offset)
    test_check(app.component.status_text() == rejected)

    # Path edits use the same clipboard but never apply the threshold.
    var clipboard = MemoryClipboard()
    var cut = Event(KeyEvent(KEY_X, MOD_COMMAND))
    var paste = Event(KeyEvent(KEY_V, MOD_COMMAND))
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_IMPORT_PATH_ID)))
    test_check(app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND))))
    test_check(app.dispatch_with_clipboard(cut, clipboard))
    test_check(clipboard.text == path and app.component.import_path_input.text == "")
    test_check(app.dispatch_with_clipboard(paste, clipboard))
    test_check(app.component.import_path_input.text == path)
    test_check(not app.component.data.filter_is_active())
    test_check(app.component.table_scroll_offset() == offset)
    test_check(app.component.status_text() == rejected)

    # A cut must update both the table and the exported scatter. The same
    # selected source key belongs in the CSV whether hidden or visible.
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "10", 2))
    test_check(app.component.hidden_selected_row_count() == 1)
    var csv_path = String(path, ".selected.csv")
    var svg_path = String(path, ".scatter.svg")
    test_check(_click(app, DATA_WORKBENCH_EXPORT_CSV_ID))
    var selected = _read_file(csv_path)
    test_check(selected == "key,x,y\n1015,5.0,6.0\n")
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_THRESHOLD_ID)))
    test_check(app.dispatch(Event(ScrollEvent(point, Point(0.0, 120.0)))))
    test_check(app.dispatch(Event(KeyEvent(KEY_LEFT, MOD_SHIFT))))
    test_check(app.component.table_scroll_offset() > 0.0)
    test_check(app.dispatch_with_clipboard(cut, clipboard))
    test_check(app.component.table_scroll_offset() == 0.0)
    test_check(clipboard.text == "0" and app.component.threshold_input.text == "1")
    test_check(app.component.visible_row_count() == 38)
    test_check(app.component.hidden_selected_row_count() == 0)
    test_check(app.component.data.is_selected_key(1015))
    test_check(app.component.data.visible_key_at(0) == 1117)
    _check_histogram_projection(app.component)
    test_check(_click(app, DATA_WORKBENCH_EXPORT_SVG_ID))
    var cut_svg = _read_file(svg_path)
    test_check(cut_svg.count_codepoints() > 0)
    _write_file(csv_path, "")
    test_check(_click(app, DATA_WORKBENCH_EXPORT_CSV_ID))
    test_check(_read_file(csv_path) == selected)

    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_THRESHOLD_ID)))
    test_check(app.dispatch_with_clipboard(paste, clipboard))
    test_check(app.component.visible_row_count() == 29)
    test_check(_click(app, DATA_WORKBENCH_EXPORT_SVG_ID))
    test_check(_read_file(svg_path) != cut_svg)
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "1", 2))
    test_check(_click(app, DATA_WORKBENCH_EXPORT_SVG_ID))
    test_check(_read_file(svg_path) == cut_svg)

    # An empty threshold reports an error and preserves the last valid filter.
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_THRESHOLD_ID)))
    test_check(app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND))))
    test_check(app.dispatch_with_clipboard(cut, clipboard))
    test_check(clipboard.text == "1" and app.component.threshold_input.text == "")
    test_check(app.component.status_text() == "Filter error: threshold must be numeric")
    test_check(app.component.visible_row_count() == 38)
    test_check(app.dispatch(Event(TextInputEvent("10"))))
    test_check(app.component.visible_row_count() == 29)
    test_check(app.dispatch(Event(KeyEvent(KEY_BACKSPACE))))
    test_check(app.component.visible_row_count() == 38)


def _bin_point(mut app: App[DataWorkbenchState], index: Int) -> Point:
    var bounds = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    app.component.histogram_view.set_bounds(bounds)
    var bar = app.component.histogram_view.runtime.plot.series[0].points[index]
    var point = app.component.histogram_view.runtime.plot.screen_point(bar)
    var hit = app.component.histogram_view.runtime.hit_test(point)
    test_check(hit.found() and hit.row_key == index)
    return point


def _check_pasted_threshold() raises:
    # A copied decimal must equal the CSV value under a strict greater-than filter.
    for decimal in [String("0.72"), String("0.79")]:
        var data = WorkbenchData()
        test_check(data.load_csv(String("key,x,y\n90,1,0.5\n2,2,", decimal, "\n7,3,1\n")).accepted)
        var app = App[DataWorkbenchState](
            DataWorkbenchState(data^), Rect(0.0, 0.0, 1180.0, 820.0)
        )
        var clipboard = MemoryClipboard()
        _ = _click(app, DATA_WORKBENCH_FILTER_FIELD_ID)
        test_check(app.component.filter_field == "y")
        _ = _click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 1)
        _ = app.dispatch_with_clipboard(Event(KeyEvent(KEY_C, MOD_COMMAND)), clipboard)
        test_check(clipboard.text == decimal)
        _ = _click(app, DATA_WORKBENCH_THRESHOLD_ID)
        _ = app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND)))
        test_check(app.dispatch_with_clipboard(Event(KeyEvent(KEY_V, MOD_COMMAND)), clipboard))
        test_check(app.component.threshold_input.text == decimal)
        test_check(app.component.data.filter_threshold == app.component.data.value_at("y", 1))
        test_check(app.component.visible_row_count() == 1)
        test_check(app.component.data.visible_key_at(0) == 7)
        test_check(app.component.data.is_selected_key(2))
        test_check(app.component.hidden_selected_row_count() == 1)
        for invalid in [
            String("340282356779733661637539395458142568448"),
            String("-340282356779733661637539395458142568448"),
            String("340282356779733661637539395458142568449"),
            String("-340282356779733661637539395458142568449"),
            String("400000000000000000000000000000000000000"),
            String("-400000000000000000000000000000000000000"),
            String("1e0"),
            String(" 1"),
        ]:
            _ = app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND)))
            clipboard.copy(invalid)
            test_check(app.dispatch_with_clipboard(Event(KeyEvent(KEY_V, MOD_COMMAND)), clipboard))
            test_check(app.component.status_text() == "Filter error: threshold must be numeric")
            test_check(app.component.data.filter_threshold == app.component.data.value_at("y", 1))
            test_check(app.component.visible_row_count() == 1)
            test_check(app.component.data.visible_key_at(0) == 7)
            test_check(app.component.hidden_selected_row_count() == 1)


def _check_import_during_brush(accepted: Bool, native_drag: Bool) raises:
    var data = WorkbenchData()
    test_check(data.load_csv_text("key,x,y\n11,1,10\n22,2,20\n").accepted)
    var app = App[DataWorkbenchState](
        DataWorkbenchState(data^), Rect(0.0, 0.0, 1180.0, 820.0),
    )
    var bounds = app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID)
    var start = Point(bounds.x + 2.0, bounds.y + 2.0)
    var end = Point(bounds.x + bounds.width + 2.0, bounds.y + bounds.height + 2.0)
    var down = PointerEvent(POINTER_DOWN_KIND, start)
    down.set_modifiers(MOD_SHIFT)
    _ = app.dispatch(Event(down))
    test_check(app.component.scatter_view.runtime.brushing)
    if native_drag:
        # The native window switches to drag events after crossing its threshold.
        var middle = Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
        for kind in [DRAG_BEGIN_KIND, DRAG_UPDATE_KIND]:
            var drag = Event(DragEvent(kind, middle))
            drag.modifiers = MOD_SHIFT
            _ = app.dispatch(drag)
        test_check(app.component.scatter_view.runtime.brush_current.x == middle.x)
        test_check(app.component.scatter_view.runtime.brush_current.y == middle.y)
        test_check(app.component.selected_row_count() == 0)
    # The SVG renderer uses a temporary local origin, not a mounted resize.
    app.component._export_svg(bounds)
    test_check(app.component.svg_text().count_codepoints() > 0)
    test_check(app.component.scatter_view.runtime.brushing)
    var csv = String("key,x,y\n101,3,30\n202,4,40\n")
    if not accepted:
        csv = "key,x,y\n11,3,30\n11,4,40\n"
    test_check(app.component.load_csv_text(csv).accepted == accepted)
    app.rebuild()
    if native_drag:
        var drop = Event(DragEvent(DROP_KIND, end))
        drop.modifiers = MOD_SHIFT
        _ = app.dispatch(drop)
    else:
        _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, end)))
    test_check(app.pressed_id() == -1)
    test_check(not app.component.scatter_view.runtime.brushing)
    _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, start)))
    test_check(not app.component.scatter_view.runtime.brushing)
    test_check(app.component.selected_row_count() == (0 if accepted else 2))
    if not accepted:
        test_check(app.component.data.is_selected_key(11))
        test_check(app.component.data.is_selected_key(22))
    if accepted:
        _ = app.dispatch(Event(down))
        _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, end)))
        test_check(app.component.selected_row_count() == 2)


def _check_import_during_press(target: Int, accepted: Bool, reuse: Bool) raises:
    var data = WorkbenchData()
    test_check(data.load_csv_text("key,x,y\n11,1,10\n22,2,20\n").accepted)
    var app = App[DataWorkbenchState](
        DataWorkbenchState(data^), Rect(0.0, 0.0, 1180.0, 820.0),
    )
    var bounds = app.view.bounds_for(target)
    var point = Point(bounds.x + 2.0, bounds.y + 2.0)
    if target == DATA_WORKBENCH_SCATTER_CANVAS_ID:
        app.component.scatter_view.set_bounds(bounds)
        var first = app.component.scatter_view.runtime.plot.series[0].points[0]
        point = app.component.scatter_view.runtime.plot.screen_point(first)
    elif target == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID:
        point = _bin_point(app, 0)
    test_check(app.hit_test(point) == target)
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    var csv = String("key,x,y\n101,3,30\n202,4,40\n")
    if reuse:
        csv = "key,x,y\n11,3,30\n22,4,40\n"
    if not accepted:
        csv = "key,x,y\n11,3,30\n11,4,40\n"
    test_check(app.component.load_csv_text(csv).accepted == accepted)
    app.rebuild()
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    if accepted:
        test_check(app.component.selected_row_count() == 0)
        test_check(app.component.scatter_view.selected_count() == 0)
        test_check(app.component.histogram_view.selected_count() == 0)
        _ = _click_point(app, point)
    test_check(app.component.selected_row_count() == 1)
    test_check(app.component.data.is_selected_key(11 if reuse or not accepted else 101))


def _check_histogram_remap_during_press(change_field: Bool, mods: Int) raises:
    var csv = String("key,x,y,z\n")
    for i in range(18):
        csv += String(100 + i, ",", i, ",", i, ",", 17 - i, "\n")
    var data = WorkbenchData()
    test_check(data.load_csv_text(csv).accepted)
    var app = App[DataWorkbenchState](
        DataWorkbenchState(data^), Rect(0, 0, 1180, 820)
    )
    var anchor = _bin_point(app, 0)
    var bar = app.component.histogram_view.runtime.plot.series[0].points[0]
    bar.x = bar.x2
    bar.y = 0
    var corner = app.component.histogram_view.runtime.plot.screen_point(bar)
    var point = Point((anchor.x + corner.x) / 2, (anchor.y + corner.y) / 2)
    test_check(app.hit_test(point) == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    test_check(app.component._painted_histogram_bin(point) == 0)
    test_check(app.component.histogram_bin_by_key.get(100, -1) == 0)
    var down = PointerEvent(POINTER_DOWN_KIND, point)
    var up = PointerEvent(POINTER_UP_KIND, point)
    down.set_modifiers(mods)
    up.set_modifiers(mods)
    _ = app.dispatch(Event(down))
    if change_field:
        test_check(app.dispatch(Event(SemanticActionEvent(
            DATA_WORKBENCH_Y_FIELD_ID, ACTION_PRESS
        ))))
    else:
        test_check(app.resize(Rect(0, 0, 1020, 760)))
    test_check(app.pressed_id() == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    _ = app.dispatch(Event(up))
    var header = String("key,x,y,z\n")
    test_check(app.component.data.export_selected_csv() == header)
    _ = _click_point(app, point, mods)
    # At the new width the same point is in bin 3. Changing Y instead
    # reverses the rows, so the first bin now represents the last row.
    var row = String("117,17.0,17.0,0.0\n" if change_field else "103,3.0,3.0,14.0\n")
    test_check(app.component.data.export_selected_csv() == header + row)


def _check_histogram_filter_during_press(accepted: Bool, mods: Int) raises:
    var data = WorkbenchData()
    test_check(data.load_csv_text("key,x,y\n11,1,0\n22,2,10\n33,3,20\n").accepted)
    var app = App[DataWorkbenchState](
        DataWorkbenchState(data^), Rect(0, 0, 1180, 820)
    )
    if accepted:
        test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    var anchor = _bin_point(app, 0)
    var bar = app.component.histogram_view.runtime.plot.series[0].points[0]
    bar.x = bar.x2
    bar.y = 0
    var corner = app.component.histogram_view.runtime.plot.screen_point(bar)
    var point = Point((anchor.x + corner.x) / 2, (anchor.y + corner.y) / 2)
    test_check(app.hit_test(point) == DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    test_check(app.component._painted_histogram_bin(point) == 0)
    test_check(app.component.histogram_bin_by_key.get(11, -1) == 0)
    var down = PointerEvent(POINTER_DOWN_KIND, point)
    var up = PointerEvent(POINTER_UP_KIND, point)
    down.set_modifiers(mods)
    up.set_modifiers(mods)
    _ = app.dispatch(Event(down))
    var text = String("1.5" if accepted else "invalid")
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, text, 4))
    test_check(app.component._painted_histogram_bin(point) == 0)
    if accepted:
        test_check(app.component.histogram_bin_by_key.get(22, -1) == 0)
        test_check(app.component.data.hidden_selected_count() == 1)
    else:
        test_check(app.component.selected_row_count() == 0)
    _ = app.dispatch(Event(up))
    var first = String("key,x,y\n11,1.0,0.0\n")
    test_check(app.component.data.export_selected_csv() == first)
    if accepted:
        _ = _click_point(app, point, mods)
        test_check(app.component.data.export_selected_csv() == first + "22,2.0,10.0\n")


def _check_import_during_presses() raises:
    for native_drag in [False, True]:
        _check_import_during_brush(True, native_drag)
        _check_import_during_brush(False, native_drag)
    for target in [
        DATA_WORKBENCH_TABLE_ROW_BASE,
        DATA_WORKBENCH_SCATTER_CANVAS_ID,
        DATA_WORKBENCH_HISTOGRAM_CANVAS_ID,
    ]:
        _check_import_during_press(target, True, False)
        _check_import_during_press(target, True, True)
        _check_import_during_press(target, False, False)


def _check_histogram_clicks() raises:
    var data = WorkbenchData()
    var csv = "key,x,y\n90,0,9\n41,4,2\n7,3,2\n58,5,\n33,2,0\n81,1,18\n96,6,10\n"
    test_check(data.load_csv(csv).accepted)
    var app = App[DataWorkbenchState](DataWorkbenchState(data), Rect(0, 0, 1180, 820))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "0", 4))
    test_check(app.component.data.visible_key_at(0) == 81)
    test_check(app.component.hidden_selected_row_count() == 1)
    # Select one of two members of bin 2 and a row with missing Y.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 1))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 3))
    var hidden = "key,x,y\n90,0.0,9.0\n"
    var partial = hidden + "41,4.0,2.0\n58,5.0,\n"
    var full = hidden + "41,4.0,2.0\n7,3.0,2.0\n"
    var pair = _bin_point(app, 2)
    var single = _bin_point(app, 10)
    var bounds = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    var miss = Point(bounds.x + 2, bounds.y + 2)
    test_check(not app.component.histogram_view.runtime.hit_test(miss).found())
    var version = app.component.data.selected.version
    _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, pair)))
    _ = _click_point(app, miss, MOD_SHIFT)
    var empty = _bin_point(app, 5)
    _ = _click_point(app, empty, MOD_SHIFT)
    test_check(app.component.data.selected.version == version)
    test_check(app.component.data.export_selected_csv() == partial)
    test_check(app.component.histogram_view.runtime.selection().keys == [2])

    _ = _click_point(app, single, MOD_SHIFT)
    test_check(app.component.data.export_selected_csv() == partial + "96,6.0,10.0\n")
    _ = _click_point(app, single, MOD_SHIFT)
    test_check(app.component.data.export_selected_csv() == partial)
    _ = _click_point(app, pair, MOD_SHIFT)
    test_check(app.component.data.export_selected_csv() == hidden + "58,5.0,\n")
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 1))
    _ = _click_point(app, pair)
    test_check(app.component.data.export_selected_csv() == full)
    version = app.component.data.selected.version
    _ = _click_point(app, pair)
    test_check(app.component.data.selected.version == version)
    _ = _click_point(app, single)
    test_check(app.component.data.export_selected_csv() == hidden + "96,6.0,10.0\n")

    # Removing the last highlighted bin leaves missing Y selected. A plain
    # miss must clear visible rows even when no bin was highlighted.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 3))
    _ = _click_point(app, single, MOD_SHIFT)
    test_check(app.component.data.export_selected_csv() == hidden + "58,5.0,\n")
    # A click well inside the painted bar is outside the generic point hit
    # radius. It must still select the two members, not clear visible rows.
    var bar = app.component.histogram_view.runtime.plot.series[0].points[2]
    bar.x = bar.x2
    bar.y = 0
    var corner = app.component.histogram_view.runtime.plot.screen_point(bar)
    var inside = Point((pair.x + corner.x) / 2, pair.y + (corner.y - pair.y) / 4)
    test_check(corner.y - pair.y > 32)
    test_check(not app.component.histogram_view.runtime.hit_test(inside).found())
    _ = _click_point(app, inside)
    test_check(app.component.data.export_selected_csv() == full)
    _ = _click_point(app, inside, MOD_SHIFT)
    test_check(app.component.data.export_selected_csv() == hidden)
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 3))
    test_check(app.component.data.export_selected_csv() == hidden + "58,5.0,\n")
    _ = _click_point(app, miss)
    test_check(app.component.data.export_selected_csv() == hidden)
    test_check(not app.component.load_csv_text("x,y\n1,bad\n").accepted)
    test_check(_click(app, DATA_WORKBENCH_CLEAR_FILTER_ID))
    test_check(app.component.hidden_selected_row_count() == 0)
    test_check(app.component.data.export_selected_csv() == hidden)
    # Same-size replacement moves key 7 to a different bin.
    test_check(app.component.load_csv_text(csv.replace("7,3,2", "7,3,10")).accepted)
    app.rebuild()
    test_check(app.component.data.export_selected_csv() == "key,x,y\n")
    test_check(app.component.histogram_view.runtime.selection().count() == 0)
    test_check(app.component.scatter_view.runtime.selection().count() == 0)
    pair = _bin_point(app, 2)
    _ = _click_point(app, pair)
    test_check(app.component.data.export_selected_csv() == "key,x,y\n41,4.0,2.0\n")
    empty = _bin_point(app, 5)
    _ = _click_point(app, empty)
    test_check(app.component.data.export_selected_csv() == "key,x,y\n")
    test_check(app.component.histogram_view.runtime.selection().count() == 0)


def _check_narrow_histogram(overlap: Bool, shift: Bool) raises:
    var csv = "key,x,y\n90,0,9\n41,4,100000008\n7,3,100000000\n81,1,100000016\n58,5,\n"
    var index = 9
    var expected = 41
    if overlap:
        csv = "key,x,y\n90,0,9\n41,4,100000016\n7,3,100000016\n96,6,100000024\n33,2,100000000\n81,1,100000088\n58,5,\n"
        index = 4
        expected = 96
    var data = WorkbenchData()
    test_check(data.load_csv(csv).accepted)
    var app = App[DataWorkbenchState](DataWorkbenchState(data), Rect(0, 0, 1180, 820))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "0", 4))
    var missing = data.source_index_for_key(58)
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + missing))
    test_check(app.component.data.is_selected_key(58))
    test_check(app.component.hidden_selected_row_count() == 1)
    var bounds = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    app.component.histogram_view.set_bounds(bounds)
    ref plot = app.component.histogram_view.runtime.plot
    var bar = plot.series[0].points[index]
    var top = plot.screen_point(bar)
    bar.x = bar.x2
    bar.y = 0
    var edge = plot.screen_point(bar)
    var width = max(Float32(1), edge.x - top.x)
    if overlap:
        var rear = plot.series[0].points[index - 1]
        var rear_top = plot.screen_point(rear)
        test_check(rear_top.x == top.x and rear.y >= plot.series[0].points[index].y)
        # A collapsed bin still paints one pixel. Click inside both bars
        # even when the front bin extends beyond that shared pixel.
        rear.x = rear.x2
        width = min(width, max(Float32(1), plot.screen_point(rear).x - rear_top.x))
    else:
        test_check(edge.x == top.x)
    var inside = Point(top.x + width / 2, (top.y + edge.y) / 2)
    _ = _click_point(app, inside, MOD_SHIFT if shift else 0)
    test_check(data.select_key(90))
    test_check(data.select_key(expected))
    if shift:
        test_check(data.select_key(58))
    test_check(app.component.data.export_selected_csv() == data.export_selected_csv())
    test_check(app.component.histogram_view.runtime.selection().keys == [index])


def _check_files(root: String) raises:
    _check_threshold_edits(root)
    _check_workbench(root)


def main() raises:
    check_in_temporary_directory(_check_files)


def _check_workbench(root: String) raises:
    _check_sort_dependency()
    _check_pasted_threshold()
    _check_import_during_presses()
    for mods in [0, MOD_SHIFT]:
        _check_histogram_filter_during_press(True, mods)
        _check_histogram_filter_during_press(False, mods)
        _check_histogram_remap_during_press(True, mods)
        _check_histogram_remap_during_press(False, mods)
    _check_histogram_clicks()
    for overlap in [False, True]:
        _check_narrow_histogram(overlap, False)
        _check_narrow_histogram(overlap, True)
    # Explicit CSV keys preserve source identity across the batched plot path.
    var keyed = WorkbenchData()
    var loaded = keyed.load_csv("key,x,y\n90,1,2\n2,2,8\n400000,3,5\n7,4,1\n")
    test_check(loaded.accepted)
    test_check(keyed.select_key(90))
    test_check(keyed.select_key(400000))
    test_check(keyed.set_filter("y", 3.0))
    test_check(keyed.sort_visible("y"))
    test_check(keyed.visible_key_at(0) == 400000)
    var keyed_state = DataWorkbenchState(keyed)
    _check_histogram_projection(keyed_state)
    test_check(keyed_state.scatter_view.data.key_at(0) == 2)
    test_check(keyed_state.scatter_view.data.key_at(1) == 400000)
    test_check(keyed_state.scatter_view.data.row_count() == 2)
    test_check(keyed_state.data.hidden_selected_count() == 1)
    test_check(keyed_state.data.export_selected_csv() == "key,x,y\n90,1.0,2.0\n400000,3.0,5.0\n")
    var app = App[DataWorkbenchState](
        DataWorkbenchState(),
        Rect(0.0, 0.0, 1180.0, 820.0),
    )

    # The full retained view and semantic tree mount before any interaction.
    test_check(app.view.is_valid())
    test_check(app.component.total_row_count() == 48)
    test_check(app.component.visible_row_count() == 48)
    test_check(app.component.selected_row_count() == 0)
    test_check(app.view.bounds_for(DATA_WORKBENCH_PLOT_ROW_ID).width > 0.0)
    test_check(app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID).width > 0.0)
    test_check(app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID).width > 0.0)
    test_check(app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID).height >= 150.0)
    test_check(app.accessibility().count() > 10)
    test_check(app.component.status_text().count_codepoints() > 0)

    # Field controls cycle through numeric fields while keeping x/y distinct.
    test_check(_click(app, DATA_WORKBENCH_X_FIELD_ID))
    test_check(app.component.x_field == "time")
    test_check(_click(app, DATA_WORKBENCH_Y_FIELD_ID))
    test_check(app.component.y_field == "value")
    _check_histogram_projection(app.component)
    test_check(_click(app, DATA_WORKBENCH_FILTER_FIELD_ID))
    test_check(app.component.filter_field == "size")

    # Select and deselect a table row by its mounted virtualized row control.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(app.component.selected_row_count() == 1)
    test_check(app.component.data.is_selected_key(0))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(app.component.selected_row_count() == 0)

    # The table owns its own scroll state and preserves it through resize.
    var table_bounds = app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID)
    var table_point = Point(table_bounds.x + 20.0, table_bounds.y + 20.0)
    _check_plot_frame(app, 2)

    # Focused text and explicitly addressed edits both leave plot output current.
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_IMPORT_PATH_ID)))
    test_check(app.dispatch(Event(TextInputEvent("local.csv"))))
    _check_plot_frame(app, 0)
    _ = app.dispatch(Event(FocusEvent(DATA_WORKBENCH_THRESHOLD_ID)))
    test_check(_replace_text(app, DATA_WORKBENCH_IMPORT_PATH_ID, "other.csv", 9))
    test_check(app.component.import_path_input.text == "other.csv")
    _check_plot_frame(app, 0)
    test_check(app.dispatch(Event(SemanticActionEvent(DATA_WORKBENCH_IMPORT_ID, ACTION_PRESS))))
    test_check(app.component.total_row_count() == 48)
    _check_plot_frame(app, 0)
    _ = app.tick(1.0 / 60.0)
    _check_plot_frame(app, 0)

    # A real table scroll keeps the linked data and both plot models intact.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    _check_plot_frame(app, 2)
    var scatter_selection_before = app.component.scatter_view.runtime.selection()
    var histogram_selection_before = app.component.histogram_view.runtime.selection()
    var scatter_revision_before = app.component.scatter_view.runtime.plot.revision
    var histogram_revision_before = app.component.histogram_view.runtime.plot.revision
    test_check(app.component.data.selected_count() == 1)
    test_check(app.component.data.is_selected_key(0))
    test_check(scatter_selection_before.count() == 1)
    test_check(histogram_selection_before.count() == 1)
    var table_scroll_event = Event(ScrollEvent(table_point, Point(0.0, 120.0)))
    test_check(
        app.dispatch(table_scroll_event)
    )
    _check_plot_frame(app, 0)
    test_check(app.component.table_scroll_offset() > 0.0)
    test_check(app.component.data.selected_count() == 1)
    test_check(app.component.data.is_selected_key(0))
    var scatter_selection_after = app.component.scatter_view.runtime.selection()
    var histogram_selection_after = app.component.histogram_view.runtime.selection()
    test_check(
        app.component.scatter_view.runtime.plot.revision == scatter_revision_before
    )
    test_check(
        app.component.histogram_view.runtime.plot.revision == histogram_revision_before
    )
    test_check(scatter_selection_after.count() == scatter_selection_before.count())
    test_check(scatter_selection_after.key_at(0) == scatter_selection_before.key_at(0))
    test_check(
        histogram_selection_after.count() == histogram_selection_before.count()
    )
    test_check(
        histogram_selection_after.key_at(0) == histogram_selection_before.key_at(0)
    )
    var deselect_row_event = Event(
        SemanticActionEvent(DATA_WORKBENCH_TABLE_ROW_BASE, ACTION_PRESS)
    )
    test_check(app.dispatch(deselect_row_event))
    test_check(app.component.selected_row_count() == 0)
    var old_table_offset = app.component.table_scroll_offset()
    test_check(app.resize(Rect(0.0, 0.0, 1020.0, 760.0)))
    _check_plot_frame(app, 2)
    test_check(app.component.table_scroll_offset() == old_table_offset)
    test_check(app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID).height >= 150.0)
    var reset_table_bounds = app.view.bounds_for(DATA_WORKBENCH_TABLE_PORTAL_ID)
    var reset_table_point = Point(reset_table_bounds.x + 20.0, reset_table_bounds.y + 20.0)
    test_check(
        app.dispatch(Event(ScrollEvent(reset_table_point, Point(0.0, -10000.0))))
    )
    test_check(app.component.table_scroll_offset() == 0.0)

    # Filter by the selected filter field and keep a hidden row selected.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(app.component.selected_row_count() == 1)
    test_check(_replace_text(app, DATA_WORKBENCH_THRESHOLD_ID, "6.0", 4))
    test_check(app.component.visible_row_count() < app.component.total_row_count())
    test_check(app.component.hidden_selected_row_count() == 1)
    _check_histogram_projection(app.component)
    test_check(_click(app, DATA_WORKBENCH_CLEAR_FILTER_ID))
    _check_histogram_projection(app.component)
    test_check(app.component.visible_row_count() == app.component.total_row_count())
    test_check(app.component.selected_row_count() == 1)
    test_check(app.component.hidden_selected_row_count() == 0)
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(app.component.selected_row_count() == 0)

    _check_plot_frame(app, 2)

    # Sorting changes the virtual table's order. Both source-ordered plots
    # should still be able to draw from their existing base packets.
    _ = app.component.scatter_view.runtime.build_render_packet()
    _ = app.component.histogram_view.runtime.build_render_packet()
    var scatter_builds = app.component.scatter_view.runtime.packet_rebuilds()
    var histogram_builds = app.component.histogram_view.runtime.packet_rebuilds()
    test_check(_click(app, DATA_WORKBENCH_SORT_ID))
    _check_plot_frame(app, 0)
    test_check(app.component.sort_descending)
    _check_histogram_projection(app.component)
    test_check(
        app.component.data.visible_value_at("value", 0)
        >= app.component.data.visible_value_at("value", 1)
    )
    test_check(app.component.data.visible_key_at(0) == 12)
    test_check(app.component.data.visible_key_at(1) == 29)
    test_check(app.view.bounds_for(
        DATA_WORKBENCH_TABLE_ROW_BASE + app.component.data.visible_source_index_at(0)
    ).height > 0.0)
    _ = app.component.scatter_view.runtime.build_render_packet()
    _ = app.component.histogram_view.runtime.build_render_packet()
    test_check(app.component.scatter_view.runtime.packet_rebuilds() == scatter_builds)
    test_check(app.component.histogram_view.runtime.packet_rebuilds() == histogram_builds)
    # The same focused button also handles the keyboard activation path.
    test_check(app.dispatch(Event(KeyEvent(KEY_ENTER))))
    test_check(not app.component.sort_descending)
    # Accessibility activation routes through the same App event contract.
    test_check(
        app.dispatch(
            Event(SemanticActionEvent(DATA_WORKBENCH_SORT_ID, ACTION_PRESS))
        )
    )
    test_check(app.component.sort_descending)

    # Other semantic actions and unrelated keys cannot activate this button.
    test_check(not app.dispatch(
        Event(SemanticActionEvent(DATA_WORKBENCH_SORT_ID, ACTION_INCREMENT))
    ))
    test_check(not app.dispatch(Event(KeyEvent(KEY_F2))))
    test_check(not app.dispatch(Event(SemanticActionEvent(-2, ACTION_PRESS))))
    test_check(app.component.sort_descending)
    test_check(app.dispatch(Event(KeyEvent(KEY_SPACE))))
    test_check(not app.component.sort_descending)
    test_check(app.dispatch(Event(KeyEvent(KEY_ENTER, MOD_SHIFT))))
    test_check(app.component.sort_descending)

    # Import through the bounded native-file action using sparse stable keys.
    # The missing y value also exercises the table/plot validity contract.
    var import_path = root + "/input.csv"
    var selected_path = String(import_path, ".selected.csv")
    var svg_path = String(import_path, ".scatter.svg")
    var sparse_csv = "key,x,y\n1000,1,\n2000,2,5\n"
    _write_file(import_path, sparse_csv)
    test_check(_replace_text(app, DATA_WORKBENCH_IMPORT_PATH_ID, import_path, 9))
    test_check(
        app.dispatch(
            Event(SemanticActionEvent(DATA_WORKBENCH_IMPORT_ID, ACTION_PRESS))
        )
    )
    _check_plot_frame(app, 2)
    test_check(app.component.total_row_count() == 2)
    test_check(app.component.data.key_at(0) == 1000)
    test_check(app.component.data.key_at(1) == 2000)
    _check_histogram_projection(app.component)
    test_check(not app.component.data.value_is_valid("y", 0))
    test_check(app.component.data.value_is_valid("y", 1))
    test_check(app.component.x_field == "x")
    test_check(app.component.y_field == "y")

    # A focused table row copies the selected Y value through the host
    # clipboard boundary, including the explicit missing-value label.
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    var missing_clipboard = MemoryClipboard()
    test_check(
        not app.dispatch_with_clipboard(
            Event(KeyEvent(KEY_C, MOD_COMMAND)),
            missing_clipboard,
        )
    )
    test_check(missing_clipboard.text == "missing")
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 1))
    var numeric_clipboard = MemoryClipboard()
    test_check(
        not app.dispatch_with_clipboard(
            Event(KeyEvent(KEY_C, MOD_COMMAND)),
            numeric_clipboard,
        )
    )
    test_check(numeric_clipboard.text == "5.0")
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE))
    test_check(_click(app, DATA_WORKBENCH_TABLE_ROW_BASE + 1))
    test_check(app.component.selected_row_count() == 0)
    _check_plot_frame(app, 2)

    # Clicking the only valid scatter observation selects its sparse key.
    var scatter_bounds = app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID)
    var histogram_bounds = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    app.component.scatter_view.set_bounds(scatter_bounds)
    app.component.histogram_view.set_bounds(histogram_bounds)
    var scatter_point = app.component.scatter_view.runtime.plot.series[0].points[0]
    var scatter_position = app.component.scatter_view.runtime.plot.screen_point(scatter_point)
    # Hover changes one plot layer and leaves its sibling retained.
    test_check(app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, scatter_position))))
    _check_plot_frame(app, 1)
    _check_plot_frame(app, 0)
    test_check(_click_point(app, scatter_position))
    _check_plot_frame(app, 2)
    test_check(app.component.selected_row_count() == 1)
    test_check(app.component.data.is_selected_key(2000))
    var histogram_selection = app.component.histogram_view.runtime.selection()
    test_check(histogram_selection.count() == 1)
    test_check(histogram_selection.key_at(0) >= 0)
    test_check(histogram_selection.key_at(0) < 18)
    test_check(histogram_selection.key_at(0) != 1000)
    test_check(histogram_selection.key_at(0) != 2000)

    # Selecting the synthetic histogram bin maps back to the sparse row key;
    # it must never be treated as the observation's stable key.
    var histogram_point = app.component.histogram_view.runtime.plot.series[0].points[0]
    var found_histogram_point = False
    for index in range(app.component.histogram_view.runtime.plot.series[0].count()):
        var candidate = app.component.histogram_view.runtime.plot.series[0].points[index]
        if candidate.y > 0.0:
            histogram_point = candidate
            found_histogram_point = True
            break
    test_check(found_histogram_point)
    test_check(_click_point(
        app,
        app.component.histogram_view.runtime.plot.screen_point(histogram_point),
    ))
    test_check(app.component.data.is_selected_key(2000))
    test_check(app.component.selected_row_count() == 1)

    # Export actions update their in-memory values and write the host files.
    test_check(_click(app, DATA_WORKBENCH_EXPORT_CSV_ID))
    test_check(app.component.selected_csv_text().count_codepoints() > 0)
    test_check(_read_file(selected_path) == app.component.selected_csv_text())
    test_check(_click(app, DATA_WORKBENCH_IMPORT_PATH_ID))
    test_check(app.dispatch(Event(KeyEvent(KEY_A, MOD_COMMAND))))
    var clipboard = MemoryClipboard()
    test_check(
        not app.dispatch_with_clipboard(
            Event(KeyEvent(KEY_C, MOD_COMMAND)),
            clipboard,
        )
    )
    test_check(clipboard.text == import_path)
    test_check(_click(app, DATA_WORKBENCH_EXPORT_SVG_ID))
    test_check(app.component.svg_text().count_codepoints() > 0)
    test_check(_read_file(svg_path).count_codepoints() > 0)

    # A one-column import has a valid y fallback and preserves missing cells.
    var one_column = app.component.load_csv_text("only\nnull\n2\n")
    test_check(one_column.accepted)
    app.rebuild()
    test_check(app.component.total_row_count() == 2)
    test_check(app.component.x_field == "only")
    test_check(app.component.y_field == "only")
    test_check(not app.component.data.value_is_valid("only", 0))
    test_check(app.component.data.value_is_valid("only", 1))

    # A malformed replacement reports an error while retaining the old data.
    var old_rows = app.component.total_row_count()
    var rejected = app.component.load_csv_text("only\nnot-a-number\n")
    test_check(not rejected.accepted)
    _check_histogram_projection(app.component)
    test_check(app.component.total_row_count() == old_rows)
    test_check(app.component.status_text().count_codepoints() > 0)
    app.rebuild()

    var final_scene = app.component.combined_scene(
        app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID),
        app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID),
    )
    test_check(len(final_scene.commands) > 0)
    var copied = DataWorkbenchState(copy=app.component)
    var stale_key = PlotSelection()
    _ = stale_key.add(2000)
    test_check(copied._histogram_selection_for_observations(stale_key).count() == 0)
    var equal = app.component.load_csv_text("key,x,y\n1,2,4\n5,3,4\n")
    test_check(equal.accepted)
    _check_histogram_projection(app.component)
    var missing = app.component.load_csv_text("key,x,y\n1,1,null\n")
    test_check(missing.accepted)
    _check_histogram_projection(app.component)
    _check_histogram_projection(copied)

    # Mounted rows always reflect the model after filtering, axis changes,
    # replacing the dataset with the same row count, and selection changes.
    var mounted = App[DataWorkbenchState](
        DataWorkbenchState(),
        Rect(0.0, 0.0, 1180.0, 820.0),
    )
    var first_rows = mounted.component.load_csv_text(
        "key,x,y,z\n11,1,10,100\n22,2,,200\n33,3,30,\n44,4,40,400\n"
    )
    test_check(first_rows.accepted)
    mounted.rebuild()
    test_check(mounted.component.total_row_count() == 4)
    _check_mounted_workbench_rows(mounted)

    test_check(_replace_text(mounted, DATA_WORKBENCH_THRESHOLD_ID, "2.5", 3))
    test_check(mounted.component.visible_row_count() == 2)
    _check_mounted_workbench_rows(mounted)
    test_check(_click(mounted, DATA_WORKBENCH_TABLE_ROW_BASE + 2))
    test_check(mounted.component.data.is_selected_key(33))
    _check_mounted_workbench_rows(mounted)

    test_check(_replace_text(mounted, DATA_WORKBENCH_THRESHOLD_ID, "0.5", 3))
    test_check(mounted.component.visible_row_count() == 4)
    _check_mounted_workbench_rows(mounted)
    test_check(_click(mounted, DATA_WORKBENCH_X_FIELD_ID))
    test_check(mounted.component.x_field == "z")
    _check_mounted_workbench_rows(mounted)

    var replacement_rows = mounted.component.load_csv_text(
        "key,x,y,z\n101,4,,14\n202,3,23,24\n303,,33,34\n404,1,43,\n"
    )
    test_check(replacement_rows.accepted)
    mounted.rebuild()
    test_check(mounted.component.total_row_count() == 4)
    test_check(mounted.component.data.selected_count() == 0)
    test_check(mounted.component.data.key_at(0) == 101)
    _check_mounted_workbench_rows(mounted)
    test_check(_click(mounted, DATA_WORKBENCH_TABLE_ROW_BASE + 1))
    test_check(mounted.component.data.is_selected_key(202))
    _check_mounted_workbench_rows(mounted)
    # A host can fill a missing cell in the model before the next filter event.
    var y_column = mounted.component.data.field_index("y")
    mounted.component.data.values[y_column] = 77.0
    mounted.component.data.valid[y_column] = True
    test_check(_replace_text(mounted, DATA_WORKBENCH_THRESHOLD_ID, "0.5", 3))
    _check_mounted_workbench_rows(mounted)
    print("Moxi data-workbench integration test passed")
