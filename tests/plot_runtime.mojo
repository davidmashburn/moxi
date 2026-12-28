"""Interactive plot runtime contract test."""

from std.collections import List
from moxi import (
    CLICK_KIND,
    ClickEvent,
    Color,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    Event,
    KEY_ENTER,
    KEY_LEFT,
    KEY_SPACE,
    KeyEvent,
    MOD_OPTION,
    MOD_SHIFT,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    PlotSelection,
    Point,
    PointerEvent,
    Rect,
    ScrollEvent,
    test_check,
)
from moxi_plot import PlotRuntime
from moxi_plot.plot_point import PlotSelectionPolicy
from moxi_plot.plot_data import PlotDataTable
from moxi_plot.plot_marks import PLOT_BULLET, PLOT_CANDLESTICK, PLOT_GROUPED_BAR, PLOT_STACKED_BAR
from moxi_plot.plot_marks import PLOT_ERROR_BAR, PLOT_INTERVAL, PLOT_LOLLIPOP, PLOT_TICK
from moxi_plot.plot_marks import PLOT_SCATTER, PLOT_DOT, PLOT_BUBBLE
from moxi_plot.plot_marks import PLOT_BAR, PLOT_COLUMN, PLOT_HISTOGRAM
from moxi_plot.plot_marks import PLOT_RECT, PLOT_HEATMAP, PLOT_HEXBIN, PLOT_RULE, PLOT_TEXT
from moxi_plot.plot_marks import PLOT_AREA, PLOT_BAND
from moxi_plot.plot_marks import PLOT_LINE, PLOT_STEP, PLOT_ECDF, PLOT_DENSITY, PLOT_REGRESSION
from moxi_plot.plotting import SelectedMarkers
from moxi_plot.plot_spec import PlotSpec
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_view import PlotView


def _check_line_anchor_visibility():
    for kind in [PLOT_LINE, PLOT_STEP, PLOT_ECDF, PLOT_DENSITY, PLOT_REGRESSION]:
        var runtime = PlotRuntime(Rect(0, 0, 640, 480))
        var back = runtime.plot.add_series("back", Color(1, 0, 0, 1), kind)
        var front = runtime.plot.add_series("front", Color(0, 1, 0, 0), kind)
        for i in range(3):
            var y = Float32(2 if i == 1 else 1)
            test_check(runtime.plot.add_point_with_key(back, Float32(i + 1), y, 101 + i))
            test_check(runtime.plot.add_point_with_key(front, Float32(i + 1), y, 201 + i))
        runtime.plot.fit_to_data()
        var first = runtime.plot.screen_point(runtime.plot.series[0].points[0])
        var middle = runtime.plot.screen_point(runtime.plot.series[0].points[1])
        var last = runtime.plot.screen_point(runtime.plot.series[0].points[2])
        test_check(runtime.plot.hit_test(first, 0).row_key == 101)
        test_check(runtime.hit_test(first, 0).row_key == 101)
        # Each segment is styled by its destination, including at its start.
        test_check(runtime.plot.set_point_color(front, 1, Color(0, 1, 0, 0.25)))
        test_check(runtime.plot.hit_test(first, 0).row_key == 201)
        test_check(runtime.hit_test(first, 0).row_key == 201)
        test_check(runtime.hit_test(middle, 0).row_key == 202)
        test_check(runtime.hit_test(last, 0).row_key == 103)
        runtime.plot.series[1].points[1].opacity = 0
        test_check(runtime.plot.set_point_color(front, 2, Color(0, 1, 0, 1)))
        test_check(runtime.hit_test(first, 0).row_key == 101)
        test_check(runtime.plot.hit_test(middle, 0).row_key == 202)
        test_check(runtime.hit_test(middle, 0).row_key == 202)
        test_check(runtime.hit_test(last, 0).row_key == 203)
        # No segment connects adjacent points in different panels.
        runtime.plot.series[1].points[2].facet_value = "other"
        test_check(runtime.plot.hit_test(middle, 0).row_key == 102)
        test_check(runtime.hit_test(middle, 0).row_key == 102)
        runtime.plot.series[1].points[2].facet_value = ""
        runtime.plot.series[1].points[2].facet_column_value = "other"
        test_check(runtime.hit_test(middle, 0).row_key == 102)
        # Isolated points retain their own style and source identity.
        test_check(runtime.hit_test(last, 0).row_key == 203)
        runtime.plot.series[1].points[2].facet_column_value = ""
        test_check(runtime.plot.set_series_opacity(front, 0))
        test_check(runtime.hit_test(middle, 0).row_key == 102)
        test_check(runtime.plot.hit_test(last, 0).row_key == 103)


