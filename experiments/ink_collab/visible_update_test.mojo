"""Trusted map export, including incomplete inputs and a nearly full room."""

from std.testing import assert_equal, assert_true, assert_false
from std.time import perf_counter_ns
from ymo.any import any_bool, any_int, any_string
from ymo.binary import bytes_equal
from ymo.doc import decode_update
from replica import LEFT_WING, RIGHT_WING, Replica, _key
from room_limit import _history
from sync_trial import _median, _same
from visible_update import visible_update, _audit, _source_deletes, _DELETED, _ANY


@no_inline
def _check(a: Replica) raises:
    var before = a.update()
    var wire = visible_update(a)
    assert_true(bytes_equal(before, a.update()))
    var late = Replica(101)
    late.receive(wire)
    late.receive(wire)
    _same(a, late)
    assert_false(late.undo())
    assert_true(bytes_equal(wire, visible_update(late)))


@no_inline
def _reject(a: Replica) raises:
    try:
        _ = visible_update(a)
    except:
        return
    raise Error("Shared an unexpected or incomplete map")


@no_inline
def _reject_wire(a: Replica, wire: List[UInt8]) raises:
    var expected = _source_deletes(a)
    try:
        _audit(a, wire, expected)
    except:
        return
    raise Error("Accepted an unexpected outgoing update")


@no_inline
def _invalid() raises:
    var a = Replica(41)
    a.paint(LEFT_WING, 42)
    a.paint(RIGHT_WING, 9)
    a._doc.map_set("third", any_int(17))
    _reject(a)
    a._doc.map_delete("third")
    _reject(a)  # Even if deleted, its name would still be on the wire.
    for value in [any_bool(True), any_int(-1), any_int(0x1000000), any_string("7")]:
        var b = Replica(42)
        b._doc.map_set(_key(LEFT_WING), value)
        _reject(b)
        b.paint(LEFT_WING, 7)
        _reject(b)

    var c = Replica(43)
    c.paint(LEFT_WING, 7)
    var prefix = c.update()
    var vector = c.state_vector()
    c.paint(LEFT_WING, 7)
    var partial = Replica(44)
    partial.receive(c.diff(vector))
    assert_true(len(partial._doc.store.pending) > 0)
    _reject(partial)
    partial.receive(prefix)
    _same(c, partial)
    _check(partial)
    _reject_wire(c, c.update())  # Same RGB at an older retained clock.
    _reject_wire(c, prefix)
    var truncated = visible_update(c)
    _ = truncated.pop()
    _reject_wire(c, truncated)
    var missing = decode_update(visible_update(c))
    missing.blocks[1].origin_clock = 42
    _reject_wire(c, missing.encode())
    var no_delete = decode_update(visible_update(c))
    no_delete.deletes.clear()
    _reject_wire(c, no_delete.encode())

    var d = Replica(45)
    d.paint(RIGHT_WING, 12)
    var original = d.update()
    var start = d.state_vector()
    assert_true(d.undo())
    var waiting = Replica(46)
    waiting.receive(d.diff(start))
    assert_true(len(waiting._doc.store.pending_deletes.clients) > 0)
    _reject(waiting)
    waiting.receive(original)
    _same(d, waiting)
    _check(waiting)
    print("PASS invalid keys, values, clock gap, pending deletes, hidden payload, truncation and missing deletes")


@no_inline
def _normal() raises:
    for writer in [41, 72]:
        var a = Replica(writer)
        var b = Replica(113 - writer)
        _check(a)
        a.paint(LEFT_WING, 0)
        _check(a)
        a.paint(LEFT_WING, 0xFFFFFF)
        _check(a)
        assert_true(a.undo())
        _check(a)
        assert_true(a.undo())
        _check(a)
        a.paint(LEFT_WING, 11)
        b.paint(LEFT_WING, 22)
        b.paint(RIGHT_WING, 33)
        var old = visible_update(a)
        a.receive(visible_update(b))
        b.receive(old)
        _same(a, b)
        _check(a)
        _check(b)
        assert_true(b.undo())
        a.receive(visible_update(b))
        _same(a, b)
        _check(a)
        _check(b)
    print("PASS empty, black, white, Undo, concurrent in both orders and peer Undo")


@no_inline
def _cost(n: Int) raises:
    var source = Replica(0x60000002)
    if n == 7286:
        source.receive(_history(0x60000001, n))
    else:
        for i in range(n):
            source.paint(i % 2, i)
    var plain = source.update()
    var clean = visible_update(source)
    var raw = List[Int]()
    var checked = List[Int]()
    for trial in range(5):
        for i in range(2):
            var filter = (trial + i) % 2 == 0
            var start = Int(perf_counter_ns())
            var wire = visible_update(source) if filter else source.update()
            var elapsed = Int(perf_counter_ns()) - start
            if filter:
                assert_true(bytes_equal(clean, wire))
                checked.append(elapsed)
            else:
                assert_true(bytes_equal(plain, wire))
                raw.append(elapsed)
    var late = Replica(101)
    late.receive(clean)
    _same(source, late)
    var decoded = decode_update(clean)
    var hidden = 0
    var live = 0
    for b in decoded.blocks:
        if b.kind == _DELETED:
            hidden += b.length
        else:
            assert_equal(b.kind, _ANY)
            live += b.length
    assert_equal(live, 2)
    assert_equal(hidden, n - 2)
    print(n, "paints, bytes", len(plain), len(clean), "median us", _median(raw) // 1000,
          _median(checked) // 1000, "live/deleted clocks", live, hidden)


def main() raises:
    _normal()
    _invalid()
    for n in [2, 64, 512, 7286]:
        _cost(n)
