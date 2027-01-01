"""Compare two independent offline openings of the same saved page."""

from std.testing import assert_equal, assert_true, assert_false
from moxi_vector.archive import encode_mark
from ymo.any import any_bytes, any_bytes_data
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


@no_inline
def _geometry(doc: Doc, tags: List[Int]) raises:
    var items = doc.array_slice()
    assert_equal(len(items), len(tags))
    for i in range(len(items)):
        assert_true(bytes_equal(any_bytes_data(items[i].value), encode_mark(_stroke(tags[i]))))
    assert_false(_pending(doc))


@no_inline
def _automatic(restore_first: Bool) raises:
    # Force a collision by pinning only the other writer to the actual random ID.
    var opening = Doc(root=ROOT, kind="array")
    var writer = opening.store.client_id
    var peer = Strokes(writer)
    peer.append(_stroke(10))
    if restore_first:
        opening.apply_update(peer.update(), "peer")
        assert_true(opening.store.client_id != writer)
    opening.array_push([any_bytes(encode_mark(_stroke(20)))])
    var after_write = opening.store.client_id
    var local = opening.encode_update()
    var remote = peer.update()
    for _ in range(2):
        opening.apply_update(remote, "peer")
        peer.receive(local)
    assert_equal(opening.store.client_id, after_write)
    if restore_first:
        _geometry(opening, [10, 20])
        _check(peer, [10, 20])
        print("automatic writer rotated before edit, full retry agreed on 10 and 20")
        return

    assert_equal(after_write, writer)
    assert_equal(opening.state(writer), 1)
    _geometry(opening, [20])
    _check(peer, [10])
    assert_true(Goal(peer._doc).covered(opening))
    print("same occupied clock, no rotation, full retries kept 20 versus 10")

    # A later remote clock triggers rotation but cannot repair the first item.
    peer.append(_stroke(30))
    opening.apply_update(peer.update(), "peer")
    assert_true(opening.store.client_id != writer)
    peer.receive(opening.encode_update())
    opening.apply_update(peer.update(), "peer")
    _geometry(opening, [20, 30])
    _check(peer, [10, 30])
    assert_true(Goal(peer._doc).covered(opening))
    print("higher clock rotated late, full retry kept 20 and 30 versus 10 and 30")


def main() raises:
    _automatic(True)
    _automatic(False)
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
