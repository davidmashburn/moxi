from std.ffi import external_call
from std.sys import argv
from moxi import WindowConfig
from moxi.authoring import deliver
from moxi.macos import MacOSRenderer
from moxi.native_instance import MacOSWindowInstance
from fixtures import FIELD, SKETCH, ReaderApp, app_at, catalog, control, edit, editor_id, require
from reader import CLOSE, FOLLOW, REMEMBER


def frame(mut app: ReaderApp, mut win: MacOSWindowInstance, mut renderer: MacOSRenderer) raises:
    win.activate()
    while win.transport.event_queue_depth() > 0:
        _ = app.dispatch(win.poll_event())
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def press(mut app: ReaderApp, mut win: MacOSWindowInstance, mut renderer: MacOSRenderer, label: String) raises:
    win.activate()
    require(external_call["moxi_probe_press", Int32](Int32(control(app, label))) != 0, "AX press failed")
    frame(app, win, renderer)


def main() raises:
    var lib = catalog()
    var a = app_at(lib, FIELD)
    var b = app_at(lib, SKETCH)
    var left = MacOSWindowInstance()
    var right = MacOSWindowInstance()
    var renderer = MacOSRenderer()
    left.open(WindowConfig("Bookmark source", 412, 280), 40, 120)
    frame(a, left, renderer)
    right.open(WindowConfig("Bookmark destination", 412, 280), 480, 120)
    frame(b, right, renderer)
    require(left.handle != right.handle and left.is_open() and right.is_open(), "expected two live windows")
    var editor = editor_id(a, "Field notes Beacon")
    require(editor == editor_id(b, "Sketchbook Beacon"), "expected equal editor IDs")
    var stale = a.component.queue(edit(editor))
    require(not deliver(b, stale), "destination accepted source edit before handoff")
    press(a, left, renderer, REMEMBER)
    press(a, left, renderer, CLOSE)
    lib[].books[0].title = "Travel notes"
    lib[].books[1].title = "Field notes"
    press(b, right, renderer, FOLLOW)
    var target = editor_id(b, "Travel notes Beacon")
    require(not deliver(b, stale) and not deliver(a, stale), "stale event accepted after handoff")
    external_call["moxi_probe_focus", NoneType](Int32(target))
    frame(b, right, renderer)
    require(b.focus_id() == target and external_call["moxi_probe_editor_has_focus", Int32]() != 0, "destination editor not focused")
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(b, right, renderer)
    require(lib[].books[0].beacon == "Native: committed text." and lib[].books[1].beacon == "Sketchbook Beacon." and
            lib[].books[0].atlas == "Field notes Atlas." and lib[].books[1].atlas == "Sketchbook Atlas.", "edit reached wrong page")
    var args = argv()
    if len(args) == 2:
        var path = String(args[1])
        require(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()) != 0, "capture failed")
    press(a, left, renderer, FOLLOW)
    require(editor_id(a, "Travel notes Beacon") != editor and not deliver(a, stale), "source reopened stale editor")
    left.close()
    right.close()
    print("PASS two AppKit windows, AX bookmark handoff, native destination edit and source reopen")
