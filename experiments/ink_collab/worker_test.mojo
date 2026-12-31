"""Serialize worker completions, UI events and incoming ymo changes by hand."""

from std.testing import assert_true, assert_false, assert_equal, assert_raises
from moxi.capability_types import (
    CALLER_AGENT, CAPABILITY_OK, CAPABILITY_REQUIRES_APPROVAL, CAPABILITY_DISABLED,
)
from ymo.binary import bytes_equal
from delayed import Host, script, IDLE, TEAL, TTL
from pins import Pins
from policy import RELEASE, PROPOSE, ACCEPT
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING
from session import Editor, NO_REQUEST, APPLIED, DENIED, STALE, exchange
from worker import PaletteHost


def _bus(app: PaletteHost, name: String, status: Int, approved: Bool) raises:
    ref bus = app._host._editor._policy._bus
    assert_equal(bus.last_invocation.capability_name, name)
    assert_equal(bus.last_invocation.caller, CALLER_AGENT)
    assert_equal(bus.last_result.status, status)
    assert_equal(bus.last_invocation.approval_token != "", approved)
    assert_false(bus.approval_matches(bus.last_invocation))


@no_inline
def _gates() raises:
    var app = PaletteHost(1, 100)
    var original = app._host._editor.replica.update()
    var blocked = app.request(RIGHT_WING, True, allow_release=False, now=0)
    assert_equal(len(blocked.colors), 0)
    assert_equal(blocked.handle, String(IDLE))
    _bus(app, RELEASE, CAPABILITY_REQUIRES_APPROVAL, False)
    assert_true(app._host._editor._policy._bus.set_enabled(RELEASE, False))
    var disabled = app.request(LEFT_WING, False, allow_release=True, now=0)
    assert_equal(len(disabled.colors), 0)
    _bus(app, RELEASE, CAPABILITY_DISABLED, True)
    assert_true(app._host._editor._policy._bus.set_enabled(RELEASE, True))
    var q = app.request(RIGHT_WING, True, allow_release=True, now=1)
    _bus(app, RELEASE, CAPABILITY_OK, True)
    assert_equal(app._host._editor._policy._bus.last_invocation.arguments, '{"wings":[1,0]}')
    assert_true(q.colors == [DEFAULT_RGB, DEFAULT_RGB])
    assert_true(app._host._editor._policy._bus.set_enabled(PROPOSE, False))
    assert_false(app.deliver(q.handle, script(q.colors), now=2))
    _bus(app, PROPOSE, CAPABILITY_DISABLED, False)
    assert_true(app._host._editor._policy._bus.set_enabled(PROPOSE, True))
    assert_false(app.deliver(q.handle, TEAL, now=3))
    var job = app.request(RIGHT_WING, False, allow_release=True, now=4)
    assert_true(job.colors == [DEFAULT_RGB])
    var answer = script(job.colors)
    assert_true(app.deliver(job.handle, answer, now=5))
    _bus(app, PROPOSE, CAPABILITY_OK, False)
    assert_false(app.deliver(job.handle, TEAL, now=5))
    var shown = app.show(now=6)
    assert_equal(shown.target, RIGHT_WING)
    assert_false(shown.paired)
    assert_equal(shown.observed, DEFAULT_RGB)
    assert_equal(shown.suggested, answer)
    var mismatched = shown
    mismatched.suggested = TEAL
    assert_equal(app.accept(mismatched, now=6), DENIED)
    _bus(app, PROPOSE, CAPABILITY_OK, False)
    assert_true(bytes_equal(original, app._host._editor.replica.update()))
    assert_true(app._host._editor._policy._bus.set_enabled(ACCEPT, False))
    assert_equal(app.accept(shown, now=7), DENIED)
    _bus(app, ACCEPT, CAPABILITY_DISABLED, True)
    assert_true(bytes_equal(original, app._host._editor.replica.update()))
    assert_true(app._host._editor._policy._bus.set_enabled(ACCEPT, True))
    assert_equal(app.accept(shown, now=8), APPLIED)
    _bus(app, ACCEPT, CAPABILITY_OK, True)
    assert_equal(app.accept(shown, now=9), DENIED)
    assert_equal(app._host._editor.replica.color(RIGHT_WING), answer)
    assert_true(app._host._editor.undo())
    assert_equal(app._host._editor.replica.color(RIGHT_WING), DEFAULT_RGB)
    assert_false(app._host._editor.undo())


