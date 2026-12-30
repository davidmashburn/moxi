"""Plot catalog lessons shared by desktop hosts and portable iOS builds."""

from moxi import (
    ColumnView,
    Rect,
    Point,
    Scene,
    default_panel_style,
    default_surface_style,
)
from moxi.controls_basic import ButtonControl
from moxi.event import Event
from moxi.hosted_component import HostedSceneState
from moxi_plot import PlotView, plot_from_spec
from moxi_plot.fixtures import make_plot_data_fixture
from moxi_plot.plot_data import PlotDataTable

from moxi import SvgSceneRenderer
from moxi_demo.plot_gallery_lesson import (
    PlotGalleryPanel,
    apply_linked_selection,
    make_box_summary_spec,
    make_heatmap_spec,
    make_histogram_spec,
    make_linked_scatter_spec,
    make_regression_spec,
    make_telemetry_plot_view,
    plot_canvas_accepts,
    plot_gallery_fixed_chrome_height,
)
from moxi.host_file_export import (
    FILE_EXPORT_CANCELLED,
    FILE_EXPORT_FAILED,
    FILE_EXPORT_IDLE,
    FILE_EXPORT_PENDING,
    FILE_EXPORT_SAVED,
    acknowledge_hosted_file_export,
    hosted_file_export_status,
    offer_hosted_file_export,
)
from moxi_demo.plot_scene_lesson import (
    PLOT_SCENE_CANVAS_ID,
    PLOT_SCENE_TITLE_ID,
    PLOT_SVG_CANVAS_ID,
    PLOT_SVG_EXPORT_ID,
    PLOT_SVG_STATUS_ID,
    PLOT_SVG_TITLE_ID,
    PlotSvgExportMetrics,
    build_plot_scene_column,
    build_plot_svg_column,
    export_plot_svg_metrics,
    plot_scene_for_bounds,
    plot_svg_scene_for_bounds,
)


comptime PLOT_GALLERY_CANVAS_ID = 50
comptime PLOT_GALLERY_STATUS_ID = 51
comptime PLOT_GALLERY_PREV_ID = 52
comptime PLOT_GALLERY_NEXT_ID = 53
comptime PLOT_GALLERY_REFRESH_ID = 54


def _plot_gallery_canvas_local(canvas: Rect) -> Rect:
    return Rect(0.0, 0.0, canvas.width, canvas.height)


