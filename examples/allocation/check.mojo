"""Replay the experiment through the displayed window's native AX buttons."""
from moxi import desktop_replay
from moxi import desktop_frame
from std.ffi import external_call
from std.os import getenv
from moxi import KEY_ENTER
from window import AllocationApp, open_window
from moxi.event import NONE_KIND
from moxi.desktop import DesktopWindow, DesktopRenderer


def control(app: AllocationApp, label: String, enabled: Bool = True) raises -> Int:
    var snapshot = app.accessibility()
    for node in snapshot.nodes:
        if node.label == label and node.enabled == enabled:
            return node.id
    raise Error("Missing control or wrong state: " + label)


def press(mut app: AllocationApp, mut window: DesktopWindow, mut renderer: DesktopRenderer, label: String) raises:
    desktop_replay.control_press(Int32(control(app, label)))
    drain(app, window, renderer)


def drain(mut app: AllocationApp, mut window: DesktopWindow, mut renderer: DesktopRenderer) raises:
    window.pump()
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = app.dispatch(event)
        event = window.poll_event()
    app.render(renderer)


def capture(var name: String):
    desktop_replay.control_snapshot(name, Int32(0))


def capture_layout(name: String) raises:
    var directory = getenv("MOXI_ALLOCATION_LAYOUT_DIR", "")
    if directory:
        var path = directory + "/" + name
        if not desktop_replay.capture(path):
            raise Error("Could not save layout capture")


def resize(mut app: AllocationApp, mut window: DesktopWindow, mut renderer: DesktopRenderer, width: Int, height: Int) raises:
    desktop_replay.resize(Float32(width), Float32(height))
    drain(app, window, renderer)
    if app.root_bounds.width != Float32(width) or app.root_bounds.height != Float32(height):
        raise Error("Native content size did not change")
    var bottom = Float32(0)
    for node in app.view.children:
        var box = node.bounds
        if box.y < bottom or box.y + box.height > Float32(height):
            raise Error("Overlapping or offscreen row: " + node.text)
        var text = node.text
        var needed = desktop_frame.text_width(text, node.style.font_size)
        if needed > box.width:
            raise Error("Clipped row: " + text)
        bottom = box.y + box.height
    print("Layout", width, height, "bottom", bottom)


def tab(mut app: AllocationApp, mut window: DesktopWindow, mut renderer: DesktopRenderer, var label: String, reverse: Bool = False) raises:
    external_call["allocation_tab", NoneType](Int32(reverse))
    drain(app, window, renderer)
    var expected = control(app, label)
    if app.focus_id() != expected or not external_call["allocation_visible_focus", Int32](Int32(expected), label.as_c_string_span().ptr()):
        raise Error("Expected visible native focus on " + label + ", got " + String(app.focus_id()))
    print("Shift-Tab" if reverse else "Tab", label, app.view.bounds_for(expected).y)


