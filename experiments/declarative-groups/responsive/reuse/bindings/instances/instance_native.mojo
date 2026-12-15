from std.ffi import external_call
from std.sys import argv
from moxi import Event, Rect, TextInputEvent, WindowConfig
from moxi.authoring import deliver
from moxi.macos import MacOSRenderer, MacOSWindow
from fixture import ShelfApp, app_at, button, editor, require
from shelf import SWITCH, CLOSE, OPEN, REPLACE, REMEMBER, MARK


def frame(mut app: ShelfApp, mut window: MacOSWindow, mut renderer: MacOSRenderer) raises:
    while window.event_queue_depth() > 0:
        _ = app.dispatch(window.poll_event())
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def press(mut app: ShelfApp, mut window: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    require(external_call["moxi_probe_press", Int32](Int32(button(app, label))) != 0, "AX press rejected")
    frame(app, window, renderer)


def focus(mut app: ShelfApp, mut window: MacOSWindow, mut renderer: MacOSRenderer, id: Int) raises:
    external_call["moxi_probe_focus", NoneType](Int32(id))
    frame(app, window, renderer)
    require(app.focus_id() == id and external_call["moxi_probe_editor_has_focus", Int32]() != 0,
            "field did not acquire native focus")


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi notebooks", 540, 720))
    var size = window.size()
    var app = app_at(Rect(0, 0, size.width, size.height))
    frame(app, window, renderer)
    press(app, window, renderer, REMEMBER)
    var west = editor(app, "West Atlas")
    focus(app, window, renderer, west)
    external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(3))
    var old_y = app.view.bounds_for(west).y
    press(app, window, renderer, SWITCH)
    require(editor(app, "West Atlas") == west and app.view.bounds_for(west).y > old_y and app.focus_id() == west,
            "reorder lost the focused West editor")
    require(external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 3,
            "native selection lost on reorder")
    var args = argv()
    if len(args) == 2:
        var path = String(args[1])
        require(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()) != 0, "capture failed")
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(app, window, renderer)
    require(app.component.root.west.atlas == "Native: committed text." and app.component.root.east.atlas == "East Atlas.",
            "native edit reached wrong notebook")
    var event = Event(TextInputEvent("!"))
    event.set_target(west)
    var stale = app.component.queue(event)
    press(app, window, renderer, REPLACE)
    var replacement = editor(app, "New West Atlas")
    require(replacement != west and not deliver(app, stale), "replacement accepted retired input")
    press(app, window, renderer, MARK)
    require(not app.component.root.mark_applied and app.component.root.west.beacon == "New West Beacon.", "old reference changed replacement")
    press(app, window, renderer, CLOSE)
    press(app, window, renderer, OPEN)
    var reopened = editor(app, "New West Atlas")
    require(reopened != replacement and not deliver(app, stale), "reopen revived retired input")
    focus(app, window, renderer, reopened)
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(app, window, renderer)
    press(app, window, renderer, REMEMBER)
    press(app, window, renderer, MARK)
    var root = app.component.root
    require(root.west.atlas == "Native: committed text." and root.west.beacon == "Marked." and
            root.east.atlas == "East Atlas." and root.east.beacon == "East Beacon.", "bad final notebook contents")
    external_call["moxi_window_close", NoneType]()
    print("PASS native focus, selection, reorder, edit, replace, close/reopen and fresh reference")