struct PlotSceneDemo(HostedSceneState):
    """Headless plot fixture rendered through the portable scene contract."""

    def __init__(out self) raises:
        pass

    def build(self, bounds: Rect) -> ColumnView:
        return build_plot_scene_column(bounds)

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        _ = canvas_id
        return plot_scene_for_bounds(bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        _ = event
        _ = view
        return False


struct PlotGalleryDemo(HostedSceneState):
    """Full plot gallery with on-phone panel navigation and live PlotView input."""

    var data: PlotDataTable
    var telemetry: PlotView
    var linked: PlotView
    var panel: PlotGalleryPanel
    var status: String
    var link_ready: Bool

    def __init__(out self) raises:
        self.data = make_plot_data_fixture()
        self.telemetry = make_telemetry_plot_view(
            self.data, Rect(0.0, 0.0, 320.0, 240.0)
        )
        self.linked = PlotView(
            make_linked_scatter_spec(),
            self.data,
            Rect(0.0, 0.0, 320.0, 240.0),
        )
        self.panel = PlotGalleryPanel.TELEMETRY
        self.status = self.panel.title()
        self.link_ready = False

    def _statistical_scene(mut self, panel: PlotGalleryPanel, local: Rect) -> Scene:
        if panel == PlotGalleryPanel.HISTOGRAM:
            return plot_from_spec(
                make_histogram_spec(), self.data, local
            ).build_scene()
        if panel == PlotGalleryPanel.BOX:
            return plot_from_spec(
                make_box_summary_spec(), self.data, local
            ).build_scene()
        if panel == PlotGalleryPanel.HEATMAP:
            return plot_from_spec(
                make_heatmap_spec(), self.data, local
            ).build_scene()
        return plot_from_spec(
            make_regression_spec(), self.data, local
        ).build_scene()

    def _panel_title(self) -> String:
        if self.panel == PlotGalleryPanel.LINKED and self.link_ready:
            return String(
                self.panel.title(),
                " · selected ",
                self.linked.selected_count(),
            )
        if self.panel == PlotGalleryPanel.TELEMETRY:
            return String(
                self.panel.title(),
                " · selected ",
                self.telemetry.selected_count(),
            )
        return self.panel.title()

    def hosted_label_text(mut self, node_id: Int, layout_text: String) -> String:
        if node_id == PLOT_GALLERY_STATUS_ID:
            return self._panel_title()
        return layout_text

    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 12.0, 8.0)
        root.set_surface_style(default_surface_style())
        root.set_panel(
            0,
            Rect(
                bounds.x + 8.0,
                bounds.y + 8.0,
                bounds.width - 16.0,
                bounds.height - 16.0,
            ),
            default_panel_style(),
        )
        root.add_label(PLOT_GALLERY_STATUS_ID, self._panel_title(), 22.0)
        root.add(ButtonControl(PLOT_GALLERY_PREV_ID, "Prev", 36.0).node())
        root.add(ButtonControl(PLOT_GALLERY_NEXT_ID, "Next", 36.0).node())
        root.add(
            ButtonControl(PLOT_GALLERY_REFRESH_ID, "Refresh data", 40.0).node()
        )
        root.layout()
        var toolbar_bottom = bounds.y
        var status_bounds = root.bounds_for(PLOT_GALLERY_STATUS_ID)
        if status_bounds.height > 0.0:
            toolbar_bottom = max(toolbar_bottom, status_bounds.y + status_bounds.height)
        var prev_bounds = root.bounds_for(PLOT_GALLERY_PREV_ID)
        if prev_bounds.height > 0.0:
            toolbar_bottom = max(toolbar_bottom, prev_bounds.y + prev_bounds.height)
        var next_bounds = root.bounds_for(PLOT_GALLERY_NEXT_ID)
        if next_bounds.height > 0.0:
            toolbar_bottom = max(toolbar_bottom, next_bounds.y + next_bounds.height)
        var refresh_bounds = root.bounds_for(PLOT_GALLERY_REFRESH_ID)
        if refresh_bounds.height > 0.0:
            toolbar_bottom = max(toolbar_bottom, refresh_bounds.y + refresh_bounds.height)
        var canvas_top = toolbar_bottom + root.layout_spec.spacing
        var canvas_height = bounds.y + bounds.height - canvas_top - root.layout_spec.padding
        if canvas_height < 120.0:
            canvas_height = 120.0
        root.add_canvas(
            PLOT_GALLERY_CANVAS_ID, self.panel.title(), canvas_height
        )
        root.set_action(PLOT_GALLERY_CANVAS_ID, PLOT_GALLERY_CANVAS_ID)
        root.set_clip_children(PLOT_GALLERY_CANVAS_ID)
        root.set_clip_to_bounds()
        root.layout()
        return root^

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        _ = canvas_id
        var local = _plot_gallery_canvas_local(bounds)
        if self.panel == PlotGalleryPanel.TELEMETRY:
            self.telemetry.set_bounds(local)
            return self.telemetry.build_scene()
        if self.panel == PlotGalleryPanel.LINKED:
            if not self.link_ready:
                apply_linked_selection(self.telemetry, self.linked, self.data)
                self.link_ready = True
            self.linked.set_bounds(local)
            return self.linked.build_scene()
        var current = self.panel
        return self._statistical_scene(current, local)

    def _refresh_data(mut self) -> Bool:
        var next_value = self.data.float_field_at("value", 0) + 0.75
        _ = self.data.set_float_field("value", 0, next_value)
        var requested = self.telemetry.request_data(self.data)
        var refreshed = self.telemetry.rebuild_if_dirty()
        _ = self.linked.replace_data(self.data)
        self.link_ready = False
        self.status = String(
            "Refreshed v",
            self.data.version,
            " requested=",
            requested,
            " dirty=",
            refreshed,
        )
        return True

    def owns_arrow_keys(self, target: Int) -> Bool:
        if target != PLOT_GALLERY_CANVAS_ID:
            return False
        if self.panel == PlotGalleryPanel.TELEMETRY:
            return self.telemetry.runtime.keyboard_enabled
        if self.panel == PlotGalleryPanel.LINKED:
            return self.linked.runtime.keyboard_enabled
        return False

    def _step_panel(mut self, delta: Int) -> Bool:
        self.panel = PlotGalleryPanel.from_index(self.panel.value + delta)
        self.status = self.panel.title()
        return True

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        var canvas = view.bounds_for(PLOT_GALLERY_CANVAS_ID)
        if plot_canvas_accepts(event, PLOT_GALLERY_CANVAS_ID, canvas):
            var local_event = event
            local_event.position = Point(
                event.position.x - canvas.x, event.position.y - canvas.y
            )
            if self.panel == PlotGalleryPanel.TELEMETRY:
                self.telemetry.set_bounds(_plot_gallery_canvas_local(canvas))
                var changed = self.telemetry.dispatch(local_event)
                if changed:
                    self.link_ready = False
                return changed
            if self.panel == PlotGalleryPanel.LINKED:
                if not self.link_ready:
                    apply_linked_selection(
                        self.telemetry, self.linked, self.data
                    )
                    self.link_ready = True
                self.linked.set_bounds(_plot_gallery_canvas_local(canvas))
                return self.linked.dispatch(local_event)
        if not event.is_activation():
            return False
        if event.target == PLOT_GALLERY_PREV_ID:
            return self._step_panel(-1)
        if event.target == PLOT_GALLERY_NEXT_ID:
            return self._step_panel(1)
        if event.target == PLOT_GALLERY_REFRESH_ID:
            return self._refresh_data()
        return False


