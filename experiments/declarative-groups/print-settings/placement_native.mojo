from std.ffi import external_call
from std.sys import argv
from moxi import App, Rect, WindowConfig
from moxi.authoring import HandlerHost, update_model
from moxi.event import NONE_KIND
from moxi.macos import MacOSRenderer, MacOSWindow
from placement_check import FOOTER, TOOLBAR, Placement, button_id


def press(target: Int):
    external_call["moxi_lifecycle_press", NoneType](Int32(target))


def check[typed: Bool]() raises:
    comptime Model = Placement[typed]
    var window = MacOSWindow()
    window.open(WindowConfig("Command placement", 480, 420))
    var app = App(HandlerHost(Model(True, True, 0)), Rect(0, 0, 480, 420))
    var renderer = MacOSRenderer()
    app.render(renderer)
    var toolbar = button_id(app, TOOLBAR)
    var footer = button_id(app, FOOTER)
    press(toolbar)
    press(footer)
    update_model(app, Model.move_to_footer)
    app.render(renderer)
    window.pump()
    var source_events = 0
    var footer_events = 0
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        var before = app.component.root.copies
        _ = app.dispatch(event)
        if event.is_activation():
            if event.target == toolbar:
                source_events += 1
                if app.component.root.copies != before:
                    raise Error("native toolbar press reached a live command after removal")
            if event.target == footer:
                footer_events += 1
                if app.component.root.copies != before + 1:
                    raise Error("native footer press missed surviving command")
        event = window.poll_event()
    if source_events != 1 or footer_events != 1 or app.component.root.copies != 1:
        raise Error(String("unexpected native deliveries: toolbar ", source_events, " footer ", footer_events, " copies ", app.component.root.copies))
    print("PASS two AppKit presses crossed a rerender; only the surviving footer ran")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == "blocks":
        check[False]()
    elif len(args) == 2 and args[1] == "calls":
        check[True]()
    else:
        raise Error("expected blocks or calls")
