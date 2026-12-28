"""PlotView/PlotControl integration contract test."""

from std.math import isfinite
from moxi import (
    App,
    CanvasSceneRenderer,
    CLICK_KIND,
    Color,
    DROP_KIND,
    Event,
    MOD_OPTION,
    MOD_SHIFT,
    POINTER_CANCEL_KIND,
    Point,
    PlotSelection,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    PointerEvent,
    Rect,
    ResizeEvent,
    Scene,
    Size,
    SvgSceneRenderer,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
    TypedSubtreeExecutor,
    test_check,
)
from moxi_plot import (
    altair_plot_theme,
    PlotControl,
    PlotDataTable,
    PlotSpec,
    plot_spec_from_json,
    PlotView,
)
from moxi_plot.plot_marks import PLOT_ARC_DIAGRAM
from moxi_plot.plot_point import PlotPoint
from moxi_plot.plot_spec_types import PlotLayoutVersion
from moxi_plot.plot_view import PLOT_VIEW_CANVAS_ID


def svg_has_finite_values(markup: String) -> Bool:
    # Styled text's attribute name contains "nan"; keep checking all values,
    # path data, and the rest of the serialized SVG for non-finite numbers.
    var values = markup.replace(" dominant-baseline=", "=")
    return "nan" not in values and "inf" not in values


def check_arc_graphics(mut view: PlotView) raises -> String:
    # Keep keyed marks even when the drawable area collapses, so selection
    # remains projected onto the source and can be restored on enlargement.
    test_check(len(view.runtime.plot.series) == 1)
    test_check(len(view.runtime.plot.series[0].points) == 6)
    for row in range(3):
        var edge = view.runtime.plot.series[0].points[row]
        test_check(edge.interactive and edge.row_key == 10 + row)
        test_check(len(edge.vertices) == 49)
    for point in view.runtime.plot.series[0].points:
        test_check(isfinite(point.x) and isfinite(point.y))
        test_check(isfinite(point.x2) and isfinite(point.y2))
        for vertex in point.vertices:
            test_check(isfinite(vertex.x) and isfinite(vertex.y))
            var screen = view.runtime.plot.screen_point(PlotPoint(vertex.x, vertex.y))
            test_check(isfinite(screen.x) and isfinite(screen.y))
    var bounds = view.runtime.plot.bounds
    var scene = view.build_scene()
    var svg = SvgSceneRenderer(Int(bounds.width), Int(bounds.height))
    svg.render_scene(scene)
    var markup = svg.markup()
    test_check(svg_has_finite_values(markup))
    var canvas = CanvasSceneRenderer(Int(bounds.width), Int(bounds.height), Color(1, 1, 1, 1))
    canvas.render_scene(scene)
    test_check(canvas.error_count() == 0)
    return markup^


def check_arc_collapsed_resize() raises:
    var data = PlotDataTable()
    _ = data.add_string_column("source")
    _ = data.add_string_column("target")
    _ = data.add_float64_column("weight")
    var names: List[String] = ["A", "B", "C"]
    var targets: List[String] = ["C", "A", "B"]
    for row in range(3):
        _ = data.append_with_key(10 + row, Float32(row), Float32(row + 1))
        _ = data.set_string_field("source", row, names[row])
        _ = data.set_string_field("target", row, targets[row])
        _ = data.set_float64_field("weight", row, Float64(row + 1))
    var spec = PlotSpec()
    _ = spec.add_catalog_mark(PLOT_ARC_DIAGRAM, "Edges", "source", "weight", x2_field="target")
    spec.layers[0].layout_version = PlotLayoutVersion.SPECIALIZED
    _ = spec.add_click_select()
    var view = PlotView(spec, data, Rect(0, 0, 640, 420))
    var apex = view.runtime.plot.series[0].points[0].vertices[24]
    var click = Event()
    click.kind = CLICK_KIND
    click.position = view.runtime.plot.screen_point(PlotPoint(apex.x, apex.y))
    test_check(view.dispatch(click))
    var original_csv = view.data_table_csv()
    var original_spec = view.spec.to_json()
    var original_version = view.data.version()
    for ordinary in [Rect(0, 0, 640, 420), Rect(0, 0, 960, 420), Rect(0, 0, 420, 640), Rect(0, 0, 1200, 240)]:
        view.set_bounds(ordinary)
        var before = check_arc_graphics(view)
        # Exact margin limits, below the limits, and both axes together.
        for collapsed in [Rect(0, 0, 640, 80), Rect(0, 0, 640, 40), Rect(0, 0, 80, 420), Rect(0, 0, 40, 420), Rect(0, 0, 80, 80), Rect(0, 0, 40, 40), Rect(0, 0, 640, 0), Rect(0, 0, 0, 420), Rect(0, 0, 0, 0)]:
            view.set_bounds(collapsed)
            test_check(view.runtime.plot.plot_area.width == 0 or view.runtime.plot.plot_area.height == 0)
            var current = check_arc_graphics(view)
            var fresh = PlotView(spec, data, collapsed)
            fresh.runtime.set_linked_selection(view.runtime.selection())
            test_check(check_arc_graphics(fresh) == current)
            test_check(view.data_table_csv() == original_csv)
            test_check(view.spec.to_json() == original_spec)
            test_check(view.data.version() == original_version)
            test_check(view.selected_count() == 1 and view.runtime.selected.row_key == 10)
            test_check(view.runtime.selection().contains(10))
            view.set_bounds(ordinary)
            test_check(check_arc_graphics(view) == before)
            test_check(view.selected_count() == 1 and view.runtime.selected.row_key == 10)
    print("Moxi arc collapsed-resize test passed (both axes and restoration)")