def _check_fill_anchor_visibility():
    for kind in [PLOT_AREA, PLOT_BAND]:
        var runtime = PlotRuntime(Rect(0, 0, 640, 480))
        var back = runtime.plot.add_series("back", Color(1, 0, 0, 1), kind)
        var front = runtime.plot.add_series("front", Color(0, 1, 0, 1), kind)
        for i in range(3):
            var y = Float32(2 if i == 1 else 1)
            test_check(runtime.plot.add_point_with_key(back, Float32(i + 1), y, 101 + i))
            test_check(runtime.plot.add_point_with_key(front, Float32(i + 1), y, 201 + i))
        runtime.plot.fit_to_data()
        var anchor = runtime.plot.screen_point(runtime.plot.series[0].points[1])
        # An area has one fill. Row overrides cannot hide or revive it.
        test_check(runtime.plot.set_point_color(front, 1, Color(0, 1, 0, 0)))
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 202)
        test_check(runtime.hit_test(anchor, 0).row_key == 202)
        runtime.plot.series[1].points[0].opacity = 0
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 102)
        test_check(runtime.hit_test(anchor, 0).row_key == 102)
        runtime.plot.series[1].points[0].opacity = 0.25
        test_check(runtime.hit_test(anchor, 0).row_key == 202)
        test_check(runtime.plot.set_series_opacity(front, 0))
        test_check(runtime.hit_test(anchor, 0).row_key == 102)
        test_check(runtime.plot.set_series_opacity(front, 1))
        runtime.plot.series[1].color = Color(0, 1, 0, 0)
        test_check(runtime.plot.set_point_color(front, 1, Color(0, 1, 0, 1)))
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 102)
        test_check(runtime.hit_test(anchor, 0).row_key == 102)


def _check_row_anchor_visibility():
    for kind in [
        PLOT_GROUPED_BAR, PLOT_STACKED_BAR, PLOT_CANDLESTICK,
        PLOT_ERROR_BAR, PLOT_INTERVAL, PLOT_LOLLIPOP, PLOT_TICK,
        PLOT_SCATTER, PLOT_DOT, PLOT_BUBBLE,
        PLOT_RECT, PLOT_HEATMAP, PLOT_HEXBIN, PLOT_RULE, PLOT_TEXT,
        PLOT_BAR, PLOT_COLUMN, PLOT_HISTOGRAM,
    ]:
        var runtime = PlotRuntime(Rect(0, 0, 400, 320))
        var back = runtime.plot.add_series("back", Color(1, 0, 0, 1), kind)
        var front = runtime.plot.add_series("front", Color(0, 1, 0, 0), kind)
        test_check(runtime.plot.add_point_with_key(back, 1, 2, 101))
        test_check(runtime.plot.add_point_with_key(front, 1, 2, 202))
        runtime.plot.fit_to_data()
        var anchor = runtime.plot.screen_point(runtime.plot.series[0].points[0])
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 101)
        test_check(runtime.hit_test(anchor, 0).row_key == 101)

        # The point override wins over the transparent series color.
        test_check(runtime.plot.set_point_color(front, 0, Color(0, 1, 0, 0.5)))
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 202)
        test_check(runtime.hit_test(anchor, 0).row_key == 202)
        test_check(runtime.plot.set_series_opacity(front, 0))
        test_check(runtime.plot.hit_test(anchor, 0).row_key == 101)
        test_check(runtime.hit_test(anchor, 0).row_key == 101)
        test_check(runtime.plot.set_series_visible(back, False))
        test_check(not runtime.plot.hit_test(anchor, 0).found())
        test_check(not runtime.hit_test(anchor, 0).found())


