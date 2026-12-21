"""Run on macOS with a database path. The probe build drives actual AX presses."""

from std.ffi import external_call
from std.sys import argv
from std.time import perf_counter_ns
from std.sys.defines import get_defined_int
from std.testing import assert_equal, assert_true
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import NONE_KIND, KEY_DOWN_KIND, KEY_TAB
from moxi.frame import submit_frame
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from panel import (
    Panel, window_config, IDLE, PROPOSE, ACCEPT, SET_SEVEN, REJECT, REOPEN, RESET,
    METRIC_NAME_BASE, METRIC_BASE,
)
from model import Scratchpad, STALE, APPLIED, inspect_revision
from trace import ProbeTrace, replay
from pair import exercise_pair


def main() raises:
    var args = argv()
    if len(args) < 2 or not args[1] or args[1].startswith("--"):
        raise Error("usage: scratchpad PATH_TO_DATABASE")
    if len(args) >= 3 and args[2] == "--inspect":
        if len(args) > 4 or (len(args) == 4 and not args[3]):
            raise Error("usage: scratchpad PATH_TO_DATABASE --inspect [REVISION]")
        print(inspect_revision(args[1], args[3] if len(args) == 4 else ""))
        return
    comptime scripted = get_defined_int["SCRATCHPAD_PROBE", 0]()
    var follow = False
    comptime if not scripted:
        if len(args) > 3 or (len(args) == 3 and args[2] != "--follow"):
            raise Error("usage: scratchpad PATH_TO_DATABASE [--follow | --inspect [REVISION]]")
        follow = len(args) == 3
    var checked = Int(perf_counter_ns())
    var app = Scratchpad(args[1], recording=Bool(scripted))
    var trace = ProbeTrace()
    var window = MacOSWindow()
    var renderer = NativeFrameRenderer[BACKEND_MACOS_APPKIT]()
    var panel = Panel()
    window.open(window_config())
    var packet = panel.frame(app.state(), window.metrics())
    submit_frame(window, renderer, packet)
    comptime if scripted:
        if len(args) == 4 and (args[3] == "author" or args[3] == "peer"):
            exercise_pair(args[3] == "author", app, window, renderer, panel, packet)
            window.close()
            renderer.release_resources()
            return
        if len(args) == 4 and args[3] == "restore":
            assert_equal(app.revision, 3)
            assert_equal(app.pending, False)
            assert_equal(app.left.to_json(), '[1,2,7,4,5,"sum of square"]')
            assert_equal(app.left.to_json(), app.right.to_json())
            assert_equal(app.extra, "95")
            assert_true(packet.semantics.is_valid())
            assert_equal(packet.semantics.node_for_id(METRIC_NAME_BASE + 4).label, "Sum of squares")
            assert_equal(packet.semantics.node_for_id(METRIC_BASE + 4).label, "95")
            var name = String("restored.png")
            external_call["moxi_lifecycle_snapshot", NoneType](
                name.as_c_string_span().ptr(), Int32(0)
            )
            window.close()
            renderer.release_resources()
            print("PASS fresh AppKit process restored both peers and the accepted result")
            return
    var steps = [PROPOSE, REJECT, PROPOSE, SET_SEVEN, ACCEPT, PROPOSE, ACCEPT, REOPEN, RESET]
    var step = 0
    while window.is_open():
        comptime if scripted:
            if step == len(steps):
                break
            if step == 0:
                external_call["scratchpad_key", NoneType](Int32(9))
                external_call["scratchpad_key", NoneType](Int32(13))
            elif step == 1:
                external_call["scratchpad_key", NoneType](Int32(ord("x")))
            elif step == 8:
                external_call["scratchpad_reset_keys", NoneType]()
            else:
                external_call["moxi_lifecycle_press", NoneType](Int32(steps[step]))
        window.pump()
        if not window.is_open():
            break
        var event = window.poll_event()
        var handled = 0
        while event.kind != NONE_KIND:
            var action = panel.dispatch(event, packet.semantics)
            if action != IDLE:
                app.dispatch_visible(action, packet.semantics)
                comptime if scripted:
                    assert_equal(action, steps[step])
                    handled += 1
            packet = panel.frame(app.state(), window.metrics())
            submit_frame(window, renderer, packet)
            comptime if scripted:
                # Capture only the test's intentional input and focus events.
                # Exclude window moves, arbitrary text and OS notifications.
                if action != IDLE or (event.kind == KEY_DOWN_KIND and event.key == KEY_TAB):
                    trace.record(event, action, app, packet)
            event = window.poll_event()
        comptime if scripted:
            assert_equal(handled, 1)
            assert_equal(window.command_overflow_count(), 0)
            assert_true(packet.semantics.is_valid())
            if step == 1:
                assert_equal(app.pending, False, "reject left proposal pending")
                assert_equal(app.revision, 1, "reject wrote a revision")
            elif step == 4:
                assert_equal(app.diagnostic, STALE)
            elif step == 6:
                assert_equal(app.diagnostic, APPLIED)
            elif step == 7:
                assert_equal(app.extra, "95")
                assert_equal(app.revision, 3)
            elif step == 8:
                assert_equal(app.revision, 4, "held key committed additional resets")
                assert_equal(app.metrics[2], "11")
                assert_equal(app.extra, "")
            if len(args) == 4 and args[3] == "close":
                if step == 6:
                    window.close()
                    renderer.release_resources()
                    return
                step += 1
                continue
            var name = String("step-", step, ".png")
            external_call["moxi_lifecycle_snapshot", NoneType](
                name.as_c_string_span().ptr(), Int32(0)
            )
            step += 1
        else:
            if window.is_open():
                if follow:
                    var now = Int(perf_counter_ns())
                    if now - checked >= 250_000_000:
                        checked = now
                        if app.follow_once():
                            packet = panel.frame(app.state(), window.metrics())
                            submit_frame(window, renderer, packet)
                    window.wait_for_work(0.25)
                else:
                    window.wait_for_work(-1)
    comptime if scripted:
        assert_equal(step, len(steps))
        print("PASS AppKit approval, rejection, peer edit, recovery and reset")
    if window.is_open():
        window.close()
    renderer.release_resources()
    comptime if scripted:
        trace.save(args[2])
        replay(args[2], args[1] + ".replay")