def check_scatter_selection_paint() raises:
    # The selected circle can overlap the next record. Its data-order position
    # and total mark count must agree between the retained scene and dense packet.
    var theme = altair_plot_theme()
    var data = PlotDataTable()
    _ = data.append_with_key(42, 2, 3)
    _ = data.append_with_key(71, 2, 3)
    var spec = PlotSpec()
    var layer = spec.add_scatter("Records", "x", "y", theme.mark)
    _ = spec.set_layer_size(layer, theme.marker_diameter)
    _ = spec.add_click_select(painted_circles=True, clear_on_double_click=True)
    var parsed = plot_spec_from_json(spec.to_json())
    test_check(parsed.valid and parsed.interaction(0).painted_circles)
    test_check(parsed.interaction(0).clear_on_double_click)
    var view = PlotView(spec, data, Rect(0, 0, 480, 240), theme=theme)
    view.runtime.plot.set_x_domain(0, 5)
    view.runtime.plot.set_y_domain(0, 6)
    var initial = view.build_scene()
    var pick = PlotSelection()
    _ = pick.add(42)
    view.set_linked_selection(pick)
    var selected = view.build_scene()
    test_check(selected.count() == initial.count())
    var marks = 0
    for i in range(selected.count()):
        var command = selected.command(i)
        if command.id == 2000 + layer * 100 or command.id == 2001 + layer * 100:
            test_check(command.id == initial.command(i).id)
            test_check(command.bounds.width == (theme.marker_diameter if marks else theme.selection_diameter))
            test_check(command.fill.red == (theme.mark.red if marks else theme.interaction.selection.red))
            marks += 1
    test_check(marks == 2)
    var packet = view.build_render_packet()
    test_check(packet.instance_count() == 2 and packet.instance(0).color.red == theme.interaction.selection.red)
    test_check(packet.instance(1).color.red == theme.mark.red)

    # The later (unselected) mark wins at the shared center. Only the
    # enlarged earlier record reaches five pixels out.
    var center = view.runtime.plot.screen_point(view.runtime.plot.series[0].points[0])
    var click = Event()
    click.kind = CLICK_KIND
    click.position = Point(center.x + 5, center.y)
    _ = view.dispatch(click)
    test_check(view.runtime.selected.row_key == 42)
    click.position = center
    _ = view.dispatch(click)
    test_check(view.runtime.selected.row_key == 71)
    click.click_count = 2
    _ = view.dispatch(click)
    test_check(view.runtime.selection().count() == 0)
    click.click_count = 1
    _ = view.dispatch(click)
    test_check(view.runtime.selected.row_key == 71)
    click.position = Point(center.x + 7, center.y)
    _ = view.dispatch(click)
    test_check(view.runtime.selection().count() == 0)

    # A decimated selected record remains visible at its original paint depth.
    view.runtime.plot.set_scatter_point_limit(1)
    pick.clear()
    _ = pick.add(71)
    view.set_linked_selection(pick)
    packet = view.build_render_packet()
    test_check(packet.instance_count() == 2 and packet.instance(1).color.red == theme.interaction.selection.red)
    test_check(view.build_scene().count() == initial.count())
    view.clear_selection()
    packet = view.build_render_packet()
    test_check(packet.instance_count() == 1 and packet.instance(0).color.red == theme.mark.red)


def bin_source(size: Int, named: Bool) -> PlotDataTable:
    var data = PlotDataTable()
    if named:
        _ = data.add_float_column("value")
    for i in range(size):
        _ = data.append_with_key(101 + i, Float32(i), Float32(i))
        if named:
            _ = data.set_float_field("value", i, Float32(i))
    return data^


