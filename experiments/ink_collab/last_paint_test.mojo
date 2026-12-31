"""Two trusted peers, real Editor and Pair, one local offer tracker."""

from std.testing import assert_equal, assert_false, assert_true
from ymo.binary import bytes_equal
from last_paint import LastPaint
from peers import Pair
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from session import APPLIED, DENIED, STALE, Editor

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D
comptime A = 11
comptime B = 22


def _send(source: Editor, mut target: Editor, sender: Int, recipient: Int) raises:
    var packet = Pair(1, 1, 1, sender, recipient).send(source.replica)
    Pair(1, 1, 1, recipient, sender).deliver(target.replica, sender, packet)


def _receive(b: Editor, mut a: Editor, mut memory: LastPaint) raises:
    _send(b, a, B, A)
    memory.observe_remote(a)


def _replace(later: Bool) raises:
    var a = Editor(A)
    var b = Editor(B)
    var memory = LastPaint()
    assert_true(a.paint(LEFT_WING, TEAL))
    memory.observe_local(a, LEFT_WING)
    if later:
        _send(a, b, A, B)
    assert_true(b.paint(LEFT_WING, IRIS))
    _receive(b, a, memory)
    assert_equal(a.replica.color(LEFT_WING), IRIS)
    assert_true(memory.available(LEFT_WING))
    assert_equal(memory.color(LEFT_WING), TEAL)
    var shown = memory.revision
    var original = a.replica.update()
    _receive(b, a, memory)
    assert_equal(memory.revision, shown)
    assert_false(memory.reapply(a, LEFT_WING, shown - 1))
    assert_false(memory.reapply(a, RIGHT_WING, shown))
    assert_true(bytes_equal(original, a.replica.update()))

    # An unrelated winner change does not consume the left offer.
    assert_true(b.paint(RIGHT_WING, CORAL))
    _receive(b, a, memory)
    assert_equal(memory.revision, shown)
    var proposal = a.propose(LEFT_WING, CORAL)
    assert_true(memory.reapply(a, LEFT_WING, shown))
    assert_equal(a.accept(proposal, True), STALE)
    assert_false(memory.available(LEFT_WING))
    assert_false(memory.reapply(a, LEFT_WING, shown))
    assert_equal(a.replica.color(LEFT_WING), TEAL)
    assert_equal(a.replica.color(RIGHT_WING), CORAL)
    _send(a, b, A, B)
    assert_equal(b.replica.color(LEFT_WING), TEAL)
    assert_true(b.paint(LEFT_WING, CORAL))
    _receive(b, a, memory)
    assert_true(memory.available(LEFT_WING))
    assert_equal(memory.color(LEFT_WING), TEAL)
    assert_false(memory.reapply(a, LEFT_WING, shown))
    memory.forget(LEFT_WING)
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))


def _expiry() raises:
    var a = Editor(A)
    var b = Editor(B)
    var memory = LastPaint()
    assert_true(a.paint(LEFT_WING, TEAL))
    memory.observe_local(a, LEFT_WING)
    var id = a.propose(RIGHT_WING, IRIS)
    assert_equal(a.accept(id, False), DENIED)
    assert_equal(a.accept(id, True), APPLIED)
    memory.observe_local(a, RIGHT_WING)
    _send(a, b, A, B)
    assert_true(b.paint(LEFT_WING, CORAL))
    assert_true(b.paint(RIGHT_WING, TEAL))
    var delayed = Pair(1, 1, 1, B, A).send(b.replica)
    _receive(b, a, memory)
    assert_true(memory.available(LEFT_WING))
    assert_true(memory.available(RIGHT_WING))
    assert_equal(memory.color(RIGHT_WING), IRIS)
    var shown = memory.revision
    # Same RGB, new winner. Exact identity must expire the old offer.
    assert_true(b.paint(LEFT_WING, CORAL))
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))
    assert_true(memory.available(RIGHT_WING))
    assert_false(memory.reapply(a, RIGHT_WING, shown))
    shown = memory.revision
    # Simulate a delivery between drawing the offer and handling a click,
    # before the usual observer runs. The winning color even goes A-B-A.
    assert_true(b.paint(RIGHT_WING, CORAL))
    assert_true(b.paint(RIGHT_WING, TEAL))
    _send(b, a, B, A)
    var before = a.replica.update()
    assert_false(memory.reapply(a, RIGHT_WING, shown))
    assert_true(bytes_equal(before, a.replica.update()))
    Pair(1, 1, 1, A, B).deliver(a.replica, B, delayed)
    memory.observe_remote(a)
    assert_false(memory.available(RIGHT_WING))
    assert_true(b.paint(LEFT_WING, IRIS))
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))
    assert_false(memory.available(RIGHT_WING))


def _same_and_undo() raises:
    var a = Editor(A)
    var b = Editor(B)
    var memory = LastPaint()
    for wing in [LEFT_WING, RIGHT_WING]:
        assert_true(a.paint(wing, TEAL))
        memory.observe_local(a, wing)
    _send(a, b, A, B)
    assert_true(b.paint(LEFT_WING, TEAL))
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))
    assert_true(a.undo())
    memory.forget(RIGHT_WING)
    assert_equal(a.replica.color(RIGHT_WING), DEFAULT_RGB)
    assert_true(b.paint(LEFT_WING, IRIS))
    assert_true(b.paint(RIGHT_WING, CORAL))
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))
    assert_false(memory.available(RIGHT_WING))
    assert_false(memory.available(-1))
    assert_false(memory.reapply(a, 2, 0))


def _deleted_winner() raises:
    var a = Editor(A)
    var b = Editor(B)
    var memory = LastPaint()
    assert_true(a.paint(LEFT_WING, TEAL))
    memory.observe_local(a, LEFT_WING)
    assert_true(b.paint(LEFT_WING, CORAL))
    _send(a, b, A, B)
    assert_true(b.undo())
    _receive(b, a, memory)
    assert_equal(a.replica.color(LEFT_WING), DEFAULT_RGB)
    assert_true(memory.available(LEFT_WING))
    assert_equal(memory.color(LEFT_WING), TEAL)
    var shown = memory.revision
    assert_true(memory.reapply(a, LEFT_WING, shown))
    assert_true(a.undo())
    memory.forget(LEFT_WING)
    assert_equal(a.replica.color(LEFT_WING), DEFAULT_RGB)
    _receive(b, a, memory)
    assert_false(memory.available(LEFT_WING))


def main() raises:
    _replace(False)
    _replace(True)
    _expiry()
    _same_and_undo()
    _deleted_winner()
    print("PASS last paint, both overwrite orders, duplicate, stale, dismissal, suggestion and undo")