struct PlotSvgDemo(HostedSceneState):
    """SVG export lesson with raster preview, metrics, and user export."""

    var metrics: PlotSvgExportMetrics
    var metrics_ready: Bool
    var export_markup: String
    var export_status_line: String

    def __init__(out self) raises:
        self.metrics = PlotSvgExportMetrics(0, 0, False)
        self.metrics_ready = False
        self.export_markup = ""
        self.export_status_line = ""

    def _ensure_metrics(mut self, bounds: Rect = Rect(0.0, 0.0, 640.0, 420.0)):
        if self.metrics_ready:
            return
        try:
            self.metrics = export_plot_svg_metrics(640, 420, bounds)
        except:
            pass
        self.metrics_ready = True

    def _refresh_export_status(mut self):
        var status = hosted_file_export_status()
        if status == FILE_EXPORT_IDLE:
            return
        if status == FILE_EXPORT_PENDING:
            self.export_status_line = "Opening save picker…"
            return
        if status == FILE_EXPORT_SAVED:
            self.export_status_line = String(
                "Saved ",
                self.export_markup.byte_length(),
                " SVG bytes",
            )
            acknowledge_hosted_file_export()
        elif status == FILE_EXPORT_CANCELLED:
            self.export_status_line = "Export cancelled"
            acknowledge_hosted_file_export()
        elif status == FILE_EXPORT_FAILED:
            self.export_status_line = "Export failed"
            acknowledge_hosted_file_export()

    def _status_text(self) -> String:
        if self.export_status_line.count_codepoints() > 0:
            return self.export_status_line
        if self.export_markup.count_codepoints() > 0:
            return String(
                "SVG ready · ",
                self.export_markup.byte_length(),
                " bytes (preview below)",
            )
        if self.metrics.markup_bytes > 0:
            return String(
                "SVG bytes: ",
                self.metrics.markup_bytes,
                " · scene checksum: ",
                self.metrics.scene_checksum,
            )
        return "Tap Export SVG to save markup"

    def hosted_label_text(mut self, node_id: Int, layout_text: String) -> String:
        if node_id == PLOT_SVG_STATUS_ID:
            self._ensure_metrics()
            self._refresh_export_status()
            return self._status_text()
        return layout_text

    def build(self, bounds: Rect) -> ColumnView:
        return build_plot_svg_column(bounds, self._status_text())

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        _ = canvas_id
        self._ensure_metrics(bounds)
        return plot_svg_scene_for_bounds(bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.is_activation() and event.target == PLOT_SVG_EXPORT_ID:
            self._refresh_export_status()
            if hosted_file_export_status() == FILE_EXPORT_PENDING:
                self.export_status_line = "Export already in progress"
                return True
            var canvas = view.bounds_for(PLOT_SVG_CANVAS_ID)
            # Serialize the displayed scene once. Preview metrics also rasterize
            # the plot, which is unnecessary for a vector-only export.
            try:
                var renderer_scene = plot_svg_scene_for_bounds(canvas)
                var renderer = SvgSceneRenderer(
                    Int(canvas.width), Int(canvas.height)
                )
                renderer.render_scene(renderer_scene)
                self.export_markup = renderer.markup()
            except:
                self.export_status_line = "SVG render failed"
                return True
            if self.export_markup.byte_length() == 0 or not self.export_markup.startswith(
                "<svg"
            ):
                self.export_status_line = "SVG render failed"
                return True
            if not offer_hosted_file_export(
                "moxi-plot-export.svg",
                "image/svg+xml",
                self.export_markup,
            ):
                self.export_status_line = "Export already in progress"
                return True
            return True
        return False