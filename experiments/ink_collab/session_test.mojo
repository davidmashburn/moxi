"""Exercise proposal authority, offline edits, sync and the real Ink projection."""

from std.testing import assert_equal, assert_true, assert_false
from ymo.binary import bytes_equal
from session import Editor, exchange, APPLIED, DENIED, REPLAY, STALE, NO_REQUEST
from replica import LEFT_WING, RIGHT_WING, DEFAULT_RGB
from moth import project_moth

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D


def art(e: Editor, svg: String) raises -> String:
    return project_moth(svg, e.replica.color(LEFT_WING), e.replica.color(RIGHT_WING))


def main() raises:
    var a = Editor(1)
    var b = Editor(2)
    var seed = a.replica.update()
    assert_false(a.paint(LEFT_WING, TEAL, agent=True))
    assert_false(a.paint(-1, TEAL))
    assert_equal(a.propose(LEFT_WING, -1), NO_REQUEST)
    assert_equal(a.accept(NO_REQUEST, True), DENIED)
    var dropped = a.propose(LEFT_WING, CORAL)
    assert_equal(a.propose(RIGHT_WING, IRIS), NO_REQUEST)
    assert_false(a.reject(dropped + 1))
    assert_true(a.reject(dropped))
    assert_equal(a.accept(dropped, True), DENIED)
    assert_true(bytes_equal(seed, a.replica.update()))
    assert_false(a.undo())

    assert_true(a.paint(LEFT_WING, TEAL))
    var id = a.propose(LEFT_WING, CORAL)
    assert_true(b.paint(RIGHT_WING, IRIS))
    assert_equal(a.replica.color(RIGHT_WING), DEFAULT_RGB)
    assert_equal(b.replica.color(LEFT_WING), DEFAULT_RGB)
    exchange(a, b)
    assert_false(a.stale())
    var merged = a.replica.update()
    assert_equal(a.accept(dropped, True), DENIED)
    assert_equal(a.accept(id, False), DENIED)
    assert_true(bytes_equal(merged, a.replica.update()))
    assert_equal(a.accept(id, True), APPLIED)
    var accepted = a.replica.update()
    assert_equal(a.accept(id, True), REPLAY)
    assert_true(bytes_equal(accepted, a.replica.update()))
    exchange(a, b)
    with open("examples/vector_editor/fixtures/moth.svg", "r") as f:
        var svg = f.read()
        assert_equal(art(a, svg), art(b, svg))
        assert_equal(art(a, svg), project_moth(svg, CORAL, IRIS))
        assert_true(a.undo())
        exchange(a, b)
        assert_equal(art(b, svg), project_moth(svg, TEAL, IRIS))
        assert_equal(a.accept(id, True), REPLAY)
        assert_equal(art(a, svg), art(b, svg))

    var stale = a.propose(LEFT_WING, CORAL)
    assert_true(b.paint(LEFT_WING, IRIS))
    assert_true(b.paint(LEFT_WING, TEAL))
    exchange(a, b)
    assert_true(a.stale())
    var before = a.replica.update()
    assert_equal(a.accept(stale, True), STALE)
    assert_equal(a.accept(stale, True), DENIED)
    assert_true(bytes_equal(before, a.replica.update()))
    var fresh = a.propose(LEFT_WING, CORAL)
    assert_equal(a.accept(fresh, True), APPLIED)
    exchange(a, b)
    assert_equal(b.replica.color(LEFT_WING), CORAL)
    assert_equal(b.replica.color(RIGHT_WING), IRIS)
    print("PASS Ink session: denial, rejection, retry, scoped staleness, SVG and undo")
