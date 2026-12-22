from std.ffi import external_call
from std.sys import argv
from moxi import Rect, WindowConfig
from moxi.authoring import HandlerHost
from moxi.macos import MacOSRenderer, MacOSWindow
from lesson_check import Lesson, buttons, editors, require, shown
from editors import Workspace


def frame(mut app: Lesson, mut win: MacOSWindow, mut renderer: MacOSRenderer) raises:
    while win.event_queue_depth() > 0:
        _ = app.dispatch(win.poll_event())
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def press(mut app: Lesson, mut win: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    var ids = buttons(app, label)
    require(len(ids) > 0 and external_call["moxi_probe_press", Int32](Int32(ids[0])) != 0, "AX press failed")
    frame(app, win, renderer)


def focus(mut app: Lesson, mut win: MacOSWindow, mut renderer: MacOSRenderer, id: Int) raises:
    external_call["moxi_probe_focus", NoneType](Int32(id))
    frame(app, win, renderer)
    require(app.focus_id() == id and external_call["moxi_probe_editor_has_focus", Int32]() != 0, "native focus missing")


def main() raises:
    var win = MacOSWindow()
    var renderer = MacOSRenderer()
    win.open(WindowConfig("Keyed editors lesson", 520, 740))
    var size = win.size()
    var app = Lesson(HandlerHost(Workspace()), Rect(0, 0, size.width, size.height))
    frame(app, win, renderer)
    press(app, win, renderer, "Pin first draft")
    var first = editors(app)[0]
    var pin = editors(app)[2]
    focus(app, win, renderer, first)
    external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(3))
    var y = app.view.bounds_for(first).y
    press(app, win, renderer, "Reverse")
    require(app.focus_id() == first and editors(app)[1] == first and app.view.bounds_for(first).y > y, "focused editor did not move")
    require(external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 3,
            "selection did not follow draft")
    focus(app, win, renderer, pin)
    external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(2))
    press(app, win, renderer, "Move pin above")
    require(editors(app)[0] == pin and app.focus_id() == pin and app.view.bounds_for(pin).y < app.view.bounds_for(first).y,
            "moving pin above list lost focused presentation")
    require(external_call["moxi_probe_editor_has_focus", Int32]() != 0 and external_call["moxi_probe_selection_start", Int32]() == 0 and
            external_call["moxi_probe_selection_length", Int32]() == 2, "moving pin lost native selection")
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(app, win, renderer)
    require(shown(app, first) == "Native: committed text." and shown(app, pin) == shown(app, first) and
            shown(app, editors(app)[1]) == "Second", "native edit did not reach both copies exclusively")
    var args = argv()
    if len(args) == 2:
        var path = String(args[1])
        require(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()) != 0, "capture failed")
    press(app, win, renderer, "Move pin below")
    press(app, win, renderer, "Clear draft")
    require(shown(app, editors(app)[0]) == "" and shown(app, pin) == "Native: committed text." and
            len(buttons(app, "Clear draft")) == 2, "conditional clear failed")
    press(app, win, renderer, "New drafts")
    require(len(editors(app)) == 2 and shown(app, editors(app)[0]) == "New first", "native reset failed")
    external_call["moxi_window_close", NoneType]()
    print("PASS native selection through reverse, shared pin edit, conditional clear and reset")
