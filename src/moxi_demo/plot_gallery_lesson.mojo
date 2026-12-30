"""Shared plot gallery specs, statistical recipes, and headless replay."""

from moxi import (
    ClickEvent,
    Color,
    Event,
    MOD_SHIFT,
    PointerEvent,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Point,
    Rect,
    ScrollEvent,
    SoftwareSceneRenderer,
    CLICK_KIND,
    KEY_DOWN_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    POINTER_CANCEL_KIND,
    POINTER_UP_KIND as PTR_UP,
    SCROLL_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
)
from moxi_plot import (
    CHANNEL_COLOR,
    CHANNEL_OPACITY,
    CHANNEL_SIZE,
    CHANNEL_TOOLTIP,
    CHANNEL_X,
    PlotLink,
    PlotSpec,
    PlotView,
    SCALE_TEMPORAL,
    TYPE_NOMINAL,
    plot_mark_name,
    plot_from_spec,
)
from moxi_plot.fixtures import make_plot_data_fixture
from moxi_plot.plot_data import PlotDataTable


def plot_gallery_fixed_chrome_height() -> Float32:
    """Root padding, status label, three controls, and gaps above the plot canvas."""
    return (
        16.0
        + 22.0
        + 12.0
        + 36.0
        + 12.0
        + 36.0
        + 12.0
        + 40.0
        + 12.0
    )


comptime PLOT_GALLERY_PANEL_COUNT = 6


@fieldwise_init
struct PlotGalleryPanel(ImplicitlyCopyable):
    var value: Int

    comptime TELEMETRY = Self(0)
    comptime LINKED = Self(1)
    comptime HISTOGRAM = Self(2)
    comptime BOX = Self(3)
    comptime HEATMAP = Self(4)
    comptime REGRESSION = Self(5)

    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value

    @staticmethod
    def from_index(index: Int) -> PlotGalleryPanel:
        var wrapped = index % PLOT_GALLERY_PANEL_COUNT
        if wrapped < 0:
            wrapped += PLOT_GALLERY_PANEL_COUNT
        return PlotGalleryPanel(wrapped)

    def title(self) -> String:
        if self == PlotGalleryPanel.TELEMETRY:
            return "Telemetry gallery"
        if self == PlotGalleryPanel.LINKED:
            return "Linked scatter"
        if self == PlotGalleryPanel.HISTOGRAM:
            return "Histogram"
        if self == PlotGalleryPanel.BOX:
            return "Box summary"
        if self == PlotGalleryPanel.HEATMAP:
            return "Heatmap"
        return "Regression"


def make_telemetry_gallery_spec() -> PlotSpec:
    var spec = PlotSpec("Telemetry gallery")
    var line = spec.add_line(
        "signal", "time", "value", Color(0.25, 0.75, 1.0, 1.0)
    )
    _ = spec.encode(line, CHANNEL_COLOR, "series", TYPE_NOMINAL)
    _ = spec.set_tooltip_fields(line, "time,value,series,region")
    var dots = spec.add_dot(
        "samples", "time", "value", Color(1.0, 0.45, 0.30, 1.0)
    )
    _ = spec.encode(dots, CHANNEL_COLOR, "series", TYPE_NOMINAL)
    _ = spec.encode(dots, CHANNEL_SIZE, "size")
    _ = spec.encode(dots, CHANNEL_OPACITY, "opacity")
    _ = spec.encode(dots, CHANNEL_TOOLTIP, "time,value,series")
    spec.set_scale(CHANNEL_X, SCALE_TEMPORAL)
    spec.set_facet("region")
    _ = spec.add_hover(True, True)
    _ = spec.add_brush()
    _ = spec.add_pan_zoom()
    _ = spec.add_click_select()
    _ = spec.add_lasso()
    _ = spec.add_keyboard()
    return spec^


def make_linked_scatter_spec() -> PlotSpec:
    var spec = PlotSpec("Linked source")
    _ = spec.add_scatter("linked", "x", "y")
    _ = spec.add_click_select()
    return spec^


def make_histogram_spec() -> PlotSpec:
    var spec = PlotSpec("Histogram")
    _ = spec.add_histogram("distribution", "value", 8)
    return spec^


def make_box_summary_spec() -> PlotSpec:
    var spec = PlotSpec("Box summary")
    _ = spec.add_box("groups", "value", "series")
    return spec^


