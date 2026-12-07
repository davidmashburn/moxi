from std.ffi import external_call
from check import Trial, find
from model import PrintSettings
from moxi import BUTTON_KIND, CHECKBOX_KIND, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.event import NONE_KIND
from moxi.macos import MacOSRenderer, MacOSWindow


def activate(mut app: Trial, mut window: MacOSWindow, mut renderer: MacOSRenderer, kind: Int, label: String) raises:
    var target = find(app, kind, label)
    if target < 0:
        raise Error("missing native target " + label)
    external_call["moxi_lifecycle_press", NoneType](Int32(target))
    window.pump()
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = app.dispatch(event)
        event = window.poll_event()
    app.render(renderer)


def main() raises:
    var window = MacOSWindow()
    window.open(WindowConfig("Print settings", 480, 420))
    var renderer = MacOSRenderer()
    var app = Trial(HandlerHost(PrintSettings(False, 1, False)), Rect(0, 0, 480, 420))
    app.render(renderer)
    activate(app, window, renderer, CHECKBOX_KIND, "Two-sided")
    activate(app, window, renderer, CHECKBOX_KIND, "Flip on short edge")
    activate(app, window, renderer, BUTTON_KIND, "Add copy")
    if not app.component.root.short_edge or app.component.root.copies != 2:
        raise Error("print settings did not receive the native actions")
    var filename = String("duplex.png")
    external_call["moxi_lifecycle_snapshot", NoneType](filename.as_c_string_span().ptr(), Int32(0))
    activate(app, window, renderer, CHECKBOX_KIND, "Two-sided")
    if app.component.root.duplex or find(app, CHECKBOX_KIND, "Flip on short edge") >= 0:
        raise Error("one-sided mode did not hide binding")
    print("PASS native duplex, binding and copy controls")
