"""Compare full Pair snapshots with a fresh GC import in the same room."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from std.time import perf_counter_ns
from ymo.any import any_at
from ymo.binary import bytes_equal, Reader
from ymo.doc import decode_update
from disclosure_test import (
    WRITER, READER, BASE, TRY, FINAL, REVIEW, CONTENT_ANY, CONTENT_DELETED, _payload,
)
from peers import Pair
from replica import Replica, LEFT_WING, RIGHT_WING
from session import Editor, APPLIED
from sync_trial import _same, _median


@no_inline
def _filtered(source: Replica, route: Pair) raises -> List[UInt8]:
    # Fixed unused import-only client for these trusted fixtures.
    var scratch = Replica(101)
    scratch.receive(source.update())
    return route.send(scratch)


@no_inline
def _colors(frame: List[UInt8], source: Replica, filtered: Bool) raises -> List[Int]:
    # These disclosure cases use one writer and one key. Verify every clock,
    # including same-RGB replacements and coalesced tombstone ranges.
    var decoded = decode_update(_payload(frame))
    var values = List[Int]()
    var clocks = 0
    var markers = 0
    for item in decoded.blocks:
        assert_equal(item.client, WRITER)
        assert_equal(item.clock, clocks)
        if item.kind == CONTENT_DELETED:
            markers += item.length
        else:
            assert_equal(item.kind, CONTENT_ANY)
            for i in range(item.length):
                values.append(any_at(item.payload, i).number)
        clocks += item.length
    assert_equal(len(decoded.deletes), 1)
    assert_equal(decoded.deletes[0].client, WRITER)
    assert_equal(decoded.deletes[0].clock, 0)
    assert_equal(markers, decoded.deletes[0].length if filtered else 0)
    assert_equal(clocks, source._doc.store.state(WRITER))
    return values^


@no_inline
def _inspect(label: String, author: Editor, history: List[Int], visible: List[Int]) raises:
    var route = Pair(7, 8, 9, 1, 2)
    var raw = route.send(author.replica)
    var clean = _filtered(author.replica, route)
    assert_equal(_colors(raw, author.replica, False), history)
    assert_equal(_colors(clean, author.replica, True), visible)
    var peer = Replica(READER)
    Pair(7, 8, 9, 2, 1).deliver(peer, 1, clean)
    _same(author.replica, peer)
    assert_false(peer.undo())
    assert_true(bytes_equal(raw, route.send(author.replica)))
    # Optional transport for the independent offline JS decoder.
    if len(argv()) == 2 and argv()[1] == "--yjs":
        print("Original", raw)
        print("Pair", clean)
    print(label, "bytes", len(raw), len(clean), "RGBs", history, visible,
          "version", peer.version(LEFT_WING))


@no_inline
def _disclosure() raises:
    var a = Editor(WRITER)
    assert_true(a.paint(LEFT_WING, TRY))
    assert_true(a.undo())
    _inspect("undo", a, [TRY], List[Int]())

    var b = Editor(WRITER)
    assert_true(b.paint(LEFT_WING, TRY))
    assert_true(b.paint(LEFT_WING, FINAL))
    _inspect("overwrite", b, [TRY, FINAL], [FINAL])
    assert_true(b.undo())
    _inspect("undo overwrite", b, [TRY, FINAL, TRY], [TRY])

    var c = Editor(WRITER)
    assert_true(c.paint(LEFT_WING, BASE))
    var id = c.propose(LEFT_WING, REVIEW, paired=True)
    assert_equal(c.accept(id, True), APPLIED)
    assert_true(c.undo())
    _inspect("approved then undone", c, [BASE, REVIEW, BASE], [BASE])


@no_inline
def _only_winners(frame: List[UInt8], source: Replica) raises:
    # Inspect the outgoing bytes, before any recipient can collect them.
    var r = Reader(frame)
    for _ in range(7):
        _ = r.read_varuint()
    var n = r.read_varuint()
    assert_equal(n, r.remaining())
    var decoded = decode_update(r.read_bytes(n))
    var left = source.version(LEFT_WING)
    var right = source.version(RIGHT_WING)
    for item in decoded.blocks:
        if item.kind == CONTENT_DELETED:
            continue
        assert_equal(item.kind, CONTENT_ANY)
        for i in range(item.length):
            var version = String(item.client, "/", item.clock + i)
            assert_true(version == left or version == right)
            var wing = LEFT_WING if version == left else RIGHT_WING
            assert_equal(any_at(item.payload, i).number, source.color(wing))


# Two separate runs of the same schedule. In the filtered run *every*
# publication in both directions goes through the temporary replica.
@no_inline
def _send(author: Replica, member: Int, filtered: Bool) raises -> List[UInt8]:
    var route = Pair(7, 8, 9, member, 3 - member)
    if not filtered:
        return route.send(author)
    var frame = _filtered(author, route)
    _only_winners(frame, author)
    var late = Replica(102)
    Pair(7, 8, 9, 3 - member, member).deliver(late, member, frame)
    _same(author, late)
    assert_false(late.undo())
    return frame^


@no_inline
def _deliver(mut receiver: Replica, member: Int, frame: List[UInt8]) raises:
    var route = Pair(7, 8, 9, member, 3 - member)
    route.deliver(receiver, 3 - member, frame)
    var before = receiver.update()
    route.deliver(receiver, 3 - member, frame)
    assert_true(bytes_equal(before, receiver.update()))


@no_inline
def _exchange(mut a: Replica, mut b: Replica, filtered: Bool) raises:
    var to_b = _send(a, 1, filtered)
    var to_a = _send(b, 2, filtered)
    _deliver(a, 1, to_a)
    _deliver(b, 2, to_b)
    _same(a, b)


@no_inline
def _record(mut trace: List[String], rep: Replica) raises:
    for wing in [LEFT_WING, RIGHT_WING]:
        trace.append(String(rep.color(wing), "@", rep.version(wing)))
    var vector = rep.state_vector()
    for byte in vector:
        trace.append(String(Int(byte)))


@no_inline
def _schedule(a_id: Int, b_id: Int, a_first: Bool, filtered: Bool) raises -> List[String]:
    var a = Replica(a_id)
    var b = Replica(b_id)
    var trace = List[String]()
    a.paint(LEFT_WING, BASE)
    _deliver(b, 2, _send(a, 1, filtered))
    a.paint(LEFT_WING, TRY)
    var delayed = _send(a, 1, filtered)
    a.paint(LEFT_WING, FINAL)
    b.paint(LEFT_WING, REVIEW)
    _exchange(a, b, filtered)
    assert_equal(a.color(LEFT_WING), FINAL if a_id > b_id else REVIEW)
    _record(trace, a)
    _deliver(b, 2, delayed)
    _same(a, b)

    # Each artist tries Undo after the conflict. Compare both orders with
    # the original protocol instead of assuming the losing edit resurfaces.
    for step in range(2):
        var changed: Bool
        if (step == 0) == a_first:
            changed = a.undo()
        else:
            changed = b.undo()
        trace.append(String(changed))
        _exchange(a, b, filtered)
        _record(trace, a)

    a.paint(RIGHT_WING, BASE)
    b.paint(LEFT_WING, FINAL)
    _exchange(a, b, filtered)
    _record(trace, a)
    assert_true(a.undo())
    assert_true(b.undo())
    _exchange(a, b, filtered)
    _record(trace, a)
    _deliver(b, 2, delayed)
    _same(a, b)
    return trace^


@no_inline
def _cost(n: Int, alternating: Bool) raises:
    var author = Replica(0x60000001)
    for i in range(n):
        author.paint(i % 2 if alternating else LEFT_WING, TRY + i)
    var route = Pair(7, 8, 9, 1, 2)
    var raw = route.send(author)
    var clean = _filtered(author, route)
    var plain = List[Int]()
    var extra = List[Int]()
    for trial in range(9):
        for i in range(2):
            var filtered = (trial + i) % 2 == 1
            var start = Int(perf_counter_ns())
            var frame = _filtered(author, route) if filtered else route.send(author)
            var elapsed = Int(perf_counter_ns()) - start
            if filtered:
                assert_true(bytes_equal(clean, frame))
                extra.append(elapsed)
            else:
                assert_true(bytes_equal(raw, frame))
                plain.append(elapsed)
    _only_winners(clean, author)
    var late = Replica(READER)
    _deliver(late, 2, clean)
    _same(author, late)
    print("cost", n, "alternating", alternating, "bytes", len(raw), len(clean),
          "median ns", _median(plain), _median(extra))


def main() raises:
    _disclosure()
    for a_id in [WRITER, READER]:
        var b_id = READER if a_id == WRITER else WRITER
        for a_first in [True, False]:
            var baseline = _schedule(a_id, b_id, a_first, False)
            var candidate = _schedule(a_id, b_id, a_first, True)
            assert_equal(baseline, candidate)
            print("concurrent", a_id, b_id, "A undoes first", a_first, candidate)
    for count in [2, 64, 512]:
        _cost(count, True)
    _cost(512, False)
    print("PASS filtered same-room publication")
