"""Shared plot scene and SVG export lessons for desktop hosts and iOS catalog."""

from moxi import (
    ColumnView,
    Rect,
    Scene,
    SoftwareSceneRenderer,
    SvgSceneRenderer,
    default_panel_style,
    default_surface_style,
)
from moxi_plot.fixtures import make_plot_scenario


comptime PLOT_SCENE_CANVAS_ID = 1
comptime PLOT_SCENE_TITLE_ID = 10
comptime PLOT_SVG_CANVAS_ID = 1
comptime PLOT_SVG_TITLE_ID = 10
comptime PLOT_SVG_STATUS_ID = 20
comptime PLOT_SVG_EXPORT_ID = 55


def plot_scene_panel(bounds: Rect) -> Rect:
    """Inset panel rect shared by the scene and SVG lessons."""
    return Rect(
        bounds.x + 16.0,
        bounds.y + 16.0,
        bounds.width - 32.0,
        bounds.height - 32.0,
    )


def build_plot_scene_column(bounds: Rect) -> ColumnView:
    var root = ColumnView(bounds, 20.0, 10.0)
    root.set_surface_style(default_surface_style())
    root.set_panel(0, plot_scene_panel(bounds), default_panel_style())
    root.add_label(PLOT_SCENE_TITLE_ID, "Plot component", 32.0)
    root.add_canvas(PLOT_SCENE_CANVAS_ID, "Plot scene", bounds.height - 100.0)
    root.layout()
    return root^


def plot_scene_for_bounds(bounds: Rect) -> Scene:
    var local = Rect(0.0, 0.0, bounds.width, bounds.height)
    var plot = make_plot_scenario(local)
    return plot.build_scene()


def build_plot_svg_column(bounds: Rect, status: String) -> ColumnView:
    var root = ColumnView(bounds, 20.0, 10.0)
    root.set_surface_style(default_surface_style())
    root.set_panel(0, plot_scene_panel(bounds), default_panel_style())
    root.add_label(PLOT_SVG_TITLE_ID, "Plot SVG export", 32.0)
    root.add_label(PLOT_SVG_STATUS_ID, status, 22.0)
    # Reserve both insets, three gaps, both labels and the export button.
    var available = bounds.height - (2 * 20 + 3 * 10 + 32 + 22 + 36)
    root.add_canvas(PLOT_SVG_CANVAS_ID, "SVG scene", max(Float32(0), available))
    root.add_button(PLOT_SVG_EXPORT_ID, "Export SVG", 36.0)
    root.layout()
    return root^


def plot_svg_scene_for_bounds(bounds: Rect) -> Scene:
    var local = Rect(0.0, 0.0, bounds.width, bounds.height)
    var plot = make_plot_scenario(local)
    plot.set_title("SVG export scene")
    return plot.build_scene()


@fieldwise_init
struct PlotSvgExportMetrics(ImplicitlyCopyable):
    var markup_bytes: Int
    var scene_checksum: Int
    var starts_with_svg: Bool


def export_plot_svg_metrics(
    width: Int, height: Int, bounds: Rect
) raises -> PlotSvgExportMetrics:
    var scene = plot_svg_scene_for_bounds(bounds)
    var renderer = SvgSceneRenderer(width, height)
    renderer.render_scene(scene)
    var markup = renderer.markup()
    var bytes = markup.byte_length()
    var valid = bytes >= 64 and markup.startswith("<svg")
    var checksum = 0
    if valid:
        var software = SoftwareSceneRenderer(width, height)
        software.render_scene(scene)
        checksum = software.checksum()
    return PlotSvgExportMetrics(bytes, checksum, valid)


def run_plot_scene_desktop(bounds: Rect = Rect(0.0, 0.0, 640.0, 420.0)) raises:
    """Desktop CLI body for examples/plot.mojo."""
    var view = build_plot_scene_column(bounds)
    # Desktop `App` lesson passes the outer layout bounds into `scene()`.
    var scene = plot_scene_for_bounds(bounds)
    var renderer = SoftwareSceneRenderer(Int(bounds.width), Int(bounds.height))
    renderer.render_scene(scene)
    print("Moxi plot scene commands: ", scene.count())
    print("Moxi plot scene checksum: ", renderer.checksum())
    print(
        "Moxi plot component canvas: ",
        view.bounds_for(PLOT_SCENE_CANVAS_ID).width > 0.0,
    )


def run_plot_svg_desktop(bounds: Rect = Rect(0.0, 0.0, 640.0, 420.0)) raises:
    """Desktop CLI body for examples/plot_svg.mojo."""
    from moxi import SvgSceneRenderer as SvgRenderer

    var scene = plot_svg_scene_for_bounds(bounds)
    var renderer = SvgRenderer(Int(bounds.width), Int(bounds.height))
    renderer.render_scene(scene)
    print(renderer.markup())