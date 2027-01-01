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
from duet import Duet, FIRST, SECOND, SYNC, REFLECT, ACCEPT
from duet_export import drawing_svg
from duet_sample import example
from duet_view import DuetView, WIDTH, HEIGHT, BRUSH_WIDTH
from duet_replay import Rehearsal, FINISHED


@no_inline
def _save(mut app: Duet, artist: Int):
    if not app.approve_save(artist):
        return
    try:
        var data = drawing_svg(app, artist)
        var saved = external_call["duet_save", Int32](
            Int32(artist), data.as_c_string_span().ptr(), Int64(data.byte_length())
        )
        if saved > 0:
            app.status = String("Saved Artist ", "A" if artist == FIRST else "B",
                                "’s page. The editable SVG omits private previews and Undo history.")
        elif saved == 0:
            app.status = "Save canceled."
        else:
            app.status = "Could not write the file. Try another location."
    except:
        app.status = "Could not encode this drawing. Your strokes are still here."


def main() raises:
    comptime replay = get_defined_int["INK_REPLAY", 0]()
    var args = argv()
    var app = Duet()
    if len(args) == 2 and args[1] == "--example" and not replay:
        example(app, BRUSH_WIDTH)
    elif len(args) == 2 and args[1] == "--check" and not replay:
        example(app, BRUSH_WIDTH)
        app.act(FIRST, SYNC, 0)
        app.act(FIRST, REFLECT, 0)
        app.act(FIRST, ACCEPT, app.ticket(FIRST))
        if (not app.linked or len(app.picture(SECOND).marks) != 3
                or not app.approve_save(SECOND)
                or not drawing_svg(app, SECOND).startswith("<svg")):
            raise Error("Could not prepare a shared drawing")
        print("Duet ready. Linked, reflected and encoded three marks in memory.")
        return
    elif len(args) != 1:
        raise Error("Expected duet [--example | --check]")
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
        if view.save_artist >= 0:
            _save(app, view.save_artist)
            view.save_artist = -1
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
