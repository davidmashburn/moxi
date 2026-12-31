"""Two event loops with controlled delivery, restarted by live_test.sh."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true, assert_raises
from ymo.binary import bytes_equal
from ymo.journal import Journal
from live import Live, SHARE, PAUSE
from mailbox import create_room
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from session import NO_REQUEST
from workspace import (
    A_LEFT, A_RIGHT, A_UNDO, SUGGEST, PAIR, PREVIEW, PIN, REFRESH,
    CONFIRM, RESTORE_LEFT, RESTORE_RIGHT, KEEP, TEAL, IRIS,
)

comptime SEED = "seed"
comptime REOPEN = "reopen"
comptime RESTART_ROOM = "restart"


@fieldwise_init
struct _Frame(ImplicitlyCopyable):
    var request: Int
    var generation: Int
    var pins: Int
    var offers: Int

    def press(self, mut app: Live, action: Int) raises:
        app.dispatch(action, self.request, self.generation, self.pins, self.offers)


def _shown(app: Live) -> _Frame:
    return _Frame(app.w.a.pending, app.generation, app.w.pins.revision, app.last.revision)


@no_inline
def _press(mut app: Live, action: Int) raises:
    var frame = _shown(app)
    frame.press(app, action)


def _colors(app: Live, left: Int, right: Int) raises:
    assert_equal(app.w.a.replica.color(LEFT_WING), left)
    assert_equal(app.w.a.replica.color(RIGHT_WING), right)


def _private_reset(app: Live) raises:
    assert_equal(app.w.a.pending, NO_REQUEST)
    assert_false(app.w.preview)
    assert_equal(app.w.pins.revision, 0)
    assert_false(app.last.available(LEFT_WING) or app.last.available(RIGHT_WING))


@no_inline
def _review(svg: String) raises:
    var room = String("review")
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    var expected = a._mail._route.send(a.w.a.replica)
    _press(a, PAIR)
    var local_head = a._local._seq
    _press(a, PIN)
    _press(a, PREVIEW)
    assert_true(a.w.preview and a.w.a.paired)
    assert_equal(a.w.pins.at(0).rgb, IRIS)
    assert_equal(a._local._seq, local_head)
    assert_equal(a.sent(), 0)
    _press(a, SHARE)
    # Even sharing while previewing writes the exact pre-review frame.
    var db = Journal(a._mail._outbox, expected=a._mail._mine, read_only=True)
    assert_equal(db.head(), 1)
    assert_true(bytes_equal(db.read(1, a.member), expected))
    _press(b, SHARE)
    _private_reset(b)
    _colors(b, DEFAULT_RGB, DEFAULT_RGB)
    var queued = _shown(a)
    _press(b, A_RIGHT)
    assert_true(a.seen() < b.sent())
    queued.press(a, CONFIRM)
    assert_equal(a.seen(), b.sent())
    assert_true(a.w.a.stale() and not a.w.preview)
    assert_equal(a.w.a.pending, queued.request)
    assert_equal(a.sent(), 1)
    _colors(a, DEFAULT_RGB, IRIS)
    _press(a, REFRESH)
    assert_true(a.w.a.pending != queued.request)
    assert_equal(a.w.a.suggested, TEAL)
    queued.press(a, CONFIRM)
    assert_equal(a.sent(), 1)
    assert_false(b.poll())
    var current = _shown(a)
    current.press(a, CONFIRM)
    current.press(a, CONFIRM)
    assert_equal(a.sent(), 2)
    assert_true(b.poll())
    _colors(b, TEAL, IRIS)
    _press(a, A_UNDO)
    assert_true(b.poll())
    _colors(b, DEFAULT_RGB, IRIS)


@no_inline
def _recover(mut loser: Live, mut winner: Live) raises:
    var lost = TEAL if loser.member == 1 else IRIS
    assert_true(loser.last.available(LEFT_WING))
    assert_false(winner.last.available(LEFT_WING))
    assert_equal(loser.last.color(LEFT_WING), lost)
    _press(loser, RESTORE_LEFT)
    assert_true(winner.poll())
    _colors(winner, lost, DEFAULT_RGB)
    assert_true(winner.last.available(LEFT_WING))
    var old = _shown(winner)
    var head = winner.sent()
    # A newer publication invalidates the offer before the click is handled.
    _press(loser, A_LEFT)
    old.press(winner, RESTORE_LEFT)
    assert_equal(winner.sent(), head)
    assert_false(winner.last.available(LEFT_WING))
    _colors(winner, DEFAULT_RGB, DEFAULT_RGB)

    _press(winner, SUGGEST)
    _press(winner, PREVIEW)
    _press(winner, A_RIGHT)
    assert_true(winner.w.preview)
    assert_true(loser.poll())
    _colors(loser, DEFAULT_RGB, IRIS if winner.member == 2 else TEAL)
    _press(loser, A_RIGHT)
    old.press(winner, KEEP)
    assert_true(winner.last.available(RIGHT_WING))
    assert_true(winner.w.preview and not winner.w.a.stale())
    _press(winner, RESTORE_RIGHT)
    assert_true(loser.poll())
    assert_false(winner.last.available(RIGHT_WING))
    _colors(loser, DEFAULT_RGB, IRIS if winner.member == 2 else TEAL)
    assert_true(loser.last.available(RIGHT_WING))
    _press(loser, KEEP)
    assert_false(loser.last.available(RIGHT_WING))


@no_inline
def _compete(svg: String) raises:
    var room = String("compete")
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    _press(a, A_LEFT)
    _press(b, A_LEFT)
    _press(a, SHARE)
    _press(b, SHARE)
    assert_true(a.poll())
    assert_equal(a.w.a.replica.version(LEFT_WING), b.w.a.replica.version(LEFT_WING))
    # Writer IDs are random. Neither member is a designated winner.
    if a.w.a.replica.color(LEFT_WING) == TEAL:
        _recover(b, a)
    else:
        _recover(a, b)


@no_inline
def _keep(svg: String) raises:
    var room = String("keep")
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    _press(a, A_LEFT)
    _press(a, A_RIGHT)
    _press(a, SHARE)
    _press(b, SHARE)
    _press(b, A_LEFT)
    assert_true(a.poll())
    assert_true(a.last.available(LEFT_WING))
    assert_false(a.last.available(RIGHT_WING))
    _press(a, KEEP)
    assert_false(a.last.available(LEFT_WING))
    # Only the left offer was visible. Continue watching the other wing.
    _press(b, A_RIGHT)
    assert_true(a.poll())
    assert_false(a.last.available(LEFT_WING))
    assert_true(a.last.available(RIGHT_WING))
    assert_equal(a.last.color(RIGHT_WING), TEAL)


@no_inline
def _seed(svg: String) raises:
    create_room(RESTART_ROOM, svg)
    var a = Live(RESTART_ROOM, svg, 1)
    var b = Live(RESTART_ROOM, svg, 2)
    _press(a, SHARE)
    _press(a, A_LEFT)
    var online = _shown(a)
    _press(a, SHARE)
    assert_true(a.online)
    assert_equal(a.sent(), 2)
    _press(a, PAUSE)
    online.press(a, SHARE)
    _press(a, PAUSE)
    assert_equal(a.generation, online.generation + 1)
    assert_false(a.online)
    _press(a, A_RIGHT)
    _press(a, SUGGEST)
    _press(a, PIN)
    _press(a, PREVIEW)
    assert_true(a.w.preview)
    assert_equal(a.sent(), 2)
    _press(b, SHARE)
    _colors(b, TEAL, DEFAULT_RGB)
    _press(b, A_LEFT)
    assert_false(a.poll())
    _colors(a, TEAL, TEAL)


@no_inline
def _reopen(svg: String) raises:
    var a = Live(RESTART_ROOM, svg, 1)
    var b = Live(RESTART_ROOM, svg, 2)
    assert_false(a.online or b.online)
    _private_reset(a)
    _private_reset(b)
    assert_equal(a.sent(), 2)
    assert_equal(a.seen(), 0)
    assert_false(a.poll())
    _colors(a, TEAL, TEAL)
    _colors(b, IRIS, DEFAULT_RGB)
    _press(a, SUGGEST)
    assert_true(a.w.a.pending > 1)
    _press(a, SHARE)
    _colors(a, IRIS, TEAL)
    assert_true(a.w.a.stale())
    assert_false(b.poll())
    _colors(b, IRIS, DEFAULT_RGB)
    _press(b, SHARE)
    _colors(b, IRIS, TEAL)
    assert_true(a.poll())
    assert_false(a.poll())
    _colors(a, IRIS, TEAL)


@no_inline
def _refuse(svg: String) raises:
    var room = String("writers")
    create_room(room, svg)
    with assert_raises():
        _ = Live(room, svg, 3)
    with assert_raises():
        _ = Live(room, "<svg/>", 1)
    var a = Live(room, svg, 1)
    var duplicate = Live(room, svg, 1)
    _press(a, SHARE)
    with assert_raises():
        _press(duplicate, SHARE)
    assert_false(duplicate.online)
    # A stale local save must abort before any publication.
    var other = Live(room, svg, 1)
    _press(other, A_RIGHT)
    with assert_raises():
        _press(a, A_LEFT)
    var reopened = Live(room, svg, 1)
    _colors(reopened, DEFAULT_RGB, TEAL)
    assert_equal(reopened.sent(), 1)

    # Both copies opened the same empty log. The stale one must not even
    # publish an empty frame after its sibling saved a private edit.
    var paused = String("paused")
    create_room(paused, svg)
    var owner = Live(paused, svg, 1)
    var stale = Live(paused, svg, 1)
    _press(owner, A_LEFT)
    assert_equal(owner.sent(), 0)
    with assert_raises():
        _press(stale, SHARE)
    assert_false(stale.online)
    assert_equal(stale.sent(), 0)
    var saved = Live(paused, svg, 1)
    assert_equal(saved.sent(), 0)
    _colors(saved, TEAL, DEFAULT_RGB)


def main() raises:
    var args = argv()
    if len(args) != 3:
        raise Error("Run with live_test.sh in a disposable directory")
    var svg: String
    with open(String(args[2]), "r") as file:
        svg = file.read()
    if args[1] == SEED:
        _review(svg)
        _compete(svg)
        _keep(svg)
        _refuse(svg)
        _seed(svg)
    elif args[1] == REOPEN:
        _reopen(svg)
    else:
        raise Error("Expected seed or reopen")
