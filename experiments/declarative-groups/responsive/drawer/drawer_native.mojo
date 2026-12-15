"""Exercise the drawer edit through AppKit's resize, accessibility and text callbacks."""
from std.ffi import external_call
from std.sys import argv
from moxi import Rect, WindowConfig
from moxi.macos import MacOSWindow, MacOSRenderer
from desk import DrawerWorkspace, DETAIL, DRAWER, PINNED, PIN, OPEN, CLOSE
from drawer_check import Trial, editor_at, find, require


def frame(mut app: Trial, mut window: MacOSWindow, mut renderer: MacOSRenderer) raises:
    while window.event_queue_depth() > 0:
        _ = app.dispatch(window.poll_event())
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def button(mut app: Trial, mut window: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    require(external_call["moxi_probe_press", Int32](Int32(find(app, label))) != 0, "AX press failed")
    frame(app, window, renderer)


def capture(name: String) raises:
    var args = argv()
    if len(args) > 1:
        var path = args[1] + "/" + name + ".png"
        var c_path = path.as_c_string_span()
        require(external_call["moxi_replay_capture", Int32](c_path.ptr()) != 0, "capture failed")


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi drawer comparison", 1040, 610))
    var size = window.size()
    var app = Trial(DrawerWorkspace(), Rect(0, 0, size.width, size.height))
    frame(app, window, renderer)
    var primary = editor_at(app, DETAIL)
    external_call["moxi_probe_focus", NoneType](Int32(primary))
    frame(app, window, renderer)
    require(app.focus_id() == primary and external_call["moxi_probe_editor_has_focus", Int32]() != 0, "focus failed")
    external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(4))
    capture("wide")
    external_call["moxi_replay_resize", NoneType](Float32(480), Float32(610))
    frame(app, window, renderer)
    require(app.root_bounds.width == 480 and editor_at(app, DRAWER) == primary and app.focus_id() == primary, "native resize changed primary")
    require(external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 4, "move lost native selection")
    capture("drawer")
    var marked_text = String("かな")
    external_call["moxi_probe_editor_mark", NoneType](marked_text.as_c_string_span().ptr())
    frame(app, window, renderer)
    require(external_call["moxi_probe_editor_has_marked", Int32]() != 0, "failed to establish native marked text")
    button(app, window, renderer, PIN)
    var copy = editor_at(app, PINNED)
    require(copy != primary and app.focus_id() == primary and external_call["moxi_probe_editor_has_marked", Int32]() != 0, "pin disturbed active composition")
    external_call["moxi_probe_focus", NoneType](Int32(copy))
    frame(app, window, renderer)
    require(app.focus_id() == copy and external_call["moxi_probe_editor_has_marked", Int32]() == 0, "copy inherited composition")
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(app, window, renderer)
    require(app.component.host.root.draft.atlas == "Native: committed text." and app.component.host.ui.controls[app.component.host.ui.index(primary)].editor.text == app.component.host.root.draft.atlas, "native edit failed to synchronize")
    capture("pinned")
    button(app, window, renderer, CLOSE)
    require(external_call["moxi_probe_editor_has_focus", Int32]() == 0 and app.focus_id() != copy, "hidden editor retained focus")
    button(app, window, renderer, OPEN)
    require(editor_at(app, DRAWER) == primary and editor_at(app, PINNED) == copy, "reopen changed identities")
    external_call["moxi_replay_resize", NoneType](Float32(1040), Float32(610))
    frame(app, window, renderer)
    require(editor_at(app, DETAIL) == primary and editor_at(app, PINNED) == copy, "wide return changed identities")
    external_call["moxi_window_close", NoneType]()
    print("PASS native selection, pin during composition, copy focus and commit, close/reopen and wide return")