def make_heatmap_spec() -> PlotSpec:
    var spec = PlotSpec("Heatmap")
    _ = spec.add_heatmap("density", "x", "value", 6, 6)
    return spec^


def make_regression_spec() -> PlotSpec:
    var spec = PlotSpec("Regression")
    _ = spec.add_regression("fit", "x", "value", 24)
    return spec^


def make_telemetry_plot_view(
    data: PlotDataTable, bounds: Rect
) -> PlotView:
    return PlotView(make_telemetry_gallery_spec(), data, bounds)


@fieldwise_init
struct TelemetryReplayResult(ImplicitlyCopyable):
    var hover_changed: Bool
    var click_changed: Bool
    var zoom_changed: Bool
    var zoom_domain_changed: Bool
    var brushed_count: Int


def replay_telemetry_interactions(mut view: PlotView) raises -> TelemetryReplayResult:
    """Replay hover, click, zoom, brush; return change flags and brush count."""
    var first = view.runtime.plot.screen_point(
        view.runtime.plot.series[0].points[0]
    )
    var hover_changed = view.dispatch(
        Event(PointerEvent(POINTER_MOVE_KIND, first))
    )
    var click_changed = view.dispatch(Event(ClickEvent(first)))
    var zoom_before = view.runtime.plot.x_scale.data_max
    var scroll = Event(ScrollEvent(Point(0.0, 10.0)))
    scroll.position = first
    var zoom_changed = view.dispatch(scroll)
    var zoom_domain_changed = view.runtime.plot.x_scale.data_max != zoom_before
    var brush_start = Point(
        view.runtime.plot.bounds.x,
        view.runtime.plot.bounds.y,
    )
    var brush_end = Point(
        view.runtime.plot.bounds.x + view.runtime.plot.bounds.width - 1.0,
        view.runtime.plot.bounds.y + view.runtime.plot.bounds.height - 1.0,
    )
    var brush_down = Event(PointerEvent(POINTER_DOWN_KIND, brush_start))
    brush_down.modifiers = MOD_SHIFT
    _ = view.dispatch(brush_down)
    _ = view.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, brush_end)))
    _ = view.dispatch(Event(PointerEvent(POINTER_UP_KIND, brush_end)))
    var brushed_count = view.selected_count()
    return TelemetryReplayResult(
        hover_changed, click_changed, zoom_changed, zoom_domain_changed, brushed_count
    )


def apply_linked_selection(
    mut telemetry: PlotView, mut linked: PlotView, data: PlotDataTable
):
    """Propagate the current selection without replaying lesson gestures."""
    var link = PlotLink()
    link.capture(telemetry.runtime)
    link.apply(linked.runtime)
    _ = linked.selected_count()
    _ = data


def plot_canvas_accepts(event: Event, canvas_id: Int, canvas: Rect) -> Bool:
    if event.kind == KEY_DOWN_KIND:
        return event.target == canvas_id
    if not (
        event.kind == CLICK_KIND
        or event.kind == POINTER_DOWN_KIND
        or event.kind == POINTER_MOVE_KIND
        or event.kind == PTR_UP
        or event.kind == POINTER_CANCEL_KIND
        or event.kind == DRAG_BEGIN_KIND
        or event.kind == DRAG_UPDATE_KIND
        or event.kind == DROP_KIND
        or event.kind == SCROLL_KIND
        or event.kind == TOUCH_BEGIN_KIND
        or event.kind == TOUCH_UPDATE_KIND
        or event.kind == TOUCH_END_KIND
    ):
        return False
    if event.target == canvas_id:
        return True
    return event.target == -1 and canvas.contains(event.position)


