"""Native Moxi Data Workbench window."""

from std.ffi import external_call

from moxi import App, NONE_KIND, Rect, Scene, WindowConfig
from moxi.macos import MacOSCanvasSceneRenderer, MacOSClipboard, MacOSRenderer, MacOSWindow
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_HISTOGRAM_CANVAS_ID,
    DATA_WORKBENCH_SCATTER_CANVAS_ID,
    DataWorkbenchState,
)


def render_frame(
    mut app: App[DataWorkbenchState],
    mut renderer: MacOSRenderer,
    mut scene_renderer: MacOSCanvasSceneRenderer,
    timing_enabled: Bool,
) raises:
    app.render(renderer)
    var scatter = app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID)
    var histogram = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    if timing_enabled:
        external_call["moxi_window_timing_begin_scene", NoneType]()
    var plots_changed = app.component.refresh_plot_scenes(scatter, histogram) > 0
    var scene = Scene()
    if plots_changed:
        scene = app.component.retained_plot_scene()
    if timing_enabled:
        external_call["moxi_window_timing_end_scene", NoneType]()
    if plots_changed:
        var left = min(scatter.x, histogram.x)
        var top = min(scatter.y, histogram.y)
        var right = max(scatter.x + scatter.width, histogram.x + histogram.width)
        var bottom = max(scatter.y + scatter.height, histogram.y + histogram.height)
        scene_renderer.set_clip(Rect(left, top, right - left, bottom - top))
        scene_renderer.render_scene(scene)
    if timing_enabled:
        external_call["moxi_window_timing_frame_ready", NoneType]()


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer(present_on_end_frame=False)
    var clipboard = MacOSClipboard()
    var config = WindowConfig("Moxi · Data Workbench", 1180.0, 820.0)
    config.set_min_size(980.0, 720.0)
    window.open(config)
    external_call["moxi_window_set_custom_paint_cache_enabled", NoneType](Int32(1))
    var native_timing_enabled = external_call[
        "moxi_window_timing_enabled", Int32
    ]() != 0
    var size = window.size()
    var app = App[DataWorkbenchState](
        DataWorkbenchState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    var scene_renderer = MacOSCanvasSceneRenderer()
    render_frame(app, renderer, scene_renderer, False)
    window.present()
    while window.is_open():
        window.wait_for_work(1.0 / 60.0)
        window.pump()
        var event = window.poll_event()
        var changed = app.tick(1.0 / 60.0)
        var event_changed = False
        while event.kind != NONE_KIND:
            if native_timing_enabled:
                external_call["moxi_window_timing_begin_dispatch", NoneType](
                    Int32(event.kind)
                )
            var dispatched = app.dispatch_with_clipboard(event, clipboard)
            if native_timing_enabled:
                external_call["moxi_window_timing_end_dispatch", NoneType]()
            event_changed = dispatched or event_changed
            changed = dispatched or changed
            event = window.poll_event()
        if changed:
            render_frame(
                app,
                renderer,
                scene_renderer,
                native_timing_enabled and event_changed,
            )
            window.present()
        if native_timing_enabled and not event_changed:
            external_call["moxi_window_timing_cancel", NoneType]()
