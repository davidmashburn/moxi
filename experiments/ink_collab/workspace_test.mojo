"""Review controls must act on the request and alternatives that were shown."""

from std.testing import assert_true, assert_false, assert_equal
from ymo.binary import bytes_equal
from workspace import (
    Workspace, LINK, A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, A_UNDO, B_UNDO,
    SUGGEST, CONFIRM, REFRESH, DISCARD, RESTORE_LEFT, RESTORE_RIGHT, KEEP,
    TEAL, IRIS, CORAL,
)
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB


@no_inline
def press(mut w: Workspace, action: Int) raises:
    var pending = w.a.pending
    var generation = w.generation
    w.dispatch(action, pending, generation)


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
    review()
    alternatives()
    same_color()
    print("PASS published request IDs, lost fills, reconnect, stale reapply and undo")
