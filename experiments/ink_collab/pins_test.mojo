"""Private swatch retention, dependency tracking and fresh approval."""

from std.testing import assert_equal, assert_true, assert_false, assert_raises
from ymo.binary import bytes_equal
from pins import Pins
from policy import PROPOSE
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from session import Editor, NO_REQUEST, APPLIED, DENIED, STALE, REPLAY, exchange


comptime CORAL = 0xEF645D
comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD


@no_inline
def rotation() raises:
    var a = Editor(1)
    var pins = Pins()
    var baseline = a.replica.update()
    assert_equal(pins.revision, 0)
    assert_equal(pins.at(0).id, NO_REQUEST)
    assert_false(pins.at(1).changed(a))
    with assert_raises():
        _ = pins.at(-1)
    with assert_raises():
        _ = pins.at(2)
    assert_false(pins.store(a))
    assert_false(pins.recall(a, 0, 0, NO_REQUEST))
    var invalid = a.propose(RIGHT_WING, TEAL)
    assert_false(pins.store(a))
    assert_true(a.reject(invalid))
    var first = a.propose(LEFT_WING, CORAL)
    assert_true(pins.store(a))
    assert_false(pins.store(a))
    assert_equal(pins.revision, 1)
    var saved = pins.at(0)
    assert_equal(saved.id, first)
    assert_equal(saved.left, DEFAULT_RGB)
    assert_equal(saved.right, -1)
    assert_false(saved.paired)
    assert_true(a.reject(first))
    # Same RGB from a distinct read set is a distinct proposal.
    var second = a.propose(LEFT_WING, CORAL, paired=True)
    assert_true(pins.store(a))
    assert_equal(pins.at(1).id, second)
    assert_true(pins.at(1).paired)
    assert_true(a.reject(second))
    var old_revision = pins.revision
    var third = a.propose(LEFT_WING, TEAL)
    assert_true(pins.store(a))
    assert_equal(pins.at(0).id, third)
    assert_equal(pins.at(1).id, second)
    assert_equal(saved.id, first)
    assert_equal(saved.rgb, CORAL)
    assert_false(pins.recall(a, 0, old_revision, third))
    assert_false(pins.recall(a, 1, pins.revision, NO_REQUEST))
    assert_false(pins.recall(a, -1, pins.revision, third))
    assert_false(pins.recall(a, 2, pins.revision, third))
    assert_equal(a.pending, third)
    assert_true(a.reject(third))
    var fourth = a.propose(LEFT_WING, IRIS)
    assert_true(pins.store(a))
    assert_equal(pins.at(0).id, third)
    assert_equal(pins.at(1).id, fourth)
    assert_equal(pins.revision, 4)
    assert_true(bytes_equal(baseline, a.replica.update()))
    assert_false(a.undo())


@no_inline
def versions() raises:
    var a = Editor(1)
    var b = Editor(2)
    var pins = Pins()
    assert_true(b.paint(RIGHT_WING, IRIS))
    exchange(a, b)
    var first = a.propose(LEFT_WING, CORAL)
    assert_true(pins.store(a))
    assert_true(a.reject(first))
    var second = a.propose(LEFT_WING, TEAL, paired=True)
    assert_true(pins.store(a))
    var pair = pins.at(1)
    assert_equal(pair.left, DEFAULT_RGB)
    assert_equal(pair.right, IRIS)
    assert_equal(pair.right_version, a.replica.version(RIGHT_WING))
    assert_false(pair.changed(a))
    assert_true(b.paint(RIGHT_WING, TEAL))
    assert_true(b.paint(RIGHT_WING, IRIS))
    exchange(a, b)
    assert_false(pins.at(0).changed(a))
    assert_true(pair.changed(a))
    assert_true(a.reject(second))
    var stale = a.propose(LEFT_WING, IRIS)
    assert_true(b.paint(LEFT_WING, IRIS))
    assert_true(b.paint(LEFT_WING, DEFAULT_RGB))
    exchange(a, b)
    assert_true(pins.at(0).changed(a))
    assert_false(pins.store(a))
    assert_equal(pins.revision, 2)
    var baseline = a.replica.update()
    assert_true(pins.recall(a, 1, 2, stale))
    var recalled = a.pending
    assert_true(recalled > stale)
    assert_true(a.paired)
    assert_equal(a.suggested, TEAL)
    assert_false(a.stale())
    assert_true(pins.at(1).changed(a))
    assert_equal(pins.at(1).id, second)
    assert_equal(pins.revision, 2)
    assert_false(pins.recall(a, 0, 2, stale))
    assert_equal(a.accept(stale, True), DENIED)
    assert_equal(a.accept(recalled, False), DENIED)
    assert_equal(a.pending, recalled)
    assert_true(bytes_equal(baseline, a.replica.update()))
    assert_true(b.paint(RIGHT_WING, DEFAULT_RGB))
    exchange(a, b)
    var after = a.replica.update()
    assert_equal(a.accept(recalled, True), STALE)
    assert_true(bytes_equal(after, a.replica.update()))
    # A left-only recall can survive a later change to the right wing.
    var shown = a.pending
    assert_true(pins.recall(a, 0, 2, shown))
    var current = a.pending
    assert_true(current > recalled)
    assert_false(a.paired)
    assert_true(b.paint(RIGHT_WING, IRIS))
    exchange(a, b)
    assert_equal(a.accept(current, True), APPLIED)
    assert_equal(a.accept(current, True), REPLAY)
    exchange(a, b)
    assert_equal(b.replica.color(LEFT_WING), CORAL)
    assert_true(a.undo())
    exchange(a, b)
    assert_equal(b.replica.color(LEFT_WING), DEFAULT_RGB)
    assert_equal(b.replica.color(RIGHT_WING), IRIS)
    assert_false(a.undo())


@no_inline
def denied() raises:
    var a = Editor(1)
    var pins = Pins()
    var first = a.propose(LEFT_WING, CORAL)
    assert_true(pins.store(a))
    assert_true(a.reject(first))
    assert_true(a.paint(LEFT_WING, CORAL))
    assert_false(pins.recall(a, 0, 1, NO_REQUEST))
    assert_equal(a.pending, NO_REQUEST)
    assert_true(a.paint(LEFT_WING, TEAL))
    var current = a.propose(LEFT_WING, IRIS, paired=True)
    var baseline = a.replica.update()
    assert_true(a._policy._bus.set_enabled(PROPOSE, False))
    assert_false(pins.recall(a, 0, 1, current))
    assert_equal(a._policy._bus.last_invocation.capability_name, PROPOSE)
    assert_equal(a.pending, current)
    assert_true(a.paired)
    assert_equal(a.observed, TEAL)
    assert_equal(a.suggested, IRIS)
    assert_false(a.stale())
    assert_true(bytes_equal(baseline, a.replica.update()))
    assert_equal(a.accept(current, True), APPLIED)
    assert_true(a._policy._bus.set_enabled(PROPOSE, True))
    assert_true(pins.recall(a, 0, 1, NO_REQUEST))
    assert_equal(a.pending, current + 1)
    assert_equal(a.suggested, CORAL)
    assert_false(pins.recall(a, 0, 1, NO_REQUEST))


def main() raises:
    rotation()
    versions()
    denied()
    print("PASS private pin rotation, dependency versions, delayed recall, approval and undo")
