from std.ffi import external_call
from moxi import Rect, WindowConfig
from moxi.macos import MacOSRenderer, MacOSWindow
from drawer_native import capture
from drawer_check import require
from review import ReviewWorkspace, ACTIVE, REFERENCE, NEXT, PIN, DETAIL, CONTEXT, DRAWER
from review_check import QueueApp, button, editor


def frame(mut app: QueueApp, mut window: MacOSWindow, mut renderer: MacOSRenderer) raises:
    while window.event_queue_depth() > 0:
        _ = app.dispatch(window.poll_event())
    external_call["moxi_window_text_editor_key", NoneType](Int32(app.focus_id()))
    app.render(renderer)


def press(mut app: QueueApp, mut window: MacOSWindow, mut renderer: MacOSRenderer, label: String) raises:
    require(external_call["moxi_probe_press", Int32](Int32(button(app, label))) != 0, "AX press rejected")
    frame(app, window, renderer)


def main() raises:
    var window = MacOSWindow()
    var renderer = MacOSRenderer()
    window.open(WindowConfig("Moxi review queue", 1040, 610))
    var size = window.size()
    var app = QueueApp(ReviewWorkspace(), Rect(0, 0, size.width, size.height))
    frame(app, window, renderer)
    press(app, window, renderer, PIN)
    var held = editor(app, REFERENCE, CONTEXT)
    external_call["moxi_probe_focus", NoneType](Int32(held))
    frame(app, window, renderer)
    require(external_call["moxi_probe_editor_has_focus", Int32]() != 0, "pinned editor is not first responder")
    external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(3))
    press(app, window, renderer, NEXT)
    var active = editor(app, ACTIVE, DETAIL)
    capture("wide")
    external_call["moxi_replay_resize", NoneType](Float32(480), Float32(610))
    frame(app, window, renderer)
    require(app.root_bounds.width == 480 and editor(app, ACTIVE, DRAWER) == active, "resize lost active editor")
    require(editor(app, REFERENCE, CONTEXT) == held and app.focus_id() == held, "resize lost pinned editor")
    require(external_call["moxi_probe_selection_start", Int32]() == 1 and external_call["moxi_probe_selection_length", Int32]() == 3, "resize lost native selection")
    capture("compact")
    var committed_text = String("Native: committed text.")
    external_call["moxi_probe_editor_commit", NoneType](committed_text.as_c_string_span().ptr())
    frame(app, window, renderer)
    require(app.component.host.root.atlas == "Native: committed text." and app.component.host.root.beacon == "Confirm the figures.", "native pin commit reached wrong document")
    external_call["moxi_replay_resize", NoneType](Float32(1040), Float32(610))
    frame(app, window, renderer)
    require(editor(app, REFERENCE, CONTEXT) == held and editor(app, ACTIVE, DETAIL) == active, "wide return remounted editors")
    external_call["moxi_window_close", NoneType]()
    print("PASS native pin focus, selection across review switch and resize, independent edit and wide return")
