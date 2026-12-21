"""Exercise the scratchpad with synthetic observations.

Run with `mojo run -I src experiments/scratchpad/test_panel.mojo`.

Optional AppKit smoke test: build with -D PANEL_NATIVE=1 and link the
tests/native_lifecycle_probe.m and native/macos_text.m objects, Cocoa and CoreText. Set MOXI_LIFECYCLE_CAPTURE_DIR
to an existing directory for a content-view PNG.
"""

from std.ffi import external_call
from std.sys.defines import get_defined_int
from moxi import test_check
from moxi.accessibility import ACTION_PRESS, ROLE_BUTTON
from moxi.backend import BACKEND_MACOS_APPKIT
from moxi.event import (
    Event, KeyEvent, PointerEvent, SemanticActionEvent, TextInputEvent,
    KEY_ENTER, KEY_TAB, MOD_SHIFT, NONE_KIND, POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND, POINTER_UP_KIND,
)
from moxi.frame import FramePacket, submit_frame
from moxi.geometry import Point
from moxi.macos import MacOSWindow
from moxi.native_frame import NativeFrameRenderer
from panel import (
    ACCEPT, IDLE, PROPOSE, REJECT, REOPEN, RESET, SET_SEVEN,
    DIAGNOSTIC, METRIC_BASE, OBSERVED, PEER, REVISION, SAVE_STATUS, VALUE_BASE,
    Panel, PanelState, headless, window_config,
)


def seed() -> PanelState:
    return PanelState([1, 2, 3, 4, 5], ["15", "3", "11", "5"], "1", True, "Peer B synced")


def pending() -> PanelState:
    var state = seed()
    state.pending = True
    state.author = "Scripted assistant"
    state.observed = "revision 1   /   [1, 2, 3, 4, 5]"
    return state^


def check_inputs(packet: FramePacket):
    var ax_count = 0
    var focused = 0
    test_check(packet.semantics.is_valid())
    for node in packet.semantics.nodes:
        if node.role != ROLE_BUTTON:
            continue
        ax_count += 1
        if node.focused:
            focused += 1
            test_check(node.enabled)
        test_check(node.enabled == node.supports_action(ACTION_PRESS))
        var button = node.bounds
        var point = Point(button.x + button.width / 2, button.y + button.height / 2)
        var expected = node.id if node.enabled else IDLE
        var panel = Panel()
        test_check(panel.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)), packet.semantics) == IDLE)
        test_check(panel.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)), packet.semantics) == expected)
        test_check(panel.dispatch(Event(TextInputEvent(node.hint.lower())), packet.semantics) == expected)
        test_check(panel.dispatch(Event(KeyEvent(ord(node.hint))), packet.semantics) == expected)
        test_check(panel.dispatch(Event(SemanticActionEvent(node.id, ACTION_PRESS)), packet.semantics) == expected)
        _ = panel.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)), packet.semantics)
        _ = panel.dispatch(Event(PointerEvent(POINTER_CANCEL_KIND, point)), packet.semantics)
        test_check(panel.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)), packet.semantics) == IDLE)
    test_check(focused == 1 and ax_count == 6)


def native_check() raises:
    var window = MacOSWindow()
    window.open(window_config())
    var renderer = NativeFrameRenderer[BACKEND_MACOS_APPKIT]()
    var panel = Panel()
    var state = pending()
    var packet = panel.frame(state, window.metrics())
    submit_frame(window, renderer, packet)
    external_call["moxi_lifecycle_press", NoneType](Int32(SET_SEVEN))
    window.pump()
    var event = window.poll_event()
    var edits = 0
    while event.kind != NONE_KIND:
        if panel.dispatch(event, packet.semantics) == SET_SEVEN:
            edits += 1
        event = window.poll_event()
    test_check(edits == 1)
    state.values[2] = 7
    state.metrics = ["19", "3.8", "19", "7"]
    state.revision = "2"
    state.diagnostic = "The third value changed from 3 to 7. Review the observed revision."
    packet = panel.frame(state, window.metrics())
    submit_frame(window, renderer, packet)
    test_check(window.command_overflow_count() == 0)
    var name = String("scratchpad.png")
    external_call["moxi_lifecycle_snapshot", NoneType](name.as_c_string_span().ptr(), Int32(0))
    window.close()
    renderer.release_resources()
    print("PASS native frame and AX press")


