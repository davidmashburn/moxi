"""Run the native Mojo gearbox; optional first argument chooses a session file."""

from moxi.system_services import application_support_directory
from std.sys import argv
from moxi.desktop import DesktopWindowInstance
from moxi.window import WindowConfig
from moxi.event import NONE_KIND
from moxi.session_file import SessionFile
from gearbox_demo.model import GearboxState
from gearbox_demo.controller import Gearbox


def main() raises:
    var args = argv()
    var path = args[1] if len(args) > 1 else String(
        application_support_directory(), "/Moxi/gearbox-mojo.json",
    )
    var session = SessionFile[GearboxState](path)
    var gearbox = Gearbox()
    var restored = session.restore(gearbox.state)
    gearbox.session_status = "Restored" if restored else "New session"
    var saved = gearbox.state
    var window = DesktopWindowInstance()
    var config = WindowConfig("Moxi · Gearbox · Mojo", 860, 590)
    config.set_min_size(760, 550)
    window.open(config, 70, 850)
    window.set_history(gearbox.history.can_undo(gearbox.state), gearbox.history.can_redo(gearbox.state))
    window.submit(gearbox.frame(window.size()))
    print("Gearbox session:", path)
    while window.is_open():
        window.pump()
        var dirty = False
        for _ in range(128):
            var event = window.poll_event()
            if event.kind == NONE_KIND: break
            dirty = gearbox.dispatch(event) or dirty
        if not gearbox.history.is_gesture_active() and gearbox.state != saved:
            session.save(gearbox.state)
            saved = gearbox.state
            gearbox.session_status = "Saved"
            dirty = True
        if dirty and window.is_open():
            window.set_history(gearbox.history.can_undo(gearbox.state), gearbox.history.can_redo(gearbox.state))
            window.submit(gearbox.frame(window.size()))
        if window.is_open(): window.wait(60)
    # A normal close also finalizes a captured gesture, without saving capture.
    _ = gearbox.finish_capture()
    session.save(gearbox.state)
    window.close()
