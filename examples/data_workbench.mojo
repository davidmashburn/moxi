"""Native Moxi Data Workbench window."""

from moxi import frame_timing

from moxi import App, NONE_KIND, Rect, Scene, WindowConfig
from moxi.desktop import set_paint_cache
from moxi.desktop import DesktopCanvasSceneRenderer, DesktopClipboard, DesktopRenderer, DesktopWindow
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_HISTOGRAM_CANVAS_ID,
    DATA_WORKBENCH_SCATTER_CANVAS_ID,
    DataWorkbenchState,
)


def render_frame(
    mut app: App[DataWorkbenchState],
    mut renderer: DesktopRenderer,
    mut scene_renderer: DesktopCanvasSceneRenderer,
    timing_enabled: Bool,
) raises:
    app.render(renderer)
    var scatter = app.view.bounds_for(DATA_WORKBENCH_SCATTER_CANVAS_ID)
    var histogram = app.view.bounds_for(DATA_WORKBENCH_HISTOGRAM_CANVAS_ID)
    if timing_enabled:
        frame_timing.begin_scene()
    var plots_changed = app.component.refresh_plot_scenes(scatter, histogram) > 0
    var scene = Scene()
    if plots_changed:
        scene = app.component.retained_plot_scene()
    if timing_enabled:
        frame_timing.end_scene()
    if plots_changed:
        var left = min(scatter.x, histogram.x)
        var top = min(scatter.y, histogram.y)
        var right = max(scatter.x + scatter.width, histogram.x + histogram.width)
        var bottom = max(scatter.y + scatter.height, histogram.y + histogram.height)
        scene_renderer.set_clip(Rect(left, top, right - left, bottom - top))
        scene_renderer.render_scene(scene)
    if timing_enabled:
        frame_timing.frame_ready()


def main() raises:
    var window = DesktopWindow()
    var renderer = DesktopRenderer(present_on_end_frame=False)
    var clipboard = DesktopClipboard()
    var config = WindowConfig("Moxi · Data Workbench", 1180.0, 820.0)
    config.set_min_size(980.0, 720.0)
    window.open(config)
    set_paint_cache(True)
    var native_timing_enabled = frame_timing.enabled()
    var size = window.size()
    var app = App[DataWorkbenchState](
        DataWorkbenchState(),
        Rect(0.0, 0.0, size.width, size.height),
    )
    var scene_renderer = DesktopCanvasSceneRenderer()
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
                frame_timing.begin_dispatch(event.kind)
            var dispatched = app.dispatch_with_clipboard(event, clipboard)
            if native_timing_enabled:
                frame_timing.end_dispatch()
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
            frame_timing.cancel()