def check_bin_replacement(spec: PlotSpec) raises:
    var original = bin_source(4, True)
    var next_data = bin_source(6, True)
    var incomplete = bin_source(3, False)
    var view = PlotView(spec, original, Rect(0, 0, 640, 480))
    var points = view.runtime.plot.point_count(1)
    test_check(points > 0)
    var selection = PlotSelection()
    _ = selection.add(0)
    view.set_linked_selection(selection)
    var selected = view.selected_count()
    test_check(selected > 0)
    test_check(not view.replace_data(incomplete))
    test_check(not view.request_data(incomplete))
    test_check(not view.request_spec(spec, incomplete))
    view.replace_spec(spec, incomplete)
    test_check(not view.reactive_dirty())
    test_check(view.runtime.plot.point_count(1) == points)
    test_check(view.selected_count() == selected and view.data_table_csv() == original.csv())

    # None of these rejected calls may evict a valid pending snapshot.
    test_check(view.request_data(next_data))
    test_check(not view.request_data(incomplete))
    test_check(not view.replace_data(incomplete))
    test_check(not view.request_spec(spec, incomplete))
    view.replace_spec(spec, incomplete)
    test_check(view.rebuild_if_dirty() and view.data_table_csv() == next_data.csv())
    test_check(not view.rebuild_if_dirty())
    test_check(view.replace_data(original))

    # Validate data against the queued specification, even when the
    # currently displayed specification does not require this column.
    var plain = PlotSpec()
    _ = plain.add_histogram("plain", "x", 4)
    view.replace_spec(plain, incomplete)
    test_check(view.request_spec(spec, next_data))
    test_check(not view.request_data(bin_source(5, False)))
    test_check(view.rebuild_if_dirty() and view.data_table_csv() == next_data.csv())


def check_bin_sources() raises:
    var histogram = PlotSpec()
    _ = histogram.add_histogram("frequency", "value", 4)
    check_bin_replacement(histogram)
    var density = PlotSpec()
    _ = density.add_density("distribution", "value", 4)
    check_bin_replacement(density)
    var heat = PlotSpec()
    _ = heat.add_heatmap("grid", "x", "value", 4, 4)
    check_bin_replacement(heat)
    var hexagons = PlotSpec()
    _ = hexagons.add_hexbin("grid", "value", "y", 4, 4)
    check_bin_replacement(hexagons)

    # The histogram cannot supply its own missing input. An earlier
    # transform can supply it, but a later transform cannot.
    var data = bin_source(4, False)
    var missing = PlotSpec()
    _ = missing.add_histogram("frequency", "count", 4)
    test_check(not missing.validate_data(data))
    var derived = PlotSpec()
    derived.add_rolling_mean("y", "value", 2)
    _ = derived.add_histogram("frequency", "value", 4)
    test_check(derived.validate_data(data))
    var late = PlotSpec()
    _ = late.add_histogram("frequency", "value", 4)
    late.add_calculate_constant("value", 1)
    test_check(not late.validate_data(data))

    # Density retains the histogram's bin counts and upper edges.
    var chain = PlotSpec()
    _ = chain.add_density("distribution", "y", 4)
    _ = chain.add_histogram("frequency", "count", 4)
    test_check(chain.validate_data(data))
    var view = PlotView(chain, data, Rect(0, 0, 640, 480))
    test_check(view.replace_data(bin_source(6, False)))
    test_check(view.runtime.plot.point_count(2) == 4)
    var grid = PlotSpec()
    _ = grid.add_density("distribution", "y", 4)
    _ = grid.add_heatmap("grid", "x2", "count", 2, 2)
    test_check(view.request_spec(grid, data))
    test_check(view.rebuild_if_dirty())
    test_check(view.runtime.plot.point_count(2) > 0)

    # A summarizing transform drops both original and calculated fields.
    # Neither a rejected eager change nor a queued one can retire valid work.
    var named = bin_source(5, True)
    test_check(view.request_data(named))
    var discarded = PlotSpec()
    discarded.add_rolling_mean("y", "value", 2)
    _ = discarded.add_density("distribution", "y", 4)
    _ = discarded.add_histogram("missing", "value", 4)
    test_check(not discarded.validate_data(data))
    view.replace_spec(discarded, data)
    test_check(not view.request_spec(discarded, data))
    var other_axis = PlotSpec()
    _ = other_axis.add_density("distribution", "y", 4)
    _ = other_axis.add_heatmap("missing", "x", "value", 2, 2)
    test_check(not other_axis.validate_data(named))
    var bound = PlotSpec()
    _ = bound.add_density("distribution", "y", 4)
    _ = bound.add_line("missing", "x", "value", Color(0.2, 0.8, 1, 1))
    test_check(not bound.validate_data(named))
    test_check(view.rebuild_if_dirty() and view.data_table_csv() == named.csv())
    test_check(view.spec.to_json() == grid.to_json())

    var recreated = PlotSpec()
    _ = recreated.add_density("distribution", "y", 4)
    recreated.add_rolling_mean("y", "value", 2)
    _ = recreated.add_histogram("frequency", "value", 4)
    test_check(view.request_spec(recreated, data))
    test_check(view.rebuild_if_dirty() and view.runtime.plot.point_count(2) == 4)


