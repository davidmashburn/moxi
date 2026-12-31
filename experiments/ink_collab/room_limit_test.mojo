"""One normal online paint crosses the limit after an imported batch."""

from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from room_limit import load_history
from ymo.journal import Journal
from edition import publish_edition
from live import Live, SHARE, RECEIVE, TOO_LARGE
from mailbox import Mailbox, create_room
from peers import MAX_FRAME, LIMIT_ERROR
from persistence import Persistence
from replica import LEFT_WING, RIGHT_WING, Replica, DEFAULT_RGB
from workspace import A_LEFT, TEAL, CORAL, IRIS

comptime ORIGINAL = "original"
comptime EDITION = "edition"
comptime AUTHOR = 1
comptime GUEST = 2


def _press(mut app: Live, action: Int) raises:
    var request = app.w.a.pending
    var generation = app.generation
    var pins = app.w.pins.revision
    var offers = app.last.revision
    app.dispatch(action, request, generation, pins, offers)


def _colors(art: Replica, left: Int, right: Int) raises:
    assert_equal(art.color(LEFT_WING), left)
    assert_equal(art.color(RIGHT_WING), right)


def _expect_limit(mut app: Live, action: Int) raises:
    var before = app.generation
    _press(app, action)
    assert_equal(app.w.status, String(TOO_LARGE))
    assert_false(app.online)
    assert_equal(app.generation, before + 1)
    # A queued Share from the prior frame must not arm the session.
    app.dispatch(SHARE, app.w.a.pending, before, app.w.pins.revision, app.last.revision)
    assert_equal(app.generation, before + 1)
    assert_false(app.online)
    # Strict frame consumers retain their explicit failure.
    try:
        _ = app._mail._route.send(app.w.a.replica)
    except err:
        assert_equal(String(err), String(LIMIT_ERROR))
        return
    raise Error("Expected publication to exceed the frame budget")


def _published_size(box: Mailbox) raises -> Int:
    var db = Journal(box._outbox, expected=box._mine, read_only=True)
    assert_equal(db.head(), 1)
    return len(db.read(1, box._route.member))


def _oversize(app: Live, stage: String) raises:
    _colors(app.w.a.replica, TEAL, IRIS)
    var update = len(app.w.a.replica.update())
    var frame = app._mail._route.frame_size(update)
    print(stage, "update", update, "frame", frame, "over", frame - MAX_FRAME)
    assert_true(frame > MAX_FRAME)
    assert_equal(app.sent(), 1)


@no_inline
def _cross(svg: String) raises -> String:
    create_room(ORIGINAL, svg)
    var app = Live(ORIGINAL, svg, AUTHOR)
    var accepted = load_history(app)
    _press(app, SHARE)
    assert_true(app.online)
    assert_equal(_published_size(app._mail), accepted)
    var saved = app._local._seq
    _expect_limit(app, A_LEFT)
    _oversize(app, "After online paint")
    assert_equal(app._local._seq, saved + 1)
    assert_equal(_published_size(app._mail), accepted)
    var local = Persistence(app._local._path, svg)
    var restored = local.restore(existing_only=True)
    _colors(restored.a.replica, TEAL, IRIS)
    var latest = app.w.a.replica.version(LEFT_WING)
    assert_equal(restored.a.replica.version(LEFT_WING), latest)
    print("Private sequence", saved, "to", local._seq, "snapshot bytes", len(app._local._last))
    return latest^


@no_inline
def _reopen(svg: String, latest: String) raises:
    var app = Live(ORIGINAL, svg, AUTHOR)
    assert_false(app.online)
    _oversize(app, "After reopen")
    assert_equal(app.w.a.replica.version(LEFT_WING), latest)
    _expect_limit(app, SHARE)
    assert_false(app.online)
    var guest = Live(ORIGINAL, svg, GUEST)
    _press(guest, RECEIVE)
    _colors(guest.w.a.replica, CORAL, IRIS)
    assert_equal(guest.seen(), 1)
    assert_equal(guest.sent(), 0)
    # The same instance remains editable while paused.
    _press(app, A_LEFT)
    _colors(app.w.a.replica, DEFAULT_RGB, IRIS)
    _press(app, A_LEFT)
    _colors(app.w.a.replica, TEAL, IRIS)
    assert_equal(app.sent(), 1)
    assert_false(app.online)


@no_inline
def _recover(svg: String) raises:
    publish_edition(ORIGINAL, svg, AUTHOR, EDITION)
    var box = Mailbox(EDITION, svg, AUTHOR, read_only=True)
    var guest = Live(EDITION, svg, GUEST)
    _press(guest, RECEIVE)
    _colors(guest.w.a.replica, TEAL, IRIS)
    assert_false(guest.online)
    assert_equal(guest.seen(), 1)
    assert_equal(guest.sent(), 0)
    var update = len(guest.w.a.replica.update())
    var frame = _published_size(box)
    assert_equal(box._route.frame_size(update), frame)
    print("New edition update", update, "frame", frame)
    var original = Live(ORIGINAL, svg, AUTHOR)
    _oversize(original, "Original after edition")


def main() raises:
    var svg: String
    with open(argv()[1], "r") as fixture:
        svg = fixture.read()
    var latest = _cross(svg)
    _reopen(svg, latest)
    _recover(svg)
    print("PASS private save, original mailbox unchanged, paused reopen and edition Receive")
