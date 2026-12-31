"""Mac host and deterministic replay using the real window and AX callbacks."""

from std.ffi import external_call
from std.sys import argv
from persistence import Persistence
from export_moths import export_moths
from std.time import perf_counter_ns
from gesture_test import gestures
from std.sys.defines import get_defined_int
from std.testing import assert_equal, assert_true, assert_false
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import NONE_KIND
from moxi.frame import submit_frame
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from panel import IDLE
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from view import View, config
from workspace import (
    Workspace, A_LEFT, A_RIGHT, A_UNDO, B_LEFT, B_RIGHT, B_UNDO, LINK, SUGGEST, CONFIRM,
    DISCARD, TEAL, IRIS, CORAL, REFRESH, RESTORE_LEFT, KEEP, PAIR, PREVIEW,
)


comptime EXPORT_MODE = "export"
comptime WINDOW_MODE = "window"


def check(step: Int, app: Workspace, view: View) raises:
    assert_equal(view.first.left, app.a.suggested if app.preview else app.a.replica.color(LEFT_WING))
    assert_equal(view.second.left, app.b.replica.color(LEFT_WING))
    assert_equal(view.first.right, app.a.replica.color(RIGHT_WING))
    assert_equal(view.second.right, app.b.replica.color(RIGHT_WING))
    if step == 1:
        assert_false(app.connected)
        assert_equal(app.a.replica.color(RIGHT_WING), DEFAULT_RGB)
        assert_equal(app.b.replica.color(LEFT_WING), DEFAULT_RGB)
    elif step == 2:
        assert_true(app.connected)
        assert_equal(app.a.replica.color(RIGHT_WING), IRIS)
        assert_equal(app.b.replica.color(LEFT_WING), TEAL)
    elif step == 3:
        assert_true(app.a.pending > 0)
        assert_equal(app.a.replica.color(LEFT_WING), TEAL)
    elif step == 4:
        assert_true(app.a.stale())
    elif step == 5:
        assert_false(app.a.stale())
        assert_true(app.a.pending > 1)
        assert_equal(app.a.observed, IRIS)
        assert_equal(app.a.replica.color(LEFT_WING), IRIS)
    elif step == 6:
        assert_equal(app.a.pending, 0)
        assert_equal(app.b.replica.color(LEFT_WING), IRIS)
    elif step == 8:
        assert_equal(app.b.replica.color(LEFT_WING), CORAL)
    elif step == 9:
        assert_equal(app.b.replica.color(LEFT_WING), IRIS)
        assert_equal(app.a.replica.color(RIGHT_WING), IRIS)
    elif step == 11:
        assert_equal(app.a.replica.color(LEFT_WING), IRIS)
        assert_equal(app.b.replica.color(LEFT_WING), DEFAULT_RGB)

    elif step == 12:
        assert_equal(app.b.replica.color(LEFT_WING), IRIS)
    elif step == 17:
        assert_true(app.left.available and app.right.available)
        assert_equal(app.left.rgb, TEAL)
        assert_equal(app.right.rgb, TEAL)
        assert_equal(app.a.replica.color(LEFT_WING), DEFAULT_RGB)
    elif step == 18:
        assert_false(app.left.available)
        assert_true(app.right.available)
        assert_equal(app.b.replica.color(LEFT_WING), TEAL)
    elif step == 19:
        assert_false(app.choosing())
        assert_equal(app.b.replica.color(RIGHT_WING), DEFAULT_RGB)
    elif step == 20:
        assert_equal(app.b.replica.color(LEFT_WING), DEFAULT_RGB)

    elif step == 22:
        assert_true(app.preview and app.a.paired)
        assert_equal(app.a.suggested, IRIS)
        assert_equal(app.a.replica.color(LEFT_WING), DEFAULT_RGB)
        assert_equal(app.b.replica.color(LEFT_WING), DEFAULT_RGB)
    elif step == 23:
        assert_true(app.a.stale())
        assert_false(app.preview)
    elif step == 25:
        assert_true(app.preview)
        assert_equal(app.a.suggested, TEAL)
    elif step == 26:
        assert_false(app.preview)
        assert_equal(app.a.replica.color(LEFT_WING), DEFAULT_RGB)
    elif step == 27:
        assert_false(app.preview)
        assert_equal(app.b.replica.color(LEFT_WING), TEAL)