def check_snapshot_identity() raises:
    var spec = PlotSpec("Local table versions")
    _ = spec.add_line("line", "x", "y", Color(0.2, 0.8, 1.0, 1.0))
    var a = PlotDataTable()
    var b = PlotDataTable()
    for i in range(2):
        _ = a.append(Float32(i), Float32(i))
        _ = b.append(Float32(i), Float32(i + 10))
    test_check(a.version == b.version)
    var view = PlotView(spec, a, Rect(0, 0, 320, 240))
    test_check(view.replace_data(b))
    test_check(view.data.table.y_at(0) == 10)
    test_check(not view.replace_data(b.clone()))
    test_check(view.request_data(a))
    test_check(view.data.table.y_at(0) == 10)
    var initial_builds = view.execution.build_count(view.reactive_component_id)
    test_check(view.rebuild_if_dirty())
    test_check(view.execution.build_count(view.reactive_component_id) == initial_builds + 1)
    test_check(view.data.table.y_at(0) == 0)
    test_check(not view.request_data(a.clone()))

    # Returning to the active data supersedes a deferred replacement.
    var component = view.reactive_component_id
    var builds = view.execution.build_count(component)
    test_check(view.request_data(b))
    test_check(view.request_data(a))
    test_check(not view.rebuild_if_dirty())
    test_check(view.execution.build_count(component) == builds)
    test_check(view.request_data(b))
    test_check(not view.replace_data(a))
    test_check(view.execution.build_count(component) == builds)
    test_check(not view.reactive_dirty())
    test_check(view.data.table.y_at(0) == 0)

    test_check(a.add_float64_column("weight"))
    var branch = a.clone()
    test_check(a.set_float64_field("weight", 0, 0.0))
    test_check(branch.set_float64_field("weight", 0, -0.0))
    test_check(view.replace_data(a))
    test_check(view.request_data(branch))
    test_check(branch.set_float64_field("weight", 0, 42.0))
    test_check(view.rebuild_if_dirty())
    test_check(not view.replace_data(view.data.table.clone()))
    test_check(view.replace_data(a))

    test_check(a.add_category_column("category"))
    var other = a.clone()
    test_check(a.set_category_field("category", 0, "first"))
    test_check(other.set_category_field("category", 0, "second"))
    test_check(view.replace_data(a))
    test_check(view.replace_data(other))
    test_check(view.data.table.category_value_at("category", 0) == "second")
    test_check(not view.request_data(other.clone()))


def check_transform_replacement() raises:
    var data = bin_source(4, True)
    var incomplete = bin_source(5, False)
    var valid = PlotSpec()
    _ = valid.add_ecdf("distribution", "value")
    var view = PlotView(valid, data, Rect(0, 0, 640, 480))
    var next_data = bin_source(6, True)
    test_check(view.request_data(next_data))
    test_check(not view.replace_data(incomplete))
    test_check(not view.request_data(incomplete))

    var lost = PlotSpec()
    _ = lost.add_ecdf("distribution", "x")
    lost.add_sort("value")
    test_check(not lost.validate_data(data))
    test_check(not view.request_spec(lost, data))
    view.replace_spec(lost, data)
    test_check(view.rebuild_if_dirty() and view.runtime.plot.point_count(1) == 6)

    var grouped = PlotSpec()
    grouped.add_group("value")
    _ = grouped.add_scatter("totals", "value", "count")
    test_check(view.request_spec(grouped, data))
    test_check(not view.request_data(incomplete))
    test_check(view.rebuild_if_dirty() and view.data_table_csv() == data.csv())