def _check_painted_marker_visibility():
    for kind in [PLOT_SCATTER, PLOT_DOT, PLOT_BUBBLE]:
        var runtime = PlotRuntime(Rect(0, 0, 400, 320))
        runtime.click_painted_circles = True
        var back = runtime.plot.add_series("back", Color(1, 0, 0, 1), kind)
        var front = runtime.plot.add_series("front", Color(0, 1, 0, 0), kind)
        test_check(runtime.plot.add_point_with_key(back, 1, 2, 101))
        test_check(runtime.plot.add_point_with_key(front, 1, 2, 202))
        runtime.plot.fit_to_data()
        var anchor = runtime.plot.screen_point(runtime.plot.series[0].points[0])
        test_check(runtime.dispatch(Event(ClickEvent(anchor, 0))))
        test_check(runtime.selected.row_key == 101)

        # Selection replaces the marker color but retains its opacity.
        var markers = SelectedMarkers()
        _ = markers.add((1, 0))
        test_check(runtime.plot.hit_painted_circle(anchor, markers).row_key == 202)
        test_check(runtime.plot.set_series_opacity(front, 0))
        test_check(runtime.plot.hit_painted_circle(anchor, markers).row_key == 101)
        test_check(runtime.plot.set_series_opacity(front, 1))
        test_check(runtime.plot.set_point_color(front, 0, Color(0, 1, 0, 1)))
        runtime.plot.interaction_colors.selection = Color(0, 0, 1, 0)
        test_check(runtime.plot.hit_painted_circle(anchor, markers).row_key == 101)
        test_check(runtime.plot.hit_painted_circle(anchor, SelectedMarkers()).row_key == 202)


def _check_bullet_hits() raises:
    # First measure overlaps its target. Second measure extends past all bands.
    var data = PlotDataTable()
    test_check(data.add_category_column("cat"))
    var fields: List[String] = ["goal", "lo", "mid", "hi"]
    for name in fields:
        test_check(data.add_float_column(name))
    for i in range(2):
        test_check(data.append_with_key(41 + i, Float32(i), Float32(70 if i == 0 else 125)))
        test_check(data.set_category_field("cat", i, "A" if i == 0 else "B"))
        test_check(data.set_float_field("goal", i, Float32(55 if i == 0 else 110)))
        test_check(data.set_float_field("lo", i, 40))
        test_check(data.set_float_field("mid", i, 60))
        test_check(data.set_float_field("hi", i, 100))
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_BULLET, "bullet", "cat", "y", Color(1, 0, 0, 1), y2_field="goal")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    spec.layers[0].range_fields_json = '["lo","mid","hi"]'
    test_check(spec.add_click_select())
    test_check(spec.validate_data(data))
    var view = PlotView(spec, data, Rect(0, 0, 780, 480))
    var t = view.runtime.plot.series[0].points[4]
    var a = view.runtime.plot.screen_point(t)
    t.x = t.x2
    var b = view.runtime.plot.screen_point(t)
    test_check(a.x == 83 and b.x == 363 and a.y == 252)
    for x in range(83, 364):
        var h = view.runtime.hit_test(Point(Float32(x), a.y), 0)
        test_check(h.row_key == 41 and h.point_index == 4 and h.distance_squared == 0)
    test_check(view.runtime.hit_test(Point(365, a.y), 2).point_index == 4)
    test_check(not view.runtime.hit_test(Point(365, a.y), 1.99).found())
    var event = Event()
    event.kind = CLICK_KIND
    event.position = Point(227, a.y)
    test_check(view.dispatch(event))
    test_check(view.runtime.selected.point_index == 4)

    var overlap = Point(223, 254)
    var isolated = Point(573, 44)
    test_check(view.runtime.hit_test(overlap).point_index == 3)
    test_check(view.runtime.hit_test(isolated).row_key == 42)
    var invisible: List[Float32] = [0, -0.5]
    for alpha in invisible:
        spec.layers[0].color.alpha = alpha
        var clear = PlotView(spec, data, Rect(0, 0, 780, 480))
        test_check(clear.runtime.hit_test(overlap).point_index == 1)
        test_check(clear.runtime.hit_test(a).point_index == 4)
        test_check(not clear.runtime.hit_test(isolated).found())
    spec.layers[0].color.alpha = 0.5
    spec.layers[0].opacity = 0.5
    var dim = PlotView(spec, data, Rect(0, 0, 780, 480))
    test_check(dim.runtime.hit_test(overlap).point_index == 3)
    test_check(dim.runtime.hit_test(isolated).row_key == 42)
    spec.layers[0].opacity = 0
    var hidden = PlotView(spec, data, Rect(0, 0, 780, 480))
    test_check(not hidden.runtime.hit_test(a).found())
    test_check(not hidden.runtime.hit_test(overlap).found())
    test_check(not hidden.runtime.hit_test(isolated).found())


