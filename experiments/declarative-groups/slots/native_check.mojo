from std.ffi import external_call
from check import Trial, find
from card import Desk
from moxi import BUTTON_KIND, LABEL_KIND, Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.event import NONE_KIND
from moxi.macos import MacOSRenderer, MacOSWindow


def press(mut app: Trial, mut window: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    var id = find(app, 3, BUTTON_KIND, label)
    if id < 0:
        raise Error("missing third card button: " + label)
    external_call["moxi_lifecycle_press", NoneType](Int32(id))
    window.pump()
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = app.dispatch(event)
        event = window.poll_event()
    app.render(renderer)


def snapshot(var filename: String):
    external_call["moxi_lifecycle_snapshot", NoneType](filename.as_c_string_span().ptr(), Int32(0))


def main() raises:
    var window = MacOSWindow()
    window.open(WindowConfig("Draft card slots", 480, 520))
    var app = Trial(HandlerHost(Desk()), Rect(0, 0, 480, 520))
    var renderer = MacOSRenderer()
    app.render(renderer)
    snapshot("empty.png")
    press(app, window, renderer, "Start a draft")
    if not app.component.root.cards.entries[2].value.draft:
        raise Error("the third card did not open")
    snapshot("open.png")
    press(app, window, renderer, "Close draft")
    if find(app, 3, LABEL_KIND, "This card is available") < 0:
        raise Error("closing the third card did not restore the empty state")
    print("PASS native slot open and close")