def check_transformed_facets() raises:
    var data = bin_source(4, False)
    test_check(data.add_category_column("region"))
    test_check(data.add_category_column("cohort"))
    for i in range(4):
        test_check(data.set_category_field("region", i, "A" if i < 2 else "B"))
        test_check(data.set_category_field("cohort", i, "L" if i % 2 == 0 else "R"))

    var plain = PlotSpec()
    _ = plain.add_scatter("source", "x", "y")
    plain.set_facet("region", "cohort")
    var view = PlotView(plain, data, Rect(0, 0, 640, 480))
    test_check(view.runtime.plot.facet_count() == 2)
    test_check(view.runtime.plot.facet_column_count() == 2)

    # Source replacement must not collapse existing panels when a field is
    # missing, even if the layers read the original table without transforms.
    var partial = bin_source(4, False)
    test_check(partial.add_category_column("region"))
    for i in range(4):
        test_check(partial.set_category_field("region", i, "C"))
    test_check(not view.replace_data(partial))
    test_check(not view.request_data(partial))
    test_check(not view.request_spec(plain, partial))
    view.replace_spec(plain, partial)
    test_check(not view.reactive_dirty())
    test_check(view.runtime.plot.facet_count() == 2)
    test_check(view.runtime.plot.facet_column_count() == 2)

    var rows = plain.clone()
    rows.set_facet("region")
    test_check(view.request_spec(rows, partial))
    var missing = bin_source(4, False)
    test_check(not view.request_data(missing))
    view.replace_spec(rows, missing)
    test_check(view.rebuild_if_dirty())
    test_check(view.runtime.plot.facet_count() == 1)
    test_check(view.runtime.plot.facet_column_count() == 0)
    test_check(not view.replace_data(missing))
    test_check(view.replace_data(data))
    test_check(view.runtime.plot.facet_count() == 2)
    view.replace_spec(plain, data)
    test_check(view.runtime.plot.facet_column_count() == 2)

    # A missing facet must not silently collapse an aggregate into fewer panels.
    var grouped = PlotSpec()
    _ = grouped.add_scatter("sums", "region", "total")
    grouped.add_aggregate("region", "y", "total")
    grouped.set_facet("region")
    test_check(view.request_spec(grouped, data))
    grouped.set_facet("region", "cohort")
    test_check(not view.request_spec(grouped, data))
    grouped.set_facet("cohort", "region")
    view.replace_spec(grouped, data)
    test_check(view.runtime.plot.facet_column_count() == 2)
    test_check(view.rebuild_if_dirty() and view.runtime.plot.point_count(1) == 2)
    test_check(view.runtime.plot.facet_count() == 2)
    test_check(view.runtime.plot.facet_column_count() == 0)

    var histogram = PlotSpec()
    _ = histogram.add_histogram("frequency", "x", 2)
    histogram.set_facet("region")
    test_check(not view.request_spec(histogram, data))
    test_check(not view.reactive_dirty())
    # A generated field really is present on each transformed row.
    histogram.set_facet("x", "count")
    test_check(view.request_spec(histogram, data))
    test_check(view.rebuild_if_dirty())
    test_check(view.runtime.plot.facet_count() == 2)
    test_check(view.runtime.plot.facet_column_count() == 1)


def check_pan_release():
    var data = PlotDataTable()
    _ = data.append_with_key(10, 0, 0)
    _ = data.append_with_key(20, 5, 5)
    _ = data.append_with_key(30, 10, 10)
    var spec = PlotSpec("Pan selection")
    _ = spec.add_scatter("points", "x", "y", Color(0, 0, 1, 1))
    _ = spec.add_click_select()
    _ = spec.add_pan_zoom()
    var bounds = Rect(0, 0, 640, 420)
    comptime click = 0
    comptime stationary_move = 1
    comptime pan = 2
    comptime round_trip = 3
    comptime release_only = 4
    comptime blank_pan = 5
    for path in [click, stationary_move, pan, round_trip, release_only, blank_pan]:
        for previous in [False, True]:
            var app = App[PlotView](PlotView(spec, data, bounds), bounds)
            var center = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[1])
            var other = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[0])
            if previous:
                _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, other)))
                _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, other)))
            var start = center
            if path == blank_pan:
                start.x += 65
            var end = Point(start.x + 20, start.y + 20)
            var release = end
            if path == click or path == stationary_move or path == round_trip:
                release = start
            _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, start)))
            if path == stationary_move:
                _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, start)))
            if path == pan or path == round_trip or path == blank_pan:
                _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, end)))
            if path == round_trip:
                _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, start)))
            _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, release)))
            test_check(not app.component.runtime.dragging)
            # A stationary move is still a click. Any excursion, even back
            # to the starting point, must leave the old selection alone.
            if path == click or path == stationary_move:
                test_check(app.component.runtime.selected.row_key == 20)
            elif previous:
                test_check(app.component.runtime.selected.row_key == 10)
            else:
                test_check(app.component.runtime.selected_count() == 0)
            var next = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[1])
            _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, next)))
            _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, next)))
            test_check(app.component.runtime.selected.row_key == 20)


def retained_count(view: PlotView) -> Int:
    var scene = Scene()
    view.append_retained_scene(scene, 919)
    return scene.count()