def check_refresh_during_press() raises:
    for action in [RESET, SET_SEVEN]:
        var panel = Panel()
        var state = seed()
        var initial = panel.frame(state)
        var button = initial.semantics.node_for_id(action).bounds
        var point = Point(button.x + button.width / 2, button.y + button.height / 2)
        var down = Event(PointerEvent(POINTER_DOWN_KIND, point))
        var up = Event(PointerEvent(POINTER_UP_KIND, point))
        test_check(panel.dispatch(down, initial.semantics) == IDLE)
        _ = panel.frame(state)
        test_check(panel.pressed == action)
        state.revision = "2"
        state.sum_squares = "55"
        var newer = panel.frame(state)
        test_check(newer.semantics.node_for_id(action).enabled)
        test_check(panel.dispatch(up, newer.semantics) == IDLE)
        test_check(panel.dispatch(down, newer.semantics) == IDLE)
        test_check(panel.dispatch(up, newer.semantics) == action)


def main() raises:
    check_refresh_during_press()
    var panel = Panel()
    var initial = panel.frame(seed())
    check_inputs(initial)
    test_check(initial.semantics.node_for_id(SET_SEVEN).focused)
    test_check(initial.semantics.node_for_id(ACCEPT).enabled == False)
    test_check(initial.semantics.node_for_id(METRIC_BASE + 4).id == -1)
    var first = headless(initial)
    test_check(first.checksum() == headless(initial).checksum())
    _ = panel.dispatch(Event(KeyEvent(KEY_TAB, MOD_SHIFT)), initial.semantics)
    test_check(panel.focus == REOPEN)
    _ = panel.dispatch(Event(KeyEvent(KEY_TAB)), initial.semantics)
    test_check(panel.focus == SET_SEVEN)
    _ = panel.dispatch(Event(KeyEvent(KEY_TAB)), initial.semantics)
    test_check(panel.dispatch(Event(KeyEvent(KEY_ENTER)), initial.semantics) == PROPOSE)
    var state = pending()
    var review = panel.frame(state)
    check_inputs(review)
    test_check(review.semantics.node_for_id(REJECT).focused)
    test_check(panel.dispatch(Event(TextInputEvent("x")), review.semantics) == REJECT)
    test_check(panel.dispatch(Event(TextInputEvent("7")), review.semantics) == SET_SEVEN)
    state.values[2] = 7
    state.metrics = ["19", "3.8", "19", "7"]
    state.revision = "2"
    state.saved = False
    var edited = panel.frame(state)
    check_inputs(edited)
    test_check(edited.semantics.node_for_id(REVISION).label == "Revision 2")
    test_check(edited.semantics.node_for_id(PEER).label == "Peer B synced")
    test_check(edited.semantics.node_for_id(SAVE_STATUS).label == "Unsaved")
    test_check(edited.semantics.node_for_id(VALUE_BASE + 2).label == "7")
    test_check(edited.semantics.node_for_id(METRIC_BASE + 1).label == "3.8")
    test_check("revision 1" in edited.semantics.node_for_id(OBSERVED).label)
    test_check(panel.dispatch(Event(TextInputEvent("a")), edited.semantics) == ACCEPT)
    state.pending = False
    state.diagnostic = "Stale proposal. Request a fresh observation."
    var stale = panel.frame(state)
    test_check(stale.semantics.node_for_id(DIAGNOSTIC).label == state.diagnostic)
    test_check(panel.dispatch(Event(TextInputEvent("a")), stale.semantics) == IDLE)
    state.diagnostic = "Accepted"
    state.sum_squares = "95"
    state.saved = True
    var accepted = panel.frame(state)
    check_inputs(accepted)
    test_check(accepted.semantics.node_for_id(METRIC_BASE + 4).label == "95")
    test_check(accepted.semantics.node_for_id(SAVE_STATUS).label == "Saved")
    test_check(accepted.semantics.node_for_id(RESET).enabled)
    var last = headless(accepted)
    test_check(first.checksum() != last.checksum())
    state.sum_squares = "96"
    test_check(headless(panel.frame(state)).checksum() != last.checksum())
    print("PASS headless frames, focus, keyboard, pointer, AX, proposal and diagnostics")
    comptime if get_defined_int["PANEL_NATIVE", 0]() == 1:
        native_check()
