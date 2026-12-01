"""One native event loop for Python-launched and Mojo-launched components."""
from std.python import Python, PythonObject
from std.python._cpython import GILReleased
from moxi import App, Rect, WindowConfig
from moxi.clipboard import ClipboardBackend
from moxi.event import Event, NONE_KIND, SCROLL_KIND
from moxi.macos import MacOSClipboard, MacOSRenderer, MacOSWindow, MacOSCanvasSceneRenderer
from moxi.python_component import PythonComponent
from .python_graphics import PythonGraphics


def dispatch_python_event[ClipboardType: ClipboardBackend](
    mut app: App[PythonComponent], mut graphics: PythonGraphics,
    event: Event, mut clipboard: ClipboardType,
) raises -> Bool:
    graphics.sync(app.component, app.view)
    var changed = graphics.dispatch(event, app.view, app.focus_id())
    # Plot zoom gets the wheel before enclosing viewports. Other events still
    # reach App so native focus, pointer press and component hooks are retained.
    if event.kind == SCROLL_KIND and changed:
        return True
    return app.dispatch_with_clipboard(event, clipboard) or changed


def render_python_component(
    mut app: App[PythonComponent], mut window: MacOSWindow,
    mut renderer: MacOSRenderer, mut graphics: PythonGraphics,
    mut scene_renderer: MacOSCanvasSceneRenderer,
) raises:
    graphics.sync(app.component, app.view)
    app.render(renderer)
    graphics.render(scene_renderer)
    window.present()


def run_python_component(instance: PythonObject, title: String, width: Float32, height: Float32) raises:
    var component = PythonComponent(instance)
    var graphics = PythonGraphics()
    var window = MacOSWindow()
    var renderer = MacOSRenderer(present_on_end_frame=False, canvas_placeholders=False)
    var scene_renderer = MacOSCanvasSceneRenderer()
    window.open(WindowConfig(title, width, height))
    try:
        var size = window.size()
        var app = App[PythonComponent](component, Rect(0, 0, size.width, size.height))
        var clipboard = MacOSClipboard()
        var last_time = window.clock_nanoseconds()
        var last_tick = last_time
        _ = app.tick(0)
        render_python_component(app, window, renderer, graphics, scene_renderer)
        var interval = max(Float32(0.001), window.frame_interval_seconds())
        while window.is_open():
            window.pump()
            if not window.is_open():
                break
            var now = window.clock_nanoseconds()
            var changed = app.advance_driver_time(now, last_time, last_tick, interval)
            var event = window.poll_event()
            while event.kind != NONE_KIND:
                changed = dispatch_python_event(app, graphics, event, clipboard) or changed
                event = window.poll_event()
            if changed or app.needs_frame():
                render_python_component(app, window, renderer, graphics, scene_renderer)
            if window.is_open():
                # Deadline calculation stays under the GIL. Only the native
                # wait releases it, permitting background Python threads.
                var wait = app.host_wait_seconds(
                    window.clock_nanoseconds(), last_time, last_tick, interval,
                )
                with GILReleased(Python()):
                    window.wait_for_work(wait)
    except err:
        window.close()
        raise err