def read_fixture() raises -> String:
    with open("examples/vector_editor/fixtures/moth.svg", "r") as file:
        return file.read()


def main() raises:
    comptime replay = get_defined_int["INK_REPLAY", 0]()
    var args = argv()
    if len(args) != 3 and len(args) != 4:
        raise Error("Expected window session or export session destination")
    var location = String(args[2])
    var svg = read_fixture()
    var store = Persistence(location, svg)
    if args[1] == EXPORT_MODE:
        if len(args) != 4 or not location:
            raise Error("Expected an existing session and a new export directory")
        var saved = store.restore(existing_only=True)
        export_moths(saved, svg, String(args[3]))
        print("Reopened both exported Ink drawings.")
        return
    if args[1] != WINDOW_MODE or len(args) != 3:
        raise Error("Expected a window or export command")
    var app = store.restore()
    var view = View(svg)
    comptime if replay:
        gestures(svg)
    var window = MacOSWindow()
    var renderer = NativeFrameRenderer[BACKEND_MACOS_APPKIT]()
    window.open(config())
    var frame = view.frame(app, window.metrics())
    submit_frame(window, renderer, frame)
    var steps = [A_LEFT, B_RIGHT, LINK, SUGGEST, B_LEFT, REFRESH, DISCARD,
                 SUGGEST, CONFIRM, A_UNDO, LINK, B_LEFT, B_UNDO,
                 A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, LINK, RESTORE_LEFT, KEEP, A_UNDO,
                 PAIR, PREVIEW, B_RIGHT, REFRESH, PREVIEW, PREVIEW, CONFIRM]
    var step = 0
    while window.is_open():
        comptime if replay:
            if step == len(steps):
                break
            assert_true(frame.semantics.is_valid())
            if step == 0:
                external_call["scratchpad_key", NoneType](Int32(ord("q")))
            else:
                external_call["moxi_lifecycle_press", NoneType](Int32(steps[step]))
        window.pump()
        if not window.is_open():
            break
        var event = window.poll_event()
        var handled = 0
        var start = 0
        var redraw = False
        while event.kind != NONE_KIND:
            var action = view.input.dispatch(event, frame.semantics)
            if action != IDLE:
                comptime if replay:
                    start = Int(perf_counter_ns())
                app.dispatch(action, view.shown, view.generation)
                # A failed or competing save aborts before the next frame.
                store.save(app)
                comptime if replay:
                    assert_equal(action, steps[step])
                    handled += 1
            redraw = True
            event = window.poll_event()
        if redraw:
            frame = view.frame(app, window.metrics())
            submit_frame(window, renderer, frame)
        comptime if replay:
            var elapsed = Int(perf_counter_ns()) - start
            assert_equal(handled, 1)
            print("step", step, "action", steps[step], "submit_us", elapsed // 1000, "exchange_us", app.exchange_ns // 1000)
            check(step, app, view)
            var name = String("step-", step, ".png")
            external_call["moxi_lifecycle_snapshot", NoneType](name.as_c_string_span().ptr(), Int32(0))
            step += 1
        else:
            window.wait_for_work(-1)
    if window.is_open():
        window.close()
    renderer.release_resources()
    comptime if replay:
        assert_equal(step, len(steps))
        print("PASS AppKit sync, review, conflict recovery, local undo and paired private preview")
        print("Full renders", view.bitmaps.renders, "shared cache hits", view.bitmaps.hits)
        assert_true(view.bitmaps.hits > 0)
