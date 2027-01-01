"""Trusted in-memory catch-up over Duet's checked outgoing mirror."""

from std.testing import assert_equal, assert_false, assert_true
from moxi_vector.archive import decode_mark, encode_mark
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from ymo.any import any_bytes_data, payload_bytes
from ymo.binary import bytes_equal
from ymo.delete_set import DeleteSet, delete_sets_equal, merge_delete_sets
from ymo.doc import Doc, create_delete_set_from_store, decode_state_vector, decode_update
from duet import TEAL, _advance
from marks import ROOT, Strokes


comptime HIDDEN = 99
comptime BINARY = 3
comptime LIMIT = 65536


def _stroke(tag: Int) -> Mark:
    var points = List[InkVertex]()
    for i in range(1024):
        points.append(InkVertex(Float64(tag), Float64(7 + i % 300) / 2, 5))
    return Mark(points^, UInt32(TEAL))


@no_inline
def _check(peer: Strokes, tags: List[Int]) raises:
    var items = peer._doc.array_slice()
    assert_equal(len(items), len(tags))
    for i in range(len(items)):
        assert_true(bytes_equal(any_bytes_data(items[i].value), encode_mark(_stroke(tags[i]))))


def _hidden(data: List[UInt8]) raises -> Bool:
    var packet = decode_update(data)
    for block in packet.blocks:
        if block.kind == BINARY:
            var mark = decode_mark(payload_bytes(block.payload))
            if Int(mark.points[0].x) == HIDDEN:
                return True
    return False


def _pending(doc: Doc) -> Bool:
    return len(doc.store.pending) > 0 or len(doc.store.pending_deletes.clients) > 0


struct Goal:
    # From the complete mirror at the same generation, independent of the packet.
    var vector: List[UInt8]
    var deletes: DeleteSet

    def __init__(out self, mirror: Doc) raises:
        self.vector = mirror.encode_state_vector()
        self.deletes = create_delete_set_from_store(mirror)

    def covered(self, scratch: Doc) raises -> Bool:
        if _pending(scratch):
            return False
        var clocks = decode_state_vector(self.vector)
        for entry in clocks:
            if scratch.state(entry.client) < entry.clock:
                return False
        var actual = create_delete_set_from_store(scratch)
        return delete_sets_equal(actual, merge_delete_sets(actual, self.deletes))


@no_inline
def _accept(mut peer: Strokes, wire: List[UInt8], goal: Goal) raises -> Bool:
    assert_false(_hidden(wire))
    var scratch = Doc(104, ROOT, "array")
    scratch.apply_update(peer.update(), "peer")
    scratch.apply_update(wire, "peer")
    if not goal.covered(scratch):
        return False
    # Keep the live manager and history. Only the verified update crosses over.
    peer.receive(wire)
    return True


@no_inline
def _reject(mut peer: Strokes, wire: List[UInt8], goal: Goal) raises:
    var before = peer.update()
    var revision = peer.revision
    assert_false(_accept(peer, wire, goal))
    assert_equal(revision, peer.revision)
    assert_true(bytes_equal(before, peer.update()))


def main() raises:
    var artist = Strokes(11)
    artist.append(_stroke(10))
    var prefix = artist.update()
    var remembered = artist._doc.encode_state_vector()
    artist.append(_stroke(20))
    artist.append(_stroke(30))
    artist.append(_stroke(HIDDEN))
    artist.undo()
    var raw = artist.update()
    assert_true(_hidden(raw))
    var mirror = Doc(103, ROOT, "array")
    _advance(mirror, artist._doc)
    var first = Goal(mirror)
    var full = mirror.encode_update()
    var diff = mirror.encode_diff(remembered)
    assert_true(len(full) > LIMIT and len(diff) <= LIMIT)
    print("bytes raw, checked full, delta", len(raw), len(full), len(diff))

    var exact = Strokes(21)
    exact.receive(prefix)
    assert_true(_accept(exact, diff, first))
    _check(exact, [10, 20, 30])

    var lost = Strokes(23)
    lost.receive(diff)
    _check(lost, [])
    assert_true(_pending(lost._doc))
    print("forgotten base, visible 0, pending blocks and delete clients",
          len(lost._doc.store.pending), len(lost._doc.store.pending_deletes.clients))
    var fresh = Strokes(24)
    _reject(fresh, diff, first)
    assert_true(_accept(fresh, full, first))
    _check(fresh, [10, 20, 30])

    # Same clocks, different deletion coverage. Even the old full packet fails.
    artist.undo()
    _advance(mirror, artist._doc)
    var second = Goal(mirror)
    assert_true(bytes_equal(first.vector, second.vector))
    _reject(exact, full, second)
    var deletion = mirror.encode_diff(first.vector)
    var decoded = decode_update(deletion)
    assert_equal(len(decoded.blocks), 0)
    assert_true(_accept(exact, deletion, second))
    _check(exact, [10, 20])
    print("equal-clock Undo, delete-only bytes", len(deletion))

    # Independent root insert, never used as a predecessor by writer 11.
    var other = Strokes(22)
    other.append(_stroke(40))
    artist.receive(other.update())
    _advance(mirror, artist._doc)
    var third = Goal(mirror)
    var omitted = mirror.encode_diff(other._doc.encode_state_vector())
    var absent = Strokes(33)
    absent.receive(omitted)
    _check(absent, [10, 20])
    assert_false(_pending(absent._doc))
    assert_equal(absent._doc.state(22), 0)
    assert_false(third.covered(absent._doc))

    var local = Strokes(44)
    local.append(_stroke(50))
    local.append(_stroke(60))
    local.undo()
    _reject(local, omitted, third)
    var retry = mirror.encode_update()
    assert_true(_accept(local, retry, third))
    _check(local, [10, 20, 40, 50])
    local.undo()
    _check(local, [10, 20, 40])
    assert_true(third.covered(local._doc))
    print("missing writer, no pending, rejected bytes", len(omitted),
          "full retry bytes", len(retry), "local Undo preserved")