def _check_hits(runtime: PlotRuntime, series: List[Int], points: List[Int], keys: List[Int]):
    test_check(len(runtime.selected_hits) == len(keys))
    for i in range(len(keys)):
        ref hit = runtime.selected_hits[i]
        test_check(hit.series_id == series[i] and hit.point_index == points[i])
        test_check(hit.row_key == keys[i] and hit.distance_squared == 0.0)
    if len(keys):
        test_check(runtime.selected.series_id == series[len(series) - 1])
        test_check(runtime.selected.point_index == points[len(points) - 1])
        test_check(runtime.selected.row_key == keys[len(keys) - 1])
    else:
        test_check(not runtime.selected.found())


def _check_hidden_selection_changes():
    var runtime = PlotRuntime(Rect(0, 0, 640, 480))
    var a = runtime.plot.add_series("rows", Color(1, 0, 0, 1))
    _ = runtime.plot.add_point_with_key(a, 1, 1, 7)
    _ = runtime.plot.add_point_with_key(a, 2, 2, 8)
    runtime.plot.fit_to_data()
    var target = runtime.plot.screen_point(runtime.plot.series[0].points[0])
    var click = Event(ClickEvent(target))
    var blank = Event(ClickEvent(Point(300, 200)))
    var selection = PlotSelection()
    _ = selection.add(90)
    runtime.set_linked_selection(selection)
    test_check(runtime.selected_count() == 0)
    # The linked view needs a refresh even if no local marker changes.
    test_check(runtime.dispatch(blank))
    test_check(runtime.selection().count() == 0)
    test_check(not runtime.dispatch(blank))
    runtime.set_linked_selection(selection)
    runtime.clear_on_double_click = True
    var clear = Event(ClickEvent(target))
    clear.click_count = 2
    test_check(runtime.dispatch(clear))
    test_check(runtime.selection().count() == 0)
    test_check(not runtime.dispatch(clear))
    _ = selection.add(7)
    runtime.set_linked_selection(selection)
    test_check(runtime.selected_count() == 1)
    test_check(runtime.dispatch(click))
    test_check(runtime.selection().keys == [7])
    test_check(not runtime.dispatch(click))
    runtime.set_linked_selection(selection)
    runtime.hovered = runtime.selected
    var enter = Event(KeyEvent(KEY_ENTER))
    test_check(runtime.dispatch(enter))
    test_check(runtime.selection().keys == [7])
    test_check(not runtime.dispatch(enter))
    # Negative imperative keys identify local hits only.
    _ = runtime.plot.add_point_with_key(a, 1.5, 1.5, -1)
    var local = runtime.plot.screen_point(runtime.plot.series[0].points[2])
    test_check(runtime.dispatch(Event(ClickEvent(local))))
    test_check(runtime.selected.found() and runtime.selection().count() == 0)
    runtime.hovered = runtime.selected
    test_check(not runtime.dispatch(enter))
    test_check(runtime.dispatch(clear))
    test_check(not runtime.selected.found())
    _ = selection.remove(7)
    runtime.set_linked_selection(selection)
    test_check(runtime.dispatch(Event(ClickEvent(local, MOD_SHIFT))))
    test_check(runtime.selection().keys == [90])
    runtime.hovered = runtime.selected
    test_check(runtime.dispatch(enter))
    test_check(runtime.selection().count() == 0)
    test_check(not runtime.dispatch(enter))