def check_resized_brush():
    var data = PlotDataTable()
    _ = data.append_with_key(10, 0, 0)
    _ = data.append_with_key(20, 5, 5)
    _ = data.append_with_key(30, 10, 10)
    var wide = Rect(0, 0, 1280, 420)
    var narrow = Rect(0, 0, 640, 420)
    for histogram in [False, True]:
        var spec = PlotSpec("Resized brush")
        if histogram:
            _ = spec.add_histogram("frequency", "x", 3)
        else:
            _ = spec.add_scatter("points", "x", "y", Color(0, 0, 1, 1))
        _ = spec.add_brush()
        var app = App[PlotView](PlotView(spec, data, wide), wide)
        var preview = PlotView(spec, data, narrow)
        var anchor = preview.runtime.plot.series[0].points[1]
        var center = preview.runtime.plot.screen_point(anchor)
        var box = Rect(center.x - 4, center.y - 4, 8, 8)
        for point in app.component.runtime.plot.series[0].points:
            test_check(not box.contains(app.component.runtime.plot.screen_point(point)))
        var down = Event(PointerEvent(POINTER_DOWN_KIND, Point(box.x, box.y)))
        down.modifiers = MOD_SHIFT
        var up = Event(PointerEvent(POINTER_UP_KIND, Point(box.x + 8, box.y + 8)))
        var original = preview.runtime.plot.series[0].points[0].row_key
        var selected = PlotSelection()
        _ = selected.add(original)
        app.component.set_linked_selection(selected)
        _ = app.dispatch(down)
        test_check(app.component.runtime.brushing)
        _ = app.dispatch(Event(ResizeEvent(Size(narrow.width, narrow.height))))
        _ = app.dispatch(up)
        test_check(app.pressed_id() == -1 and not app.component.runtime.brushing)
        test_check(app.component.selected_count() == 1)
        test_check(app.component.runtime.selection().contains(original))

        # Repainting in the same frame must preserve a fresh press.
        _ = app.dispatch(down)
        _ = app.component.refresh_scene(narrow)
        test_check(app.component.runtime.brushing)
        _ = app.dispatch(up)
        test_check(app.component.runtime.selection().contains(anchor.row_key))


def check_outside_release():
    var data = PlotDataTable()
    _ = data.append_with_key(41, 0, 0)
    _ = data.append_with_key(42, 10, 10)
    var spec = PlotSpec("Outside release")
    _ = spec.add_scatter("points", "x", "y", Color(0, 0, 1, 1))
    _ = spec.add_brush()
    _ = spec.add_lasso()
    _ = spec.add_pan_zoom()
    var bounds = Rect(0, 0, 640, 420)
    for modifier in [MOD_SHIFT, MOD_OPTION, 0]:
        for end in [POINTER_CANCEL_KIND, POINTER_UP_KIND, DROP_KIND, TOUCH_END_KIND]:
            var view = PlotView(spec, data, bounds)
            var root = view.build(bounds)
            test_check(view.refresh_scene(bounds))
            var idle = retained_count(view)
            var touch = end == TOUCH_END_KIND
            var begin = TOUCH_BEGIN_KIND if touch else POINTER_DOWN_KIND
            var move = TOUCH_UPDATE_KIND if touch else POINTER_MOVE_KIND
            var down = Event(PointerEvent(begin, Point(80, 80)))
            down.modifiers = modifier
            test_check(view.update(down, root))
            for p in [Point(400, 250), Point(250, 310)]:
                test_check(view.update(Event(PointerEvent(move, p)), root))
            test_check(view.refresh_scene(bounds))
            if modifier != 0:
                test_check(retained_count(view) > idle)
            var outside = Event(PointerEvent(end, Point(-10, -10)))
            var other = outside
            other.target = PLOT_VIEW_CANVAS_ID + 1
            test_check(not view.update(other, root))
            test_check(not view.refresh_scene(bounds))
            var revision = view.runtime.plot.revision
            test_check(view.update_retained(outside, root))
            test_check(not view.runtime.brushing and not view.runtime.lassoing)
            test_check(not view.runtime.dragging and len(view.runtime.lasso_points) == 0)
            test_check(view.runtime.selected_count() == 0)
            test_check(view.refresh_scene(bounds))
            if modifier != 0:
                test_check(retained_count(view) == idle)
            test_check(not view.update(outside, root))
            test_check(not view.update(Event(PointerEvent(move, Point(130, 130))), root))
            test_check(not view.refresh_scene(bounds))
            test_check(view.runtime.plot.revision == revision)
            test_check(view.update(down, root))


