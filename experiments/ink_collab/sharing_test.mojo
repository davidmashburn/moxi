"""Per-send permission and explicit Share on two local, trusted event loops."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from moxi import CALLER_SYSTEM, CAPABILITY_DISABLED, CAPABILITY_REQUIRES_APPROVAL
from ymo.journal import Journal
from guarded_live import Live, SHARE, PAUSE, RECEIVE
from mailbox import create_room
from persistence import Persistence
from policy import PAINT, ACCEPT
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from sharing import Intent, PUBLISH, STOPPED
from workspace import A_LEFT, A_RIGHT, CONFIRM, SUGGEST, TEAL, IRIS, CORAL


@no_inline
def once(mut a: Live, mut b: Live) raises:
    a.one_time_control = True
    var click = shown(a)
    assert_true(a.grant.start(click, click, True))
    assert_true(a.grant.allows(a._mail, a.member, a.generation + 1))
    press(a, SHARE)
    assert_equal(a.sent(), 1)
    a.grant.set_enabled(False)
    press(a, A_LEFT)
    assert_equal(a.sent(), 2)
    press(b, RECEIVE)
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL)
    print("Share-only check: 1 -> 2 frames after revocation, peer read teal")


@no_inline
def shown(app: Live) -> Intent:
    return Intent(app.grant.scope(app._mail, app.member, app.generation), app._local._seq)


@no_inline
def press(mut app: Live, action: Int) raises:
    if action == PAUSE:
        app.grant.cancel()
    app.dispatch(action, app.w.a.pending, app.generation, app.w.pins.revision, app.last.revision)


@no_inline
def share(mut app: Live, click: Intent, confirmed: Bool) raises -> Bool:
    if app.online:
        return False
    var current = shown(app)
    if not app.grant.start(click, current, confirmed):
        return False
    press(app, SHARE)
    return app.online


@no_inline
def start(mut app: Live) raises:
    var click = shown(app)
    assert_true(share(app, click, True))


@no_inline
def head(app: Live, expected: Int) raises:
    var db = Journal(app._mail._outbox, expected=app._mail._mine, read_only=True)
    assert_equal(db.head(), expected)
    assert_equal(app.sent(), expected)


@no_inline
def saved(app: Live, svg: String, left: Int, right: Int) raises:
    var local = Persistence(app._local._path, svg)
    var reopened = local.restore(existing_only=True)
    assert_equal(reopened.a.replica.color(LEFT_WING), left)
    assert_equal(reopened.a.replica.color(RIGHT_WING), right)


@no_inline
def scoped(mut a: Live, mut b: Live, svg: String) raises:
    var click = shown(a)
    assert_false(share(a, click, False))
    assert_equal(a.grant._bus.last_result.status, CAPABILITY_REQUIRES_APPROVAL)
    head(a, 0)
    start(a)
    head(a, 1)
    assert_equal(a.grant._bus.approval_counter, 1)
    # Deliberately delay the UI pause. The check at the actual send must hold.
    a.grant.set_enabled(False)
    assert_true(a.online)
    press(a, A_LEFT)
    assert_equal(a.w.a._policy._bus.last_invocation.capability_name, PAINT)
    assert_equal(a.grant._bus.last_result.status, CAPABILITY_DISABLED)
    assert_false(a.online)
    assert_equal(a.w.status, STOPPED)
    head(a, 1)
    saved(a, svg, TEAL, DEFAULT_RGB)
    press(b, RECEIVE)
    assert_equal(b.w.a.replica.color(LEFT_WING), DEFAULT_RGB)

    # Receive continues independently. Approval of a suggested fill is local.
    press(b, A_RIGHT)
    start(b)
    press(a, RECEIVE)
    assert_equal(a.seen(), b.sent())
    saved(a, svg, TEAL, IRIS)
    press(a, SUGGEST)
    press(a, CONFIRM)
    assert_equal(a.w.a._policy._bus.last_invocation.capability_name, ACCEPT)
    saved(a, svg, CORAL, IRIS)
    head(a, 1)
    var disabled = shown(a)
    assert_false(share(a, disabled, True))
    a.grant.set_enabled(True)
    assert_false(share(a, disabled, True))
    assert_false(share(a, click, True))
    head(a, 1)
    assert_equal(a.grant._bus.approval_counter, 1)

    # A queued valid click cannot survive a disable/enable cycle in one opening.
    var delayed = shown(a)
    a.grant.set_enabled(False)
    a.grant.set_enabled(True)
    assert_false(share(a, delayed, True))
    var queued = shown(a)
    press(a, PAUSE)
    assert_false(share(a, queued, True))
    var prior = shown(a)
    press(a, A_RIGHT)
    assert_false(share(a, prior, True))
    assert_false(a.online)
    head(a, 1)
    assert_equal(a.grant._bus.approval_counter, 1)
    start(a)
    head(a, 2)
    assert_true(b.poll())
    assert_equal(b.w.a.replica.color(LEFT_WING), CORAL)
    press(a, A_LEFT)
    head(a, 3)
    assert_equal(a.grant._bus.approval_counter, 2)
    assert_equal(a.grant._bus.last_invocation.caller, CALLER_SYSTEM)
    assert_equal(a.grant._bus.last_invocation.capability_name, PUBLISH)
    assert_equal(a.grant._bus.last_invocation.approval_token, "")

    # An old online session is invalid even if permission currently reads enabled.
    a.grant.set_enabled(False)
    a.grant.set_enabled(True)
    press(a, A_LEFT)
    assert_false(a.online)
    head(a, 3)
    saved(a, svg, DEFAULT_RGB, TEAL)
    start(a)
    a.grant.set_enabled(False)
    press(a, PAUSE)
    assert_false(a.online)
    head(a, 4)
    print("Per-send check: revoked head stayed 1, local paint, Receive and review saved")
    print("Fresh Share sent history, automatic paint used zero approval tokens, Pause worked")


@no_inline
def pair(room: String, svg: String, control: Bool) raises:
    # Keep construction and teardown of both workspaces in one small function.
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    if control:
        once(a, b)
    else:
        scoped(a, b, svg)


@no_inline
def prior_opening(room: String, svg: String) raises -> Intent:
    var app = Live(room, svg, 1)
    head(app, 0)
    return shown(app)


@no_inline
def stale(svg: String) raises:
    var room = String("first")
    var other = String("second")
    create_room(room, svg)
    create_room(other, svg)
    var old = prior_opening(room, svg)
    var reopened = Live(room, svg, 1)
    var current = shown(reopened)
    assert_true(old.scope.opening != current.scope.opening)
    assert_false(share(reopened, old, True))
    # Hold every field except opening fixed, even if restore advanced local history.
    var stale_open = current
    stale_open.scope.opening = old.scope.opening
    assert_false(share(reopened, stale_open, True))
    var wrong_room = prior_opening(other, svg)
    wrong_room.scope.opening = current.scope.opening
    wrong_room.private_head = current.private_head
    assert_false(share(reopened, wrong_room, True))
    head(reopened, 0)
    assert_equal(reopened.grant._bus.approval_counter, 0)
    # Merely replaying a raw Live SHARE command grants no authority.
    press(reopened, SHARE)
    assert_false(reopened.online)
    head(reopened, 0)
    start(reopened)
    head(reopened, 1)
    var previous = reopened.generation
    press(reopened, PAUSE)
    assert_false(reopened.grant.allows(reopened._mail, reopened.member, previous))
    head(reopened, 1)
    print("Delayed consent rejected after pause, regrant, edit, reopen and room change")


def main() raises:
    var args = argv()
    var svg: String
    with open(args[1], "r") as source:
        svg = source.read()
    pair("once", svg, True)
    pair("scoped", svg, False)
    stale(svg)