def run_plot_gallery_desktop() raises:
    """Headless desktop gallery; preserves examples/plot_gallery.mojo CLI output."""
    var data = make_plot_data_fixture()
    var spec = make_telemetry_gallery_spec()
    var view = PlotView(spec, data, Rect(0.0, 0.0, 860.0, 520.0))
    var scene = view.build_scene()
    var packet = view.build_render_packet()
    var renderer = SoftwareSceneRenderer(860, 520)
    renderer.render_scene(scene)
    var main_checksum = renderer.checksum()

    var replay = replay_telemetry_interactions(view)
    var interactive_scene = view.build_scene()
    renderer.render_scene(interactive_scene)
    var interactive_checksum = renderer.checksum()

    var linked_spec = make_linked_scatter_spec()
    var linked_view = PlotView(
        linked_spec,
        data,
        Rect(0.0, 0.0, 320.0, 220.0),
    )
    var link = PlotLink()
    link.capture(view.runtime)
    link.apply(linked_view.runtime)
    var linked_count = linked_view.selected_count()

    var reactive_data = data.clone()
    var source_version = reactive_data.version
    var next_value = reactive_data.float_field_at("value", 0) + 0.75
    _ = reactive_data.set_float_field("value", 0, next_value)
    var data_requested = view.request_data(reactive_data)
    var reactive_dirty_before_commit = view.reactive_dirty()
    var data_refreshed = view.rebuild_if_dirty()
    var reactive_dirty_after_commit = view.reactive_dirty()
    var reactive_counters = view.reactive_work_counters()
    var refreshed_scene = view.build_scene()
    renderer.render_scene(refreshed_scene)
    var refreshed_checksum = renderer.checksum()

    var histogram = plot_from_spec(
        make_histogram_spec(), data, Rect(0.0, 0.0, 420.0, 260.0)
    )
    renderer.render_scene(histogram.build_scene())
    var histogram_checksum = renderer.checksum()

    var boxes = plot_from_spec(
        make_box_summary_spec(), data, Rect(0.0, 0.0, 420.0, 260.0)
    )
    renderer.render_scene(boxes.build_scene())
    var box_checksum = renderer.checksum()

    var heatmap = plot_from_spec(
        make_heatmap_spec(), data, Rect(0.0, 0.0, 420.0, 260.0)
    )
    renderer.render_scene(heatmap.build_scene())
    var heatmap_checksum = renderer.checksum()

    var regression = plot_from_spec(
        make_regression_spec(), data, Rect(0.0, 0.0, 420.0, 260.0)
    )
    renderer.render_scene(regression.build_scene())
    var regression_checksum = renderer.checksum()

    print("Moxi Plot gallery")
    print(
        "  layers: ",
        spec.layer_count(),
        " (",
        plot_mark_name(spec.layer(0).mark),
        ", ",
        plot_mark_name(spec.layer(1).mark),
        ")",
    )
    print(
        "  rows: ",
        data.row_count(),
        " facets: ",
        view.runtime.plot.facet_count(),
    )
    print("  scene commands: ", scene.count())
    print(
        "  render packet lines/instances/batches/bytes: ",
        packet.line_count(),
        "/",
        packet.instance_count(),
        "/",
        packet.batch_count(),
        "/",
        packet.total_byte_count(),
    )
    print("  packet fallback required: ", packet.fallback_required)
    print("  checksum: ", main_checksum)
    print(
        "  replay hover/click/zoom: ",
        replay.hover_changed,
        "/",
        replay.click_changed,
        "/",
        replay.zoom_changed,
        " (domain max changed: ",
        replay.zoom_domain_changed,
        ")",
    )
    print(
        "  brush selected / linked: ",
        replay.brushed_count,
        " / ",
        linked_count,
    )
    print("  interactive checksum: ", interactive_checksum)
    print(
        "  reactive source version/requested/dirty/refreshed/clean: ",
        source_version,
        " -> ",
        reactive_data.version,
        " / ",
        data_requested,
        " / ",
        reactive_dirty_before_commit,
        " / ",
        data_refreshed,
        " / ",
        not reactive_dirty_after_commit,
    )
    print(
        "  reactive invalidations/visits/consumed: ",
        reactive_counters.invalidation_count,
        " / ",
        reactive_counters.dependency_visits,
        " / ",
        reactive_counters.dirty_consumed,
    )
    print("  refreshed checksum: ", refreshed_checksum)
    print("  accessibility nodes: ", view.accessibility().count())
    print(
        "  histogram rows/commands/checksum: ",
        histogram.point_count(1),
        "/",
        histogram.build_scene().count(),
        "/",
        histogram_checksum,
    )
    print(
        "  box rows/commands/checksum: ",
        boxes.point_count(1),
        "/",
        boxes.build_scene().count(),
        "/",
        box_checksum,
    )
    print(
        "  heatmap rows/commands/checksum: ",
        heatmap.point_count(1),
        "/",
        heatmap.build_scene().count(),
        "/",
        heatmap_checksum,
    )
    print(
        "  regression rows/commands/checksum: ",
        regression.point_count(1),
        "/",
        regression.build_scene().count(),
        "/",
        regression_checksum,
    )