def check_replaced_press():
    var data = PlotDataTable()
    var other = PlotDataTable()
    for index in range(3):
        _ = data.append_with_key(41 + index, Float32(index), Float32(index))
        _ = other.append_with_key(51 + index, Float32(index), Float32(index))
    var spec = PlotSpec("Replacement during a press")
    _ = spec.add_scatter("points", "x", "y", Color(0, 0, 1, 1))
    _ = spec.add_click_select()
    var bounds = Rect(0, 0, 640, 420)
    var app = App[PlotView](PlotView(spec, data, bounds), bounds)
    var point = app.component.runtime.plot.screen_point(app.component.runtime.plot.series[0].points[1])
    var down = Event(PointerEvent(POINTER_DOWN_KIND, point))
    var up = Event(PointerEvent(POINTER_UP_KIND, point))
    var click = Event(PointerEvent(CLICK_KIND, point))

    # A mounted release synthesizes a click. Neither retained dispatch nor
    # ordinary fallback may apply that click to the new row at this point.
    _ = app.dispatch(down)
    test_check(app.pressed_id() == PLOT_VIEW_CANVAS_ID)
    test_check(app.component.replace_data(other))
    _ = app.dispatch(up)
    test_check(app.pressed_id() == -1 and app.component.selected_count() == 0)
    _ = app.dispatch(down)
    _ = app.dispatch(up)
    test_check(app.component.runtime.selected.row_key == 52)

    # Queueing then withdrawing a replacement preserves the old press.
    var view = PlotView(spec, data, bounds)
    _ = view.dispatch(down)
    test_check(view.request_data(other))
    test_check(not view.replace_data(data))
    test_check(not view.rebuild_if_dirty())
    test_check(view.dispatch(click) and view.runtime.selected.row_key == 42)

    _ = spec.add_brush()
    _ = spec.add_lasso()
    _ = spec.add_pan_zoom()
    for modifier in [MOD_SHIFT, MOD_OPTION, 0]:
        var active = PlotView(spec, data, bounds)
        var begin = Event(PointerEvent(TOUCH_BEGIN_KIND, point))
        begin.modifiers = modifier
        test_check(active.dispatch(begin))
        test_check(active.request_spec(spec, other))
        test_check(active.runtime.brushing or active.runtime.lassoing or active.runtime.dragging)
        test_check(active.rebuild_if_dirty())
        test_check(not active.runtime.brushing and not active.runtime.lassoing)
        test_check(not active.runtime.dragging and len(active.runtime.lasso_points) == 0)
        test_check(active.replace_data(data))
        test_check(not active.dispatch(click) and active.selected_count() == 0)
        test_check(active.dispatch(click) and active.runtime.selected.row_key == 42)

    # A cancelled outside release must not consume the next standalone click.
    for end in [POINTER_UP_KIND, DROP_KIND, TOUCH_END_KIND, POINTER_CANCEL_KIND]:
        var subtree = TypedSubtreeExecutor[PlotView](PlotView(spec, data, bounds), bounds, 7, 11)
        _ = subtree.dispatch(down)
        test_check(subtree.component.replace_data(other))
        _ = subtree.dispatch(Event(PointerEvent(end, Point(-100, -100))))
        _ = subtree.dispatch(click)
        test_check(subtree.component.runtime.selected.row_key == 52)