@no_inline
def _ordering() raises:
    var app = PaletteHost(1, 101)
    var old = app.request(LEFT_WING, False, allow_release=True, now=0)
    assert_true(app.cancel(old.handle, now=1))
    var current = app.request(RIGHT_WING, True, allow_release=True, now=1)
    assert_false(app.deliver(old.handle, script(old.colors), now=2))
    assert_true(app.deliver(current.handle, script(current.colors), now=3))
    var shown = app.show(now=3)
    assert_true(app.cancel(shown.handle, now=4))
    var later = app.request(RIGHT_WING, True, allow_release=True, now=5)
    assert_true(app.deliver(later.handle, script(later.colors), now=6))
    assert_false(app.deliver(old.handle, TEAL, now=7))
    assert_equal(app.accept(shown, now=8), DENIED)
    var fresh = app.show(now=9)
    assert_equal(app.accept(fresh, now=9), APPLIED)


@no_inline
def _dependencies(after: Bool) raises:
    var app = PaletteHost(1, 102)
    var peer = Editor(2)
    var q = app.request(RIGHT_WING, True, allow_release=True, now=0)
    var answer = script(q.colors)
    if after:
        assert_true(app.deliver(q.handle, answer, now=1))
    assert_true(peer.paint(LEFT_WING, TEAL))
    assert_true(peer.paint(LEFT_WING, DEFAULT_RGB))
    exchange(app._host._editor, peer)
    var before = app._host._editor.replica.update()
    if after:
        var review = app.show(now=2)
        assert_equal(app.accept(review, now=3), STALE)
    else:
        assert_false(app.deliver(q.handle, answer, now=2))
    assert_equal(app._host._editor.pending, NO_REQUEST)
    assert_true(bytes_equal(before, app._host._editor.replica.update()))


def _pin(mut editor: Editor) raises -> Pins:
    var pins = Pins()
    var id = editor.propose(LEFT_WING, TEAL)
    assert_true(pins.store(editor))
    assert_true(editor.reject(id))
    return pins^


@no_inline
def _replacement() raises:
    # Regression from ab2eda74. The old handle used to apply the recalled pin.
    var bare = Host(1, 103)
    var pins = _pin(bare._editor)
    var q = bare.start(RIGHT_WING, False, now=0)
    assert_true(bare.reply(q.handle, script(q.colors), now=1))
    var id = bare._editor.pending
    assert_true(pins.recall(bare._editor, 0, pins.revision, id))
    var pinned = bare._editor.pending
    assert_true(pinned != id and pinned != NO_REQUEST)
    assert_equal(bare.review(q.handle, True, now=2), DENIED)
    assert_equal(bare._editor.replica.color(LEFT_WING), DEFAULT_RGB)
    assert_equal(bare._editor.pending, pinned)
    assert_equal(bare._editor.accept(pinned, True), APPLIED)
    assert_equal(bare._editor.replica.color(LEFT_WING), TEAL)

    for expiry in [False, True]:
        var app = PaletteHost(1, 104 + Int(expiry))
        var shelf = _pin(app._host._editor)
        var waiting = app.request(RIGHT_WING, False, allow_release=True, now=0)
        assert_true(shelf.recall(app._host._editor, 0, shelf.revision, NO_REQUEST))
        var recalled = app._host._editor.pending
        if expiry:
            app.advance(now=TTL)
        else:
            assert_false(app.cancel(waiting.handle, now=1))
        assert_false(app.deliver(waiting.handle, script(waiting.colors), now=TTL))
        assert_equal(app._host._editor.pending, recalled)
        assert_true(app._host._editor.reject(recalled))
        var job = app.request(RIGHT_WING, False, allow_release=True, now=TTL)
        assert_true(app.deliver(job.handle, script(job.colors), now=TTL + 1))
        var review = app.show(now=TTL + 1)
        assert_true(shelf.recall(app._host._editor, 0, shelf.revision, review.request))
        var replacement = app._host._editor.pending
        assert_true(replacement != review.request and replacement != NO_REQUEST)
        var now = TTL * 2 if expiry else TTL + 2
        assert_equal(app.accept(review, now=now), DENIED)
        assert_false(app.cancel(job.handle, now=now))
        with assert_raises():
            _ = app.show(now=now)
        assert_equal(app._host._editor.pending, replacement)
        assert_equal(app._host._editor.replica.color(LEFT_WING), DEFAULT_RGB)
        assert_equal(app._host._editor.accept(replacement, True), APPLIED)


def main() raises:
    _gates()
    _ordering()
    _dependencies(False)
    _dependencies(True)
    _replacement()
    print("PASS palette release, proposal, explicit acceptance, reordering, stale reads and pin replacement")
