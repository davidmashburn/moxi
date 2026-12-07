"""The finite native checks and interactive demo share this actual host loop."""
from moxi import App
from moxi.authoring import HandlerHost
from moxi.event import NONE_KIND
from moxi.macos import MacOSRenderer, MacOSWindow
from toolbar import Toolbar, shortcut


struct Driver:
    var previous: Int
    var next_check: Int

    def __init__(out self, now: Int):
        self.previous = now
        self.next_check = now

    def step(mut self, mut app: App[HandlerHost[Toolbar]], mut window: MacOSWindow, mut renderer: MacOSRenderer) raises:
        window.pump()
        var now = window.clock_nanoseconds()
        if now >= self.next_check:
            var before = app.component.root.fingerprint
            var old_error = app.component.root.error
            app.component.root.reload()
            if app.component.root.fingerprint != before or app.component.root.error != old_error:
                app.component.refresh()
                app.rebuild()
            self.next_check = now + 250000000
        var event = window.poll_event()
        while event.kind != NONE_KIND:
            if not shortcut(app, event):
                _ = app.dispatch(event)
            event = window.poll_event()
        _ = app.tick(Float32(now - self.previous) / 1000000000.0)
        self.previous = now
        if app.needs_frame():
            app.render(renderer)
