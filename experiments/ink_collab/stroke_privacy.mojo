"""Compare trusted whole-array sends with and without a GC-only round trip."""

from std.testing import assert_equal, assert_true
from moxi_vector.archive import encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.any import any_bytes_data
from ymo.binary import bytes_equal
from ymo.doc import RelativePosition, absolute_index, relative_from_index, encode_relative
from marks import Strokes


comptime BASE = 10
comptime LEFT = 20
comptime RIGHT = 30
comptime PRIVATE = 99


def _tap(tag: Int) -> Mark:
    return Mark([InkVertex(Float64(tag), 25.5, 7)], UInt32(0xA10000FF | (tag << 8)))


def _write(name: String, data: List[UInt8]) raises:
    with open(name, "w") as f:
        f.write_bytes(data[:])


@no_inline
def _send(log: Strokes, gc: Bool, name: String) raises -> List[UInt8]:
    var data = log.update()
    if gc:
        var scratch = Strokes(103)
        scratch.receive(data)
        data = scratch.update()
    _write(name, data)
    return data^


def _check(log: Strokes, order: List[Int]) raises:
    var rows = log._doc.array_slice()
    assert_equal(len(rows), len(order))
    for i in range(len(order)):
        assert_true(bytes_equal(any_bytes_data(rows[i].value), encode_mark(_tap(order[i]))))


@no_inline
def _compare(a: Strokes, b: Strokes, order: List[Int], anchor: RelativePosition,
             deleted: RelativePosition, mut trace: List[Int]) raises:
    _check(a, order)
    _check(b, order)
    assert_true(bytes_equal(a._doc.encode_state_vector(), b._doc.encode_state_vector()))
    for pos in [anchor, deleted]:
        var index = absolute_index(a._doc, pos, False)
        assert_equal(index, absolute_index(b._doc, pos, False))
        trace.append(index)
        trace.append(absolute_index(a._doc, pos))
        trace.append(absolute_index(b._doc, pos))


@no_inline
def _trial(left: Int, right: Int, gc: Bool) raises -> List[Int]:
    var prefix = String(left, "-gc-" if gc else "-raw-")
    var a = Strokes(left)
    var b = Strokes(right)
    a.append(_tap(BASE))
    var base = _send(a, gc, prefix + "base")
    b.receive(base)
    a.append(_tap(LEFT))
    var anchor = relative_from_index(a._doc, 1)
    _write(prefix + "anchor", encode_relative(anchor))
    a.append(_tap(PRIVATE))
    var deleted = relative_from_index(a._doc, 2)
    a.undo()
    _check(a, [BASE, LEFT])
    b.append(_tap(RIGHT))
    var offer = _send(a, gc, prefix + "offer")
    var other = _send(b, gc, prefix + "other")
    a.receive(other)
    b.receive(offer)
    b.receive(offer)
    var merged = _send(a, gc, prefix + "merged")
    var order: List[Int] = [BASE, LEFT, RIGHT]
    if left > right:
        order = [BASE, RIGHT, LEFT]
    var trace = List[Int]()
    _compare(a, b, order, anchor, deleted, trace)
    var late = Strokes(104)
    late.receive(merged)
    late.receive(base)
    late.undo()
    _compare(a, late, order, anchor, deleted, trace)

    # Confirm the sender still has private Redo. Undo it again before sending.
    a.redo()
    var rows = a._doc.array_slice()
    assert_equal(len(rows), 4)
    assert_true(bytes_equal(any_bytes_data(rows[absolute_index(a._doc, deleted)].value),
                            encode_mark(_tap(PRIVATE))))
    a.undo()
    _check(a, order)
    a.undo()
    b.receive(_send(a, gc, prefix + "undo-a"))
    b.receive(offer)
    _compare(a, b, [BASE, RIGHT], anchor, deleted, trace)
    a.redo()
    b.receive(_send(a, gc, prefix + "redo-a"))
    _compare(a, b, order, anchor, deleted, trace)

    b.undo()
    a.receive(_send(b, gc, prefix + "undo-b"))
    _compare(a, b, [BASE, LEFT], anchor, deleted, trace)
    b.redo()
    a.receive(_send(b, gc, prefix + "redo-b"))
    _compare(a, b, order, anchor, deleted, trace)
    var final = _send(a, gc, prefix + "final")
    late.receive(final)
    late.receive(merged)
    _compare(a, late, order, anchor, deleted, trace)
    var fresh = Strokes(105)
    fresh.receive(final)
    _compare(a, fresh, order, anchor, deleted, trace)
    print(prefix, "offer/merged/final bytes", len(offer), len(merged), len(final),
          "old left anchor after Redo, sender/fresh", absolute_index(a._doc, anchor),
          absolute_index(fresh._doc, anchor))
    return trace^


def main() raises:
    for left in [41, 72]:
        var right = 72 if left == 41 else 41
        var raw = _trial(left, right, False)
        var gc = _trial(left, right, True)
        assert_equal(len(raw), len(gc))
        for i in range(len(raw)):
            assert_equal(raw[i], gc[i])
    print("PASS ymo, both writer orders, private Redo, public Undo/Redo and relative indices")