def main() raises:
    check_replaced_press()
    check_resized_brush()
    check_outside_release()
    check_pan_release()
    check_transformed_facets()
    check_transform_replacement()
    check_snapshot_identity()
    check_bin_sources()
    test_check(svg_has_finite_values('<text dominant-baseline="alphabetic">A</text>'))
    for invalid in [
        '<text dominant-baseline="nan">A</text>',
        '<text dominant-baseline="inf">A</text>',
        '<path d="M nan 0 L 1 1"/>',
        '<path d="M 0 0 L 1 -inf"/>',
    ]:
        test_check(not svg_has_finite_values(invalid))
    check_arc_collapsed_resize()
    check_scatter_selection_paint()
    var data = PlotDataTable()
    _ = data.append(0.0, 1.0)
    _ = data.append(1.0, 2.0)
    var spec = PlotSpec("View")
    _ = spec.add_line("series", "x", "y", Color(0.2, 0.8, 1.0, 1.0))
    _ = spec.add_hover(False, True)
    _ = spec.add_click_select()
    var look = altair_plot_theme()
    look.interaction.selection = Color(0.125, 0.3, 0.4, 1)
    var view = PlotView(spec, data, Rect(0.0, 0.0, 320.0, 240.0), theme=look)
    var target = view.runtime.plot.screen_point(view.runtime.plot.series[0].points[0])
    var click = Event()
    click.kind = CLICK_KIND
    click.position = target
    test_check(view.dispatch(click))
    test_check(view.selected_count() == 1)
    var selected_scene = view.build_scene()
    test_check(selected_scene.command(selected_scene.count() - 1).fill.red == 0.125)
    var selected_packet = view.build_render_packet()
    test_check(selected_packet.instance(selected_packet.instance_count() - 1).color.red == 0.125)
    var hover_changed = view.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, target)))
    var view_packet = view.build_render_packet()
    var view_overlay = view.build_overlay_scene()
    test_check(hover_changed)
    test_check(not view_packet.fallback_required)
    test_check(view_overlay.count() == 2)
    test_check(view.runtime.packet_rebuilds() == 1)
    _ = view.build_render_packet()
    test_check(view.runtime.packet_rebuilds() == 1)
    test_check(view.build_scene().count() > 0)
    test_check(view.accessibility().count() == 4)
    test_check(view.data_table_csv().startswith("key,x,y"))
    var replacement = PlotDataTable()
    _ = replacement.append(10.0, 20.0)
    _ = view.replace_data(replacement)
    test_check(view.runtime.plot.point_count(1) == 1)
    test_check(view.runtime.plot.background.red == 1)
    test_check(view.runtime.plot.interaction_colors.selection.red == 0.125)
    test_check(not view.replace_data(replacement))

    # The localized path separates source mutation from plot compilation.
    # Until the host consumes the dirty token, the retained plot still shows
    # the previous snapshot.
    var deferred = replacement.clone()
    _ = deferred.append(11.0, 21.0)
    var counters_before = view.reactive_work_counters()
    test_check(view.request_data(deferred))
    test_check(view.reactive_dirty())
    test_check(
        view.reactive_work_counters().invalidation_count
        == counters_before.invalidation_count + 1
    )
    test_check(
        view.reactive_work_counters().dependency_visits
        == counters_before.dependency_visits + 1
    )
    test_check(view.runtime.plot.point_count(1) == 1)
    test_check(view.rebuild_if_dirty())
    test_check(not view.reactive_dirty())
    test_check(view.runtime.plot.point_count(1) == 2)
    test_check(
        view.reactive_work_counters().dirty_consumed
        == counters_before.dirty_consumed + 1
    )
    test_check(not view.rebuild_if_dirty())

    var deferred_spec = spec.clone()
    test_check(view.request_spec(deferred_spec, replacement))
    test_check(view.reactive_dirty())
    test_check(view.rebuild_if_dirty())
    test_check(not view.reactive_dirty())
    test_check(view.runtime.plot.point_count(1) == 1)

    var control = PlotControl(spec, data, Rect(0.0, 0.0, 320.0, 240.0))
    test_check(control.build_scene().count() > 0)

    # PlotView uses the generic typed reactive executor without rebuilding its
    # stable one-canvas view for each retained scene interaction.
    var reactive_view = PlotView(spec, data, Rect(0.0, 0.0, 320.0, 240.0))
    click.position = reactive_view.runtime.plot.screen_point(reactive_view.runtime.plot.series[0].points[0])
    var reactive = TypedSubtreeExecutor[PlotView](
        reactive_view,
        Rect(0.0, 0.0, 320.0, 240.0),
        7,
        11,
    )
    test_check(reactive.dispatch(click))
    test_check(reactive.component.selected_count() == 1)
    var reactive_work = reactive.work_counters()
    test_check(reactive_work.invalidation_count == 1)
    test_check(reactive_work.dirty_consumed == 1)
    test_check(reactive_work.component_builds == 1)

    # The root App path uses the same retained update contract and therefore
    # avoids a root fallback for plot-only scene changes.
    var app_view = PlotView(spec, data, Rect(0.0, 0.0, 320.0, 240.0))
    var app = App[PlotView](app_view, Rect(0.0, 0.0, 320.0, 240.0))
    var build_count_before = app.execution_build_count(0)
    test_check(app.dispatch(click))
    test_check(app.component.selected_count() == 1)
    test_check(app.execution_work_counters().root_fallbacks == 0)

    # A retained update runs no builder, so the per-component build count must
    # not advance for the consumed invalidation.
    test_check(app.execution_build_count(0) == build_count_before)

    # The retained update settles inside its routed node, so the pending region
    # is that node rather than the whole root.
    var retained_region = app.pending_invalidation().bounds
    var canvas_bounds = app.view.bounds_for(PLOT_VIEW_CANVAS_ID)
    test_check(retained_region.width == canvas_bounds.width)
    test_check(retained_region.height == canvas_bounds.height)

    # An unrouted retained event keeps the conservative root region because the
    # owning node is not known at the App boundary.
    var unrouted = Event(PointerEvent(CLICK_KIND, Point(150.0, 120.0)))
    var unrouted_app_view = PlotView(spec, data, Rect(0.0, 0.0, 320.0, 240.0))
    var unrouted_app = App[PlotView](
        unrouted_app_view, Rect(0.0, 0.0, 320.0, 240.0)
    )
    _ = unrouted_app.dispatch(unrouted)

    var inert_spec = PlotSpec("Inert")
    _ = inert_spec.add_line("series", "x", "y")
    var inert_view = PlotView(inert_spec, data, Rect(0.0, 0.0, 320.0, 240.0))
    test_check(not inert_view.dispatch(click))
    test_check(inert_view.selected_count() == 0)
    print("Moxi plot-view test passed")
