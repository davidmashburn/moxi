"""Inspect both full sends at every Duet exchange, before either receive."""

from std.sys import argv
from std.time import perf_counter_ns
from std.testing import assert_equal, assert_true
from moxi_vector.archive import decode_mark, encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.any import AnyValue, any_bytes, any_bytes_data, payload_bytes
from ymo.binary import bytes_equal
from ymo.doc import decode_update, relative_from_index
from duet_wire_filter import Outbound, RAW, REBUILD, MIRROR, MISMATCH
from wire_model import Duet, FIRST, SECOND, TEAL, VIOLET, SYNC, UNDO, REDO, REFLECT, ACCEPT


comptime BASE = 10
comptime OWN = 20
comptime PEER = 30
comptime TAP = 99
comptime LONG = 91
comptime BINARY = 3
comptime DELETED = 1


def _stroke(artist: Int, tag: Int, vertices: Int = 0) -> Mark:
    var points = List[InkVertex]()
    var count = vertices if vertices > 0 else (1024 if tag == LONG else 1)
    for i in range(count):
        points.append(InkVertex(Float64(tag), Float64(7 + i % 300) / 2, 5))
    return Mark(points^, UInt32(TEAL if artist == FIRST else VIOLET))


@no_inline
def _settled(app: Duet, count: Int, mut trace: List[Int]) raises:
    ref left = app._artists[FIRST].strokes._doc
    ref right = app._artists[SECOND].strokes._doc
    var a = left.array_slice()
    var b = right.array_slice()
    assert_equal(len(a), count)
    assert_equal(len(b), count)
    trace.append(count)
    for i in range(count):
        var raw = any_bytes_data(a[i].value)
        assert_true(bytes_equal(raw, any_bytes_data(b[i].value)))
        var x = relative_from_index(left, i)
        var y = relative_from_index(right, i)
        assert_true(x.has_item and y.has_item)
        assert_equal(x.item_client, y.item_client)
        assert_equal(x.item_clock, y.item_clock)
        trace.append(x.item_client)
        trace.append(x.item_clock)
        var mark = decode_mark(raw)
        trace.append(Int(mark.points[0].x))


@no_inline
def _audit(app: Duet, author: Int) raises:
    var peer = 1 - author
    var hidden = 0
    var deleted = 0
    var offer_hidden = 0
    var offer_clocks = 0
    assert_equal(len(app.sent), 20)
    for i in range(len(app.sent)):
        var packet = decode_update(app.sent[i])
        var tap = False
        var long_mark = False
        for item in packet.blocks:
            if item.kind == DELETED:
                continue
            assert_equal(item.kind, BINARY)
            var raw = payload_bytes(item.payload)
            var mark = decode_mark(raw)
            var tag = Int(mark.points[0].x)
            assert_true(tag == BASE or tag == OWN or tag == PEER or tag == TAP or tag == LONG)
            var artist = peer if tag == PEER else author
            assert_equal(item.client, app._artists[artist].strokes._doc.store.client_id)
            assert_true(bytes_equal(raw, encode_mark(_stroke(artist, tag))))
            var removed = False
            for span in packet.deletes:
                if span.client == item.client and span.clock <= item.clock and item.clock < span.clock + span.length:
                    removed = True
            if (tag == TAP and i < 10) or (tag == LONG and i < 12):
                hidden += 1
                if i == 2 + author:
                    offer_hidden += 1
            if removed:
                deleted += 1
            elif tag == TAP:
                tap = True
            elif tag == LONG:
                long_mark = True
        if i == 2 + author:
            for span in packet.deletes:
                if span.client == app._artists[author].strokes._doc.store.client_id:
                    for clock in [2, 3]:
                        if span.clock <= clock and clock < span.clock + span.length:
                            offer_clocks += 1
        # Each peer prepares its send before receiving the other's deletion.
        assert_equal(tap, i == 10 + author or (i >= 12 and i < 16) or i == 16 + peer)
        assert_equal(long_mark, i == 12 + author or i == 14 + peer)
    assert_equal(offer_clocks, 2)
    assert_equal(offer_hidden, 2 if app.mode == RAW else 0)
    if app.mode != RAW:
        assert_equal(hidden, 0)
        assert_equal(deleted, 0)
    print("artist", author, "mode", app.mode, "frames", len(app.sent),
          "offer bytes", len(app.sent[2 + author]), "merged bytes", len(app.sent[4 + author]),
          "pre-Redo payloads", hidden, "deleted payloads", deleted)


