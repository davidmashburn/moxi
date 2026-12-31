"""A single AppKit window containing two independently undoable drawings."""

from std.ffi import external_call
from std.sys import argv
from std.sys.defines import get_defined_int
from std.testing import assert_equal, assert_true
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import NONE_KIND
from moxi.frame import submit_frame
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from moxi.window import WindowConfig
from duet import Duet
from duet_sample import example
from duet_view import DuetView, WIDTH, HEIGHT, BRUSH_WIDTH
from duet_replay import Rehearsal, FINISHED


def main() raises:
    comptime replay = get_defined_int["INK_REPLAY", 0]()
    var args = argv()
    var app = Duet()
    if len(args) == 2 and args[1] == "--example" and not replay:
        example(app, BRUSH_WIDTH)
    elif len(args) != 1:
        raise Error("Expected duet [--example]")
    var view = DuetView()
    var window = MacOSWindow()
    var config = WindowConfig("Moxi Ink · Duet", WIDTH, HEIGHT)
    config.set_min_size(WIDTH, HEIGHT)
    var renderer = NativeFrameRenderer[BACKEND_MACOS_APPKIT]()
    window.open(config)
    var frame = view.frame(app, window.metrics())
    submit_frame(window, renderer, frame)
    var test = Rehearsal()
    while window.is_open():
        comptime if replay:
            if test.step == FINISHED:
                break
            assert_true(frame.semantics.is_valid())
            test.drive(app, window.metrics())
        window.pump()
        if not window.is_open():
            break
        var redraw = False
        var event = window.poll_event()
        while event.kind != NONE_KIND:
            if view.respond(app, event, frame.semantics):
                redraw = True
            event = window.poll_event()
        if redraw:
            frame = view.frame(app, window.metrics())
            submit_frame(window, renderer, frame)
        comptime if replay:
            external_call["duet_check_queue", NoneType]()
            test.check(app)
        else:
            window.wait_for_work(-1)
    if window.is_open():
        window.close()
    renderer.release_resources()
    comptime if replay:
        assert_equal(test.step, FINISHED)
        print("PASS Duet native drawing, merge, private reflection, peer edit, approval and selective history")
