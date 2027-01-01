"""Compare two independent offline openings of the same saved page."""

from std.testing import assert_equal, assert_true, assert_false
from ymo.binary import bytes_equal
from ymo.doc import Doc, decode_update, relative_from_index
from catchup_ymo import Goal, _accept, _check, _pending, _stroke
from duet import Duet, FIRST, REFLECT, _advance
from marks import ROOT, Strokes


comptime ORIGINAL = 41


@no_inline
def _exchange(mut a: Strokes, mut b: Strokes, collision: Bool) raises:
    var left = Doc(101, ROOT, "array")
    var right = Doc(102, ROOT, "array")
    _advance(left, a._doc)
    _advance(right, b._doc)
    var x = Goal(left)
    var y = Goal(right)
    var ab = left.encode_diff(y.vector)
    var ba = right.encode_diff(x.vector)
    if collision:
        assert_true(bytes_equal(x.vector, y.vector))
        assert_true(x.covered(b._doc) and y.covered(a._doc))
        var packet = decode_update(ab)
        assert_equal(len(packet.blocks), 0)
        print("reused writer, accepted delta bytes", len(ab), len(ba))
    for _ in range(2):
        assert_true(_accept(b, ab, x))
        assert_true(_accept(a, ba, y))
    # Even retrying complete checked snapshots cannot resolve duplicate IDs.
    assert_true(_accept(b, left.encode_update(), x))
    assert_true(_accept(a, right.encode_update(), y))
    assert_false(_pending(a._doc) or _pending(b._doc))


@no_inline
def _trial(saved: List[UInt8], collision: Bool) raises:
    var a = Strokes(ORIGINAL if collision else 51)
    var b = Strokes(ORIGINAL if collision else 61)
    a.receive(saved)
    b.receive(saved)
    a.append(_stroke(20))
    b.append(_stroke(30))
    var x = relative_from_index(a._doc, 1)
    var y = relative_from_index(b._doc, 1)
    assert_true(x.has_item and y.has_item)
    assert_equal(x.item_clock, y.item_clock)
    assert_equal(x.item_client == y.item_client, collision)
    _exchange(a, b, collision)
    if collision:
        assert_equal(x.item_client, ORIGINAL)
        assert_equal(x.item_clock, 1)
        _check(a, [10, 20])
        _check(b, [10, 30])
        print("41/1 diverged, both covered and settled even after full retry")
    else:
        _check(a, [10, 20, 30])
        _check(b, [10, 20, 30])
    a.undo()
    _exchange(a, b, False)
    if collision:
        _check(a, [10])
        _check(b, [10])
        print("Undo of 20 also removed 30 on the other opening")
    else:
        _check(a, [10, 30])
        _check(b, [10, 30])
        b.undo()
        _exchange(a, b, False)
        _check(a, [10])
        _check(b, [10])
        print("fresh writers 51 and 61 converged, both Undos selective")


def main() raises:
    var original = Strokes(ORIGINAL)
    original.append(_stroke(10))
    var saved = original.update()
    _trial(saved, True)
    _trial(saved, False)

    # Reopen the same teal artist's prior work under Duet's current writer.
    var app = Duet()
    app._artists[FIRST].strokes.receive(saved)
    _check(app._artists[FIRST].strokes, [10])
    assert_false(app.can_undo(FIRST))
    app.act(FIRST, REFLECT, 0)
    assert_equal(app.ticket(FIRST), 0)
    app.draw(FIRST, _stroke(20))
    app.act(FIRST, REFLECT, 0)
    assert_true(app.ticket(FIRST) > 0)
    print("reflection excluded restored teal, accepted current teal")
