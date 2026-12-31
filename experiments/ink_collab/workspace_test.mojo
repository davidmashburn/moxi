"""Review controls must act on the request and alternatives that were shown."""

from std.testing import assert_true, assert_false, assert_equal
from ymo.binary import bytes_equal
from moxi.capability_types import CAPABILITY_DISABLED, CALLER_AGENT
from policy import ACCEPT, PROPOSE, RELEASE
from session import NO_REQUEST
from workspace import (
    Workspace, LINK, A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, A_UNDO, B_UNDO,
    SUGGEST, CONFIRM, REFRESH, DISCARD, RESTORE_LEFT, RESTORE_RIGHT, KEEP,
    TEAL, IRIS, CORAL, PAIR, PIN, FIRST_PIN, _suggest,
)
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB


@no_inline
def press(mut w: Workspace, action: Int) raises:
    var pending = w.a.pending
    var generation = w.generation
    var pins = w.pins.revision
    w.dispatch(action, pending, generation, pins)


@no_inline
def _deny(mut w: Workspace, action: Int, gate: String, paired: Bool) raises:
    var art = w.a.replica.update()
    var peer = w.b.replica.update()
    var pending = w.a.pending
    var next_id = w.a._next
    var attempts = w.a._policy._bus.total_invocations
    assert_true(w.a._policy._bus.set_enabled(gate, False))
    press(w, action)
    var invocation = w.a._policy._bus.last_invocation
    assert_equal(invocation.caller, CALLER_AGENT)
    assert_equal(invocation.capability_name, gate)
    assert_equal(w.a._policy._bus.last_result.status, CAPABILITY_DISABLED)
    assert_false(w.a._policy._bus.approval_matches(invocation))
    assert_equal(w.a._policy._bus.total_invocations, attempts + (2 if gate == PROPOSE else 1))
    if gate == RELEASE:
        assert_equal(invocation.arguments, '{"wings":[0,1]}' if paired else '{"wings":[0]}')
    assert_equal(w.a._next, next_id)
    assert_equal(w.a.pending, pending)
    assert_true(bytes_equal(art, w.a.replica.update()))
    assert_true(bytes_equal(peer, w.b.replica.update()))
    assert_true(w.a._policy._bus.set_enabled(gate, True))


@no_inline
def _gates(paired: Bool) raises:
    var w = Workspace()
    press(w, LINK)
    var action = PAIR if paired else SUGGEST
    for gate in [RELEASE, PROPOSE]:
        _deny(w, action, gate, paired)
    assert_equal(w.a.pending, NO_REQUEST)
    press(w, action)
    var first = w.a.pending
    assert_true(first != NO_REQUEST)
    assert_equal(w.a.paired, paired)
    assert_equal(w.a.suggested, IRIS if paired else CORAL)
    press(w, A_RIGHT if paired else A_LEFT)
    assert_true(w.a.stale())
    var attempts = w.a._policy._bus.total_invocations
    w.dispatch(REFRESH, first + 1, 0)
    press(w, action)
    assert_equal(w.a._policy._bus.total_invocations, attempts)
    for gate in [RELEASE, PROPOSE]:
        _deny(w, REFRESH, gate, paired)
        assert_true(w.a.stale())
        assert_equal(w.a.suggested, IRIS if paired else CORAL)
    press(w, REFRESH)
    var fresh = w.a.pending
    assert_true(fresh > first and not w.a.stale())
    assert_equal(w.a.paired, paired)
    assert_equal(w.a.suggested, CORAL)
    _deny(w, CONFIRM, ACCEPT, paired)
    var denied = w.a._policy._bus.last_invocation
    w.dispatch(CONFIRM, first, 0)
    assert_equal(w.a.pending, fresh)
    press(w, CONFIRM)
    var approved = w.a._policy._bus.last_invocation
    assert_equal(approved.capability_name, ACCEPT)
    assert_true(approved.request_id != denied.request_id)
    assert_true(approved.approval_token != denied.approval_token)
    assert_false(w.a._policy._bus.approval_matches(approved))
    assert_equal(w.a.pending, NO_REQUEST)
    assert_equal(w.b.replica.color(LEFT_WING), CORAL)