@no_inline
def _trial(a: Int, mode: Int) raises -> List[Int]:
    var b = 1 - a
    var trace = List[Int]()
    var app = Duet()
    app.mode = mode
    app.draw(a, _stroke(a, BASE))
    app.act(a, SYNC, 0)
    _settled(app, 1, trace)
    app.act(a, SYNC, 0)
    app.draw(a, _stroke(a, OWN))
    app.draw(b, _stroke(b, PEER))
    app.draw(a, _stroke(a, TAP))
    app.draw(a, _stroke(a, LONG))
    app.act(a, REFLECT, 0)
    var stale = app.ticket(a)
    assert_true(stale > 0)
    app.act(a, UNDO, 0)
    app.act(a, UNDO, 0)
    app.act(a, ACCEPT, stale)
    assert_equal(app.ticket(a), 0)
    assert_true(app.can_redo(a))
    assert_equal(len(app.sent), 2)
    app.act(b, SYNC, 0)
    _settled(app, 3, trace)
    # Duplicate delivery through the same Strokes.receive path.
    for side in [FIRST, SECOND]:
        var duplicate = app.sent[2 + side].copy()
        app._artists[1 - side].strokes.receive(duplicate)
    _settled(app, 3, trace)
    app.act(a, SYNC, 0)
    app.act(a, SYNC, 0)
    _settled(app, 3, trace)
    app.act(b, UNDO, 0)
    _settled(app, 2, trace)
    app.act(b, REDO, 0)
    _settled(app, 3, trace)
    app.act(a, REDO, 0)
    _settled(app, 4, trace)
    app.act(a, REDO, 0)
    _settled(app, 5, trace)
    app.act(a, REFLECT, 0)
    var fresh = app.ticket(a)
    assert_true(fresh > stale)
    app.act(a, ACCEPT, stale)
    assert_equal(app.ticket(a), fresh)
    assert_equal(len(app.sent), 14)
    var clocks = app._artists[a].strokes._doc.encode_state_vector()
    if mode == MIRROR:
        assert_true(bytes_equal(clocks, app.outgoing[a]._doc.encode_state_vector()))
    app.act(a, UNDO, 0)
    assert_true(bytes_equal(clocks, app._artists[a].strokes._doc.encode_state_vector()))
    _settled(app, 4, trace)
    app.act(a, UNDO, 0)
    _settled(app, 3, trace)
    app.act(b, SYNC, 0)
    if mode == MIRROR:
        # Lose only outgoing scratch while paused. The live history survives.
        app.outgoing = [Outbound(), Outbound()]
    app.act(b, SYNC, 0)
    _settled(app, 3, trace)
    _audit(app, a)
    return trace^


@no_inline
def _reject_mismatch() raises:
    var app = Duet()
    app.mode = MIRROR
    app.draw(FIRST, _stroke(FIRST, BASE))
    # Simulate stale scratch ahead of its owner as the second send prepares.
    var wrong = app._artists[FIRST].strokes.update()
    app.outgoing[SECOND]._doc.apply_update(wrong, "peer")
    var rejected = False
    try:
        app.act(FIRST, SYNC, 0)
    except err:
        assert_equal(String(err), String(MISMATCH))
        rejected = True
    assert_true(rejected and not app.linked)
    assert_equal(len(app.sent), 0)
    assert_equal(len(app._artists[SECOND].strokes._doc.array_slice()), 0)


comptime SAMPLES = 7


def _report(label: String, mut ns: List[Int]):
    for i in range(1, len(ns)):
        var j = i
        while j > 0 and ns[j] < ns[j - 1]:
            var temp = ns[j]
            ns[j] = ns[j - 1]
            ns[j - 1] = temp
            j -= 1
    print(label, "us median/min/max", ns[SAMPLES // 2] // 1000, ns[0] // 1000, ns[SAMPLES - 1] // 1000)


@no_inline
def _cost(name: String, mode: Int) raises:
    var app = Duet()
    app.mode = mode
    app.timed = True
    var count = 8
    var vertices = 16
    if name == "lines":
        count = 10
        vertices = 1024
    elif name == "dots":
        count = 1000
        vertices = 1
    elif name != "small":
        raise Error("Unknown drawing")
    # Seed each half in one offline transaction. Each mark is one binary item.
    for side in [FIRST, SECOND]:
        var items = List[AnyValue]()
        for i in range(count // 2):
            items.append(any_bytes(encode_mark(_stroke(side, 10 + i % 70, vertices))))
        app._artists[side].strokes._doc.array_push(items)
    app.draw(FIRST, _stroke(FIRST, TAP, vertices))
    app.act(FIRST, UNDO, 0)
    app.act(FIRST, SYNC, 0)
    assert_true(app.linked and app.can_redo(FIRST))
    print(name, "mode", mode, "link us", app.elapsed // 1000, "link bytes", app.size)
    var exchanges = List[Int]()
    var draws = List[Int]()
    for i in range(SAMPLES):
        var mark = _stroke(SECOND, 110 + i)
        var start = Int(perf_counter_ns())
        app.draw(SECOND, mark^)
        draws.append(Int(perf_counter_ns()) - start)
        exchanges.append(app.elapsed)
    assert_true(app.linked and app.can_redo(FIRST))
    assert_equal(len(app.sent), 0)
    for side in [FIRST, SECOND]:
        assert_equal(len(app._artists[side].strokes._doc.array_slice()), count + SAMPLES)
    print("last two-way bytes", app.size)
    _report("exchange", exchanges)
    _report("linked draw", draws)


def main() raises:
    var args = argv()
    if len(args) == 3:
        var mode = RAW
        if args[2] == "gc":
            mode = REBUILD
        elif args[2] == "mirror":
            mode = MIRROR
        elif args[2] != "raw":
            raise Error("Unknown send path")
        _cost(args[1], mode)
        return
    for author in [FIRST, SECOND]:
        var raw = _trial(author, RAW)
        assert_equal(raw, _trial(author, REBUILD))
        assert_equal(raw, _trial(author, MIRROR))
    _reject_mismatch()
    print("Both orders matched on live mark IDs and geometry after each exchange.")