def _check_linked_selection():
    var runtime = PlotRuntime(Rect(0, 0, 320, 240))
    var color = Color(0, 0, 0, 1)
    var a = runtime.plot.add_series("rows", color)
    var b = runtime.plot.add_series("layout", color)
    var row_keys: List[Int] = [90, 90, 7]
    for key in row_keys:
        _ = runtime.plot.add_point_with_key(a, 0, 0, key)
    var layout_keys: List[Int] = [5, 90, 7]
    for key in layout_keys:
        _ = runtime.plot.add_point_with_key(b, 0, 0, key)
    runtime.plot.series[0].points[2].interactive = False
    runtime.plot.series[1].has_layout_domain = True
    runtime.plot.series[1].points[0].selection_policy = PlotSelectionPolicy.CONTRIBUTORS
    runtime.plot.series[1].points[0].source_keys = [7, 90, 7]
    # An empty contributor list still selects the primary key.
    runtime.plot.series[0].points[0].selection_policy = PlotSelectionPolicy.CONTRIBUTORS
    var selection = PlotSelection()
    _ = selection.add(90)
    _ = selection.add(7)
    _ = selection.add(20000)
    runtime.set_linked_selection(selection)
    _check_hits(runtime, [a, a, b, b], [0, 1, 0, 0], [90, 90, 7, 90])
    test_check(runtime.selection().keys == selection.keys)
    # These public edits bypass the plot revision and must affect the next call.
    runtime.plot.series[0].points[0].row_key = 1000
    runtime.plot.series[1].points[0].source_keys = [90]
    runtime.set_linked_selection(selection)
    _check_hits(runtime, [a, b, b], [1, 0, 2], [90, 90, 7])
    _ = runtime.plot.set_series_visible(b, False)
    runtime.set_linked_selection(selection)
    _check_hits(runtime, [a], [1], [90])
    runtime.set_linked_selection(PlotSelection())
    _check_hits(runtime, [], [], [])
    test_check(runtime.selection().count() == 0)


def _check_linked_toggle():
    # A row can have several visible markers, even in the same series.
    var runtime = PlotRuntime(Rect(0, 0, 640, 480))
    var a = runtime.plot.add_series("a", Color(1, 0, 0, 1))
    var b = runtime.plot.add_series("b", Color(0, 1, 0, 1))
    _ = runtime.plot.add_point_with_key(a, 1, 1, 90)
    _ = runtime.plot.add_point_with_key(a, 2, 2, 7)
    _ = runtime.plot.add_point_with_key(a, 3, 3, 90)
    _ = runtime.plot.add_point_with_key(b, 2, 1, 90)
    _ = runtime.plot.add_point_with_key(b, 3, 2, 8)
    runtime.plot.fit_to_data()
    var selection = PlotSelection()
    for key in [7, 90, 8, 21]:
        _ = selection.add(key)
    var first = runtime.plot.screen_point(runtime.plot.series[0].points[0])
    var second = runtime.plot.screen_point(runtime.plot.series[1].points[0])
    for target in [first, second]:
        runtime.set_linked_selection(selection)
        _check_hits(runtime, [a, a, a, b, b], [0, 1, 2, 0, 1], [90, 7, 90, 90, 8])
        test_check(runtime.dispatch(Event(ClickEvent(target, MOD_SHIFT))))
        test_check(not runtime.selection().contains(90))
        test_check(runtime.selection().contains(21))
        _check_hits(runtime, [a, b], [1, 1], [7, 8])
    # An ordinary click anchors one hit. Shift on another marker of
    # the same row should remove the key, not create a second selection.
    test_check(runtime.dispatch(Event(ClickEvent(first, 0))))
    test_check(runtime.dispatch(Event(ClickEvent(second, MOD_SHIFT))))
    test_check(runtime.selection().count() == 0)
    test_check(not runtime.selected.found())
    test_check(runtime.selected_count() == 0)
    test_check(runtime.dispatch(Event(ClickEvent(first, 0))))
    runtime.hovered = runtime.selected
    runtime.plot.series[0].visible = False
    runtime.plot.series[1].visible = False
    var hidden = PlotSelection()
    _ = hidden.add(90)
    runtime.set_linked_selection(hidden)
    test_check(runtime.selected_count() == 0)
    test_check(runtime.dispatch(Event(KeyEvent(KEY_SPACE))))
    test_check(runtime.selection().count() == 0)
    test_check(runtime.selected_count() == 0)
    runtime.plot.series[0].visible = True
    runtime.plot.series[1].visible = True
    _ = runtime.plot.add_point_with_key(a, 1.5, 1.5, -2)
    _ = runtime.plot.add_point_with_key(b, 2.5, 1.5, -2)
    var local_a = runtime.plot.screen_point(runtime.plot.series[0].points[3])
    var local_b = runtime.plot.screen_point(runtime.plot.series[1].points[2])
    test_check(runtime.dispatch(Event(ClickEvent(local_a))))
    test_check(runtime.dispatch(Event(ClickEvent(local_b, MOD_SHIFT))))
    _check_hits(runtime, [a, b], [3, 2], [-2, -2])
    test_check(runtime.dispatch(Event(ClickEvent(local_a, MOD_SHIFT))))
    _check_hits(runtime, [b], [2], [-2])
    test_check(runtime.selection().count() == 0)