@no_inline
def _local_pin() raises:
    var w = Workspace()
    press(w, PAIR)
    var original = w.a.pending
    assert_true(w.a._policy._bus.set_enabled(RELEASE, False))
    var attempts = w.a._policy._bus.total_invocations
    press(w, PIN)
    press(w, DISCARD)
    w.dispatch(SUGGEST, original, 0)
    assert_equal(w.a._policy._bus.total_invocations, attempts)
    press(w, FIRST_PIN)
    assert_equal(w.a._policy._bus.total_invocations, attempts + 1)
    assert_equal(w.a._policy._bus.last_invocation.capability_name, PROPOSE)
    assert_true(w.a.pending > original and w.a.paired and w.preview)
    assert_equal(w.a.suggested, IRIS)
    w.dispatch(CONFIRM, original, 0)
    assert_equal(w.a.replica.color(LEFT_WING), DEFAULT_RGB)
    press(w, CONFIRM)
    assert_equal(w.a.replica.color(LEFT_WING), IRIS)


def _palette() raises:
    assert_equal(_suggest(DEFAULT_RGB), CORAL)
    assert_equal(_suggest(CORAL), IRIS)
    assert_equal(_suggest(DEFAULT_RGB, IRIS), TEAL)
    assert_equal(_suggest(TEAL, IRIS), CORAL)
    assert_equal(_suggest(IRIS, DEFAULT_RGB), CORAL)
    assert_equal(_suggest(CORAL, TEAL), IRIS)
    assert_equal(_suggest(TEAL, CORAL), CORAL)


def review() raises:
    var w = Workspace()
    press(w, LINK)
    press(w, SUGGEST)
    var id = w.a.pending
    press(w, B_RIGHT)
    assert_false(w.a.stale())
    press(w, B_LEFT)
    assert_true(w.a.stale())
    var before = w.a.replica.update()
    # Accept queued against the previous view must leave Refresh possible.
    w.dispatch(CONFIRM, id, 0)
    assert_equal(w.a.pending, id)
    assert_true(w.a.stale())
    assert_true(w.a.changed(LEFT_WING))
    assert_false(w.a.changed(RIGHT_WING))
    assert_true(bytes_equal(before, w.a.replica.update()))
    w.dispatch(REFRESH, id + 1, 0)
    assert_equal(w.a.pending, id)
    press(w, REFRESH)
    assert_true(w.a.pending > id)
    assert_false(w.a.stale())
    var refreshed = w.status.copy()
    w.dispatch(CONFIRM, id, 0)
    assert_equal(w.status, refreshed)
    w.dispatch(DISCARD, id, 0)
    assert_true(w.a.pending > id)
    assert_true(bytes_equal(before, w.a.replica.update()))
    var fresh = w.a.pending
    press(w, CONFIRM)
    var approved = w.status.copy()
    var committed = w.a.replica.update()
    w.dispatch(CONFIRM, fresh, 0)
    assert_equal(w.status, approved)
    assert_true(bytes_equal(committed, w.a.replica.update()))
    assert_equal(w.b.replica.color(LEFT_WING), CORAL)
    press(w, A_UNDO)
    assert_equal(w.b.replica.color(LEFT_WING), IRIS)


def alternatives() raises:
    var w = Workspace()
    for action in [A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, LINK]:
        press(w, action)
    assert_true(w.left.available and w.right.available)
    assert_equal(w.left.rgb, TEAL)
    assert_equal(w.right.rgb, TEAL)
    var previous = w.generation
    press(w, LINK)
    assert_false(w.choosing())
    press(w, RESTORE_LEFT)
    assert_equal(w.a.replica.color(LEFT_WING), IRIS)
    press(w, LINK)
    assert_true(w.choosing())
    var before = w.a.replica.update()
    w.dispatch(RESTORE_LEFT, 0, previous)
    w.dispatch(KEEP, 0, previous)
    assert_true(bytes_equal(before, w.a.replica.update()))
    assert_true(w.choosing())
    press(w, B_LEFT)
    assert_false(w.left.available)
    assert_true(w.right.available)
    press(w, RESTORE_LEFT)
    assert_equal(w.a.replica.color(LEFT_WING), DEFAULT_RGB)
    press(w, RESTORE_RIGHT)
    assert_false(w.choosing())
    assert_equal(w.b.replica.color(RIGHT_WING), TEAL)
    press(w, A_UNDO)
    assert_equal(w.b.replica.color(RIGHT_WING), IRIS)


def same_color() raises:
    var w = Workspace()
    for action in [A_LEFT, A_LEFT, B_LEFT, B_LEFT, LINK]:
        press(w, action)
    assert_false(w.choosing())
    press(w, LINK)
    press(w, B_RIGHT)
    press(w, B_UNDO)
    press(w, LINK)
    assert_false(w.choosing())
    assert_equal(w.a.replica.color(RIGHT_WING), DEFAULT_RGB)


def main() raises:
    _palette()
    _gates(False)
    _gates(True)
    _local_pin()
    review()
    alternatives()
    same_color()
    print("PASS palette scopes, recoverable denials, local pins, published request IDs, lost fills, reconnect, stale reapply and undo")
