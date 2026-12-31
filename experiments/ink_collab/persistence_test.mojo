"""Run against disposable paths in persistence.sh only."""

from std.sys import argv
from std.testing import assert_true, assert_false, assert_equal, assert_raises
from persistence import Persistence
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from session import NO_REQUEST, DENIED
from workspace import (
    Workspace, A_LEFT, A_RIGHT, B_LEFT, B_RIGHT, LINK, SUGGEST,
    RESTORE_LEFT, TEAL, IRIS,
)


comptime SEED = "seed"
comptime MERGE = "merge"
comptime OFFLINE = "offline"
comptime CONNECTED = "connected"
comptime REFUSE = "refuse"


@no_inline
def _press(mut app: Workspace, action: Int) raises:
    var generation = app.generation
    var shown = app.a.pending
    app.dispatch(action, shown, generation)


@no_inline
def _seed(path: String) raises:
    var disabled = Persistence("")
    var scratch = disabled.restore()
    disabled.save(scratch)
    var store = Persistence(path)
    var app = store.restore()
    var other = Persistence(path)
    var stale = other.restore()
    _press(app, A_LEFT)
    _press(app, B_LEFT)
    _press(app, B_RIGHT)
    _press(app, SUGGEST)
    assert_equal(app.a.pending, 1)
    store.save(app)
    _press(stale, A_RIGHT)
    with assert_raises():
        other.save(stale)


@no_inline
def _offline(app: Workspace) raises:
    assert_false(app.connected)
    assert_equal(app.a.replica.color(LEFT_WING), TEAL)
    assert_equal(app.a.replica.color(RIGHT_WING), DEFAULT_RGB)
    assert_equal(app.b.replica.color(LEFT_WING), IRIS)
    assert_equal(app.b.replica.color(RIGHT_WING), IRIS)


@no_inline
def _merge(path: String) raises:
    var store = Persistence(path)
    var app = store.restore()
    _offline(app)
    assert_equal(app.a.pending, NO_REQUEST)
    assert_false(app.a.undo())
    assert_false(app.b.undo())
    _press(app, SUGGEST)
    assert_true(app.a.pending > 1)
    assert_equal(app.a.accept(1, True), DENIED)
    _press(app, LINK)
    assert_true(app.choosing())
    assert_equal(app.left.rgb, TEAL)
    store.save(app)


@no_inline
def _connected(path: String) raises:
    var store = Persistence(path)
    var app = store.restore()
    assert_true(app.connected and app.choosing())
    assert_true(app.left.by_a)
    assert_equal(app.a.pending, NO_REQUEST)
    assert_false(app.a.undo())
    assert_false(app.b.undo())
    _press(app, RESTORE_LEFT)
    assert_false(app.choosing())
    assert_equal(app.b.replica.color(LEFT_WING), TEAL)
    assert_equal(app.b.replica.color(RIGHT_WING), IRIS)
    assert_true(app.a.replica._doc.store.client_id > 2)
    assert_equal(app.a.replica.version(LEFT_WING),
                 String(app.a.replica._doc.store.client_id, "/0"))
    _press(app, LINK)
    _press(app, A_RIGHT)
    _press(app, B_RIGHT)
    store.save(app)
    var next = Persistence(path)
    var again = next.restore()
    assert_false(again.connected)
    _press(again, LINK)
    assert_true(again.right.available)
    assert_false(again.left.available)


def main() raises:
    var args = argv()
    var path = args[1]
    var phase = args[2]
    if phase == SEED:
        _seed(path)
    elif phase == MERGE:
        _merge(path)
    elif phase == OFFLINE:
        var store = Persistence(path)
        _offline(store.restore())
    elif phase == CONNECTED:
        _connected(path)
    elif phase == REFUSE:
        var store = Persistence(path)
        with assert_raises():
            _ = store.restore()
    else:
        raise Error("Unexpected persistence trial phase")