def _check_collapsed_rect_extent_hits():
    for kind in [PLOT_RECT, PLOT_HEATMAP, PLOT_HEXBIN]:
        for axis in range(2):
            for shift in [-250, 0, 100, 250]:
                var runtime = PlotRuntime(Rect(0, 0, 320, 240))
                var back = runtime.plot.add_series("back", Color(1, 0, 0, 1), PLOT_SCATTER)
                var front = runtime.plot.add_series("front", Color(0, 1, 0, 1), kind)
                test_check(runtime.plot.add_point_with_key(back, 0.2, 0.5, 101))
                test_check(runtime.plot.add_point_with_key(front, 0.2, 0.5, 201))
                runtime.plot.series[1].points[0].set_extent(0.4, 0.7, True, True)
                runtime.plot.set_x_domain(0, 1)
                runtime.plot.set_y_domain(0, 1)
                runtime.plot.pan(Point(Float32(shift if axis == 0 else 0), Float32(shift if axis == 1 else 0)))
                var anchor = runtime.plot.screen_point(runtime.plot.series[1].points[0])
                var expected = 101 if abs(shift) == 250 else 201
                test_check(runtime.plot.hit_test(anchor, 0).row_key == expected)
                test_check(runtime.hit_test(anchor, 0).row_key == expected)
                _ = runtime.dispatch(Event(ClickEvent(anchor, 0)))
                test_check(runtime.selected.row_key == expected)
                # An implicit extent keeps its visible point-size fallback.
                runtime.plot.series[1].points[0].has_x2 = False
                runtime.plot.series[1].points[0].has_y2 = False
                test_check(runtime.plot.hit_test(anchor, 0).row_key == 201)
                test_check(runtime.hit_test(anchor, 0).row_key == 201)


def _check_pointer_cancel():
    var data = PlotDataTable()
    _ = data.append_with_key(41, 0, 0)
    _ = data.append_with_key(42, 10, 10)
    var spec = PlotSpec("Cancel")
    _ = spec.add_scatter("points", "x", "y", Color(0.2, 0.8, 1.0, 1.0))
    _ = spec.add_brush()
    _ = spec.add_lasso()
    _ = spec.add_pan_zoom()
    var bounds = Rect(0, 0, 640, 420)
    for modifiers in [MOD_SHIFT, MOD_OPTION, 0]:
        var view = PlotView(spec, data, bounds)
        var selection = PlotSelection()
        _ = selection.add(41)
        view.set_linked_selection(selection)
        var center = view.runtime.plot.screen_point(view.runtime.plot.series[0].points[1])
        var start = Point(center.x - 12, center.y - 12)
        var down = Event(PointerEvent(POINTER_DOWN_KIND, start))
        down.modifiers = modifiers
        test_check(view.dispatch(down))
        for dy in [-12, 12]:
            var point = Point(center.x + 12, center.y + Float32(dy))
            _ = view.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, point)))
        var xmin = view.runtime.plot.x_scale.data_min
        var ymin = view.runtime.plot.y_scale.data_min
        test_check(view.refresh_scene(bounds))
        test_check(not view.refresh_scene(bounds))
        var cancel = Event(PointerEvent(POINTER_CANCEL_KIND, Point(-100, -100)))
        test_check(view.dispatch(cancel))
        test_check(view.refresh_scene(bounds))
        test_check(not view.dispatch(cancel))
        test_check(not view.runtime.brushing and not view.runtime.lassoing)
        test_check(not view.runtime.dragging and len(view.runtime.lasso_points) == 0)
        # Stray movement and release must not finish a cancelled selection or pan.
        var last = Point(center.x - 12, center.y + 12)
        _ = view.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, last)))
        _ = view.dispatch(Event(PointerEvent(POINTER_UP_KIND, start)))
        test_check(view.runtime.selected_count() == 1)
        test_check(view.runtime.selection().contains(41))
        test_check(view.runtime.plot.x_scale.data_min == xmin)
        test_check(view.runtime.plot.y_scale.data_min == ymin)
        test_check(view.dispatch(down))


