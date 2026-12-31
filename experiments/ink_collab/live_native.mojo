"""One native process per local Ink artist. See live.md for the room layout."""

from std.ffi import external_call
from std.os import mkdir
from std.sys import argv
from std.sys.defines import get_defined_int
from std.testing import assert_equal, assert_false
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import NONE_KIND
from moxi.frame import submit_frame
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from edition import publish_edition
from export_moths import _write_and_reopen
from live import Live, private_path
from live_replay import Replay
from room_limit import load_history
from live_view import LiveView, live_config
from mailbox import Mailbox, create_room
from moth import project_moth
from panel import IDLE
from persistence import Persistence
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from session import NO_REQUEST
from workspace import TEAL

comptime INIT = "init"
comptime EDITION = "edition"
comptime EXPORT = "export"
comptime WINDOW = "window"


@no_inline
def _export(room: String, svg: String, member: Int, dest: String) raises:
    var box = Mailbox(room, svg, member, read_only=True)
    var store = Persistence(private_path(room, box), svg)
    var saved = store.restore(existing_only=True)
    ref art = saved.a.replica
    var drawing = project_moth(svg, art.color(LEFT_WING), art.color(RIGHT_WING))
    comptime if get_defined_int["INK_REPLAY", 0]():
        assert_equal(art.color(LEFT_WING), DEFAULT_RGB)
        assert_equal(art.color(RIGHT_WING), TEAL)
        assert_equal(saved.a.pending, NO_REQUEST)
        assert_equal(saved.pins.revision, 0)
        assert_false(saved.preview)
    mkdir(dest)
    _write_and_reopen(dest + "/drawing.svg", drawing)


@no_inline
def _open(room: String, svg: String, member: Int, full_room: Bool = False) raises:
    comptime replay = get_defined_int["INK_REPLAY", 0]()
    var app = Live(room, svg, member)
    comptime if replay:
        if full_room:
            _ = load_history(app)
    var view = LiveView(svg)
    var window = MacOSWindow()
    var renderer = NativeFrameRenderer[BACKEND_MACOS_APPKIT]()
    window.open(live_config(member))
    external_call["trial_place_artist", NoneType](Int32(member))
    var frame = view.frame(app, window.metrics())
    submit_frame(window, renderer, frame)
    var test = Replay(room, full_room)
    while window.is_open():
        var testing = False
        comptime if replay:
            testing = test.ready(app, view, frame)
            if test.step == len(test.steps):
                break
            if testing and (test.step == 8 or test.step == 11 or test.step == 7):
                test.capture(String("before-", test.step, ".png"))
        window.pump()
        if not window.is_open():
            break
        var event = window.poll_event()
        var handled = 0
        var redraw = False
        while event.kind != NONE_KIND:
            var action = view.respond(event, frame.semantics)
            if action != IDLE:
                comptime if replay:
                    assert_equal(action, test.action)
                    handled += 1
                app.dispatch(action, view.shown, view.generation,
                             view.pin_revision, view.last_revision)
            redraw = True
            event = window.poll_event()
        if app.poll() or redraw:
            frame = view.frame(app, window.metrics())
            submit_frame(window, renderer, frame)
        comptime if replay:
            if testing:
                test.check(app, view, handled)
            window.wait_for_work(0.015)
        else:
            window.wait_for_work(Float32(0.15) if app.online else Float32(-1))
    if window.is_open():
        window.close()
    renderer.release_resources()
    comptime if replay:
        assert_equal(test.step, len(test.steps))
        print("PASS AppKit artist", member, "sent", app.sent(), "seen", app.seen())


def main() raises:
    var args = argv()
    if len(args) < 3:
        raise Error("Expected init, window, edition or export and a local room")
    var room = String(args[2])
    var svg: String
    with open("examples/vector_editor/fixtures/moth.svg", "r") as file:
        svg = file.read()
    comptime if get_defined_int["INK_REPLAY", 0]():
        if args[1] == "full-room" and len(args) == 3:
            create_room(room, svg)
            _open(room, svg, 1, True)
            return
    if args[1] == INIT and len(args) == 3:
        create_room(room, svg)
    elif args[1] == EXPORT and len(args) == 5:
        _export(room, svg, Int(args[3]), String(args[4]))
    elif ((args[1] == WINDOW and len(args) == 4)
          or (args[1] == EDITION and len(args) == 5)):
        var member = Int(args[3])
        if member != 1 and member != 2:
            raise Error("Expected artist 1 or 2")
        var path = String(room, "/artist-", member, ".lock")
        var fd = external_call["trial_lock_regular_file", Int32](path.as_c_string_span().ptr())
        if fd < 0:
            raise Error("Cannot claim this artist. Close the other window or check the room.")
        try:
            if args[1] == EDITION:
                var name = String(args[4])
                if not name or "/" in name or name == "." or name == "..":
                    raise Error("Give a new directory name beside the original room")
                publish_edition(room, svg, member, String(room, "/../", name))
            else:
                _open(room, svg, member)
        finally:
            _ = external_call["close", Int32](fd)
    else:
        raise Error("Expected init ROOM, window ROOM MEMBER, edition ROOM MEMBER NEW_NAME, or export ROOM MEMBER NEW_DIRECTORY")