def main() raises:
    var window = DesktopWindow()
    var app = open_window(window)
    var renderer = DesktopRenderer()
    app.render(renderer)
    _ = control(app, "No allocation promoted.")
    _ = control(app, "Commons    |    4 gardens   /   4 grove   /   4 play    |    Fern short 2   /   Ash short 1   /   Pip met")
    capture("01-baseline.png")
    press(app, window, renderer, "Fern: set garden minimum to 5")
    press(app, window, renderer, "Ash: set grove minimum to 6")
    press(app, window, renderer, "Pip: set play minimum to 5")
    _ = control(app, "Minimums: Fern 5 gardens   /   Ash 6 grove   /   Pip 5 play")
    press(app, window, renderer, "Ash: set grove minimum to 5")
    press(app, window, renderer, "Pip: set play minimum to 4")
    _ = control(app, "Commons    |    4 gardens   /   4 grove   /   4 play    |    Fern short 1   /   Ash short 1   /   Pip met")
    capture("02-preference.png")
    press(app, window, renderer, "All branches: set supply to 13")
    _ = control(app, "Orchard    |    7 gardens   /   3 grove   /   3 play    |    Fern met   /   Ash short 2   /   Pip short 1")
    _ = control(app, "Glade    |    4 gardens   /   6 grove   /   3 play    |    Fern short 1   /   Ash met   /   Pip short 1")
    _ = control(app, "Commons    |    5 gardens   /   4 grove   /   4 play    |    Fern met   /   Ash short 1   /   Pip met")
    capture("03-shared.png")
    press(app, window, renderer, "Commons: move one play plot to grove")
    _ = control(app, "Commons    |    5 gardens   /   5 grove   /   3 play    |    Fern met   /   Ash met   /   Pip short 1")
    capture("04-override.png")
    press(app, window, renderer, "Review a proposal")
    press(app, window, renderer, "Review Glade next")
    press(app, window, renderer, "Review Commons next")
    _ = control(app, "Promote Commons", False)
    var reason = String("Keep five garden and grove plots; revisit play space.")
    var id = control(app, "Decision reason")
    desktop_replay.control_set_value(Int32(id), reason)
    drain(app, window, renderer)
    press(app, window, renderer, "Promote Commons")
    _ = control(app, reason)
    _ = control(app, "Fern met   /   Ash met   /   Pip short 1")
    capture("05-promoted.png")
    press(app, window, renderer, "Edit assumptions")
    press(app, window, renderer, "Commons: restore the play plot")
    _ = control(app, "Commons    |    5 gardens   /   4 grove   /   4 play    |    Fern met   /   Ash short 1   /   Pip met")
    _ = control(app, "Fern met   /   Ash met   /   Pip short 1")
    capture("06-retained.png")
    press(app, window, renderer, "Review a proposal")
    press(app, window, renderer, "Undo promotion")
    _ = control(app, "No allocation promoted.")
    _ = control(app, "Undo promotion", False)
    _ = control(app, "Commons    |    5 gardens   /   4 grove   /   4 play    |    Fern met   /   Ash short 1   /   Pip met")
    capture("07-undo.png")
    press(app, window, renderer, "Edit assumptions")
    resize(app, window, renderer, 540, 420)
    resize(app, window, renderer, 420, 360)
    _ = control(app, "Commons    |    5 gardens   /   4 grove   /   4 play    |    Fern met   /   Ash short 1   /   Pip met")
    for label in ["Fern: set garden minimum to 6", "Ash: set grove minimum to 6",
                  "Pip: set play minimum to 5", "All branches: set supply to 12",
                  "Commons: move one play plot to grove", "Review a proposal"]:
        tab(app, window, renderer, label)
    capture_layout("compact-edit.png")
    tab(app, window, renderer, "Commons: move one play plot to grove", True)
    tab(app, window, renderer, "Review a proposal")
    desktop_replay.key(Int32(KEY_ENTER), Int32(0))
    drain(app, window, renderer)
    tab(app, window, renderer, "Review Orchard next")
    tab(app, window, renderer, "Decision reason")
    capture_layout("compact-reason.png")
    tab(app, window, renderer, "Promote Commons")
    desktop_replay.key(Int32(KEY_ENTER), Int32(0))
    drain(app, window, renderer)
    tab(app, window, renderer, "Undo promotion")
    resize(app, window, renderer, 420, 690)
    resize(app, window, renderer, 420, 360)
    capture_layout("compact-promoted.png")
    tab(app, window, renderer, "Promote Commons", True)
    tab(app, window, renderer, "Decision reason", True)
    resize(app, window, renderer, 900, 720)
    _ = control(app, reason)
    press(app, window, renderer, "Edit assumptions")
    press(app, window, renderer, "Fern: set garden minimum to 6")
    press(app, window, renderer, "Pip: set play minimum to 5")
    # All three owners short, plus a retained decision, at the narrowest width.
    resize(app, window, renderer, 420, 690)
    resize(app, window, renderer, 420, 360)
    _ = control(app, "Commons    |    5 gardens   /   4 grove   /   4 play    |    Fern short 1   /   Ash short 1   /   Pip short 1")
    capture_layout("compact-retained.png")
    print("PASS allocation session: owners, inheritance, local transfer, decision snapshot, undo")