def _check_facet_replacement():
    var runtime = PlotRuntime(Rect(0, 0, 640, 480))
    ref plot = runtime.plot
    plot.set_facet("region", "year")
    var first = plot.add_series("first", Color(1, 0, 0, 1), PLOT_SCATTER)
    var second = plot.add_series("second", Color(0, 0, 1, 1), PLOT_SCATTER)
    test_check(plot.add_point_with_key(first, 1, 2, 1, "west", "new"))
    test_check(plot.add_point_with_key(first, 3, 4, 2, "north", "old"))
    test_check(plot.add_point_with_key(second, 2, 3, 3, "east", "prior"))
    test_check(plot.add_point_with_key(second, 4, 5, 4, "west", "new"))
    plot.set_facet_scale_resolution(True, True)
    test_check(plot.set_series_visible(second, False))
    test_check(plot.clear_series(first))
    test_check(plot.facet_count() == 2 and plot.facet_column_count() == 2)
    test_check(plot.facet_values[0] == "west" and plot.facet_values[1] == "east")
    test_check(plot.facet_column_values[0] == "new" and plot.facet_column_values[1] == "prior")
    test_check(len(plot.facet_x_scales) == 4 and len(plot.facet_y_scales) == 4)
    test_check(plot.clear_series(second))
    test_check(plot.facet_count() == 0 and plot.facet_column_count() == 0)
    test_check(len(plot.facet_x_scales) == 0 and len(plot.facet_y_scales) == 0)
    test_check(plot.add_point_with_key(first, 2, 3, 5, "south", "today"))
    plot.fit_to_data()
    test_check(plot.facet_count() == 1 and plot.facet_column_count() == 1)
    test_check(plot.facet_values[0] == "south" and plot.facet_column_values[0] == "today")


def _check_retained_hit_ownership():
    var runtime = PlotRuntime(Rect(0, 0, 640, 480))
    var series = runtime.plot.add_series("rows", Color(0, 1, 0, 1), PLOT_SCATTER)
    _ = runtime.plot.add_point_with_key(series, 1, 1, 10)
    _ = runtime.plot.add_point_with_key(series, 2, 2, 11)
    runtime.plot.fit_to_data()
    var position = runtime.plot.screen_point(runtime.plot.series[0].points[0])
    test_check(runtime.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, position))))
    var selection = PlotSelection()
    _ = selection.add(10)
    runtime.set_linked_selection(selection)
    test_check(runtime.build_overlay_scene().count() > 0)
    for replace in range(2):
        if replace:
            test_check(runtime.plot.clear_series(series))
            _ = runtime.plot.add_point_with_key(series, 1, 1, 30)
            _ = runtime.plot.add_point_with_key(series, 2, 2, 31)
            runtime.plot.fit_to_data()
        else:
            test_check(runtime.plot.set_series_visible(series, False))
        var scene = runtime.build_scene()
        for command in scene.commands:
            test_check(command.id != 910000 and command.id != 900010 + series and command.id != 920001)
        test_check(runtime.build_overlay_scene().count() == 0)
        var base = runtime.plot.build_render_packet()
        test_check(runtime.build_render_packet().instance_count() == base.instance_count())
        test_check(not runtime.zoom_to_selection())
        if replace:
            test_check(not runtime.dispatch(Event(KeyEvent(KEY_SPACE))))
        test_check(not runtime.dispatch(Event(KeyEvent(KEY_ENTER))))
        test_check(runtime.selection().keys == [10])
        if not replace:
            test_check(runtime.plot.set_series_visible(series, True))
            test_check(runtime.build_overlay_scene().count() > 0)
            test_check(runtime.build_render_packet().instance_count() == 4)
    test_check(runtime.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, position))))
    test_check(runtime.hovered.row_key == 30)
    test_check(runtime.dispatch(Event(KeyEvent(KEY_ENTER))))
    test_check(runtime.selection().keys == [30])
    test_check(runtime.zoom_to_selection())


def main() raises:
    _check_retained_hit_ownership()
    _check_facet_replacement()
    _check_pointer_cancel()
    _check_collapsed_rect_extent_hits()
    _check_linked_toggle()
    _check_line_anchor_visibility()
    _check_fill_anchor_visibility()
    _check_row_anchor_visibility()
    _check_painted_marker_visibility()
    _check_bullet_hits()
    _check_linked_selection()
    _check_hidden_selection_changes()
    var runtime = PlotRuntime(Rect(0.0, 0.0, 320.0, 240.0))
    var series = runtime.plot.add_series("signal", Color(0.2, 0.8, 1.0, 1.0))
    _ = runtime.plot.add_point(series, 0.0, 0.0)
    _ = runtime.plot.add_point(series, 1.0, 1.0)
    runtime.plot.fit_to_data()
    var target = runtime.plot.screen_point(runtime.plot.series[0].points[0])
    var click = Event()
    click.kind = CLICK_KIND
    click.position = target
    test_check(runtime.dispatch(click))
    test_check(runtime.selected.found())
    test_check(runtime.accessibility().count() == 3)
    var second_target = runtime.plot.screen_point(runtime.plot.series[0].points[1])
    test_check(runtime.dispatch(Event(ClickEvent(second_target, MOD_SHIFT))))
    test_check(runtime.selected_count() == 2)
    test_check(runtime.dispatch(Event(ClickEvent(second_target, MOD_SHIFT))))
    test_check(runtime.selected_count() == 1)
    var brush_top = target.y if target.y < second_target.y else second_target.y
    var brush_bottom = target.y if target.y > second_target.y else second_target.y
    var brush_start = Point(target.x - 10.0, brush_top - 10.0)
    var brush_end = Point(second_target.x + 10.0, brush_bottom + 10.0)
    var brush_down = Event(PointerEvent(POINTER_DOWN_KIND, brush_start))
    brush_down.modifiers = MOD_SHIFT
    test_check(runtime.dispatch(brush_down))
    test_check(runtime.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, brush_end))))
    test_check(runtime.dispatch(Event(PointerEvent(POINTER_UP_KIND, brush_end))))
    test_check(runtime.selected_count() == 2)
    test_check(runtime.dispatch(Event(KeyEvent(KEY_LEFT))))
    test_check(runtime.hovered.found())
    test_check(runtime.dispatch(Event(KeyEvent(KEY_ENTER))))
    test_check(runtime.selected_count() == 1)
    test_check(runtime.zoom_to_selection())
    var scroll = Event(ScrollEvent(Point(0.0, 10.0)))
    scroll.position = target
    test_check(runtime.dispatch(scroll))
    test_check(runtime.build_scene().count() > 0)

    # AppKit emits the backend-neutral drag aliases after pointer-down. The
    # plot must keep panning through that stream just as it does for the
    # explicit pointer lifecycle used by other hosts.
    var pan_start = Point(120.0, 100.0)
    var pan_end = Point(150.0, 118.0)
    test_check(runtime.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, pan_start))))
    test_check(runtime.dispatch(Event(PointerEvent(DRAG_BEGIN_KIND, pan_start))))
    test_check(runtime.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, pan_end))))
    test_check(runtime.dispatch(Event(PointerEvent(DROP_KIND, pan_end))))

    # Indexed queries preserve the nearest-point result of the original
    # exhaustive implementation on a denser fixture.
    var dense = PlotRuntime(Rect(0.0, 0.0, 640.0, 420.0))
    var dense_series = dense.plot.add_series(
        "dense",
        Color(0.35, 0.85, 0.55, 1.0),
    )
    for index in range(2000):
        _ = dense.plot.add_point(
            dense_series,
            Float32(index) * 0.01,
            Float32(index % 97) * 0.02,
        )
    dense.plot.fit_to_data()
    var dense_target = dense.plot.screen_point(
        dense.plot.series[0].points[1999]
    )
    var indexed_hit = dense.hit_test(dense_target, 1.0)
    var exhaustive_hit = dense.plot.hit_test(dense_target, 1.0)
    test_check(indexed_hit.found())
    test_check(exhaustive_hit.found())
    test_check(indexed_hit.row_key == exhaustive_hit.row_key)
    test_check(dense.spatial_index_rebuilds() == 1)
    _ = dense.hit_test(dense_target, 1.0)
    test_check(dense.spatial_index_rebuilds() == 1)
    _ = dense.plot.set_point(dense_series, 1999, 0.0, 0.0)
    _ = dense.hit_test(dense_target, 1.0)
    test_check(dense.spatial_index_rebuilds() == 2)

    print("Moxi plot-runtime test passed")
