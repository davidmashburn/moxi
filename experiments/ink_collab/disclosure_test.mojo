"""What an authorized Ink peer can read in a trusted, synthetic Pair frame."""

from std.collections import List
from std.testing import assert_equal, assert_false, assert_true
from ymo.any import any_at
from ymo.binary import Reader, bytes_equal
from ymo.doc import decode_update
from peers import Pair
from pins import Pins
from replica import DEFAULT_RGB, LEFT_WING
from session import APPLIED, DENIED, Editor

comptime WRITER = 41
comptime READER = 72
comptime BASE = 0x112233
comptime TRY = 0x445566
comptime FINAL = 0x778899
comptime REVIEW = 0xABCDEF
comptime CONTENT_ANY = 8
comptime CONTENT_DELETED = 1


def _send(author: Editor) raises -> List[UInt8]:
    return Pair(7, 8, 9, 1, 2).send(author.replica)


def _payload(frame: List[UInt8]) raises -> List[UInt8]:
    var reader = Reader(frame)
    _ = reader.read_varuint()  # Ink frame identifier
    _ = reader.read_varuint()  # protocol version
    for field in [7, 8, 9, 1, 2]:
        assert_equal(reader.read_varuint(), field)
    var size = reader.read_varuint()
    assert_equal(size, reader.remaining())
    return reader.read_bytes(size)


def _inspect(
    label: String, author: Editor, mut peer: Editor, visible: Int, paints: List[Int]
) raises:
    var frame = _send(author)
    var data = _payload(frame)
    assert_true(bytes_equal(data, author.replica.update()))
    var decoded = decode_update(data)
    var colors = List[Int]()
    for item in decoded.blocks:
        assert_equal(item.client, WRITER)
        assert_equal(item.clock, len(colors))
        if item.clock == 0:
            assert_equal(item.parent, String("ink.fills"))
            assert_equal(item.parent_sub, String("upper-left"))
        else:
            assert_equal(item.origin_client, WRITER)
            assert_equal(item.origin_clock, item.clock - 1)
        assert_equal(item.kind, CONTENT_ANY)
        for index in range(item.length):
            colors.append(any_at(item.payload, index).number)
    assert_equal(colors, paints)
    assert_equal(len(decoded.deletes), 1)
    var deletion = decoded.deletes[0]
    assert_equal(deletion.client, WRITER)
    assert_equal(deletion.clock, 0)
    var deleted = len(paints) if visible == DEFAULT_RGB else len(paints) - 1
    assert_equal(deletion.length, deleted)

    Pair(7, 8, 9, 2, 1).deliver(peer.replica, 1, frame)
    assert_equal(peer.replica.color(LEFT_WING), visible)
    assert_false(peer.undo())
    var after = decode_update(peer.replica.update())
    var markers = 0
    for item in after.blocks:
        if item.kind == CONTENT_DELETED:
            markers += item.length
    assert_equal(markers, deleted)
    print(label, "frame bytes", len(frame), "update bytes", len(data),
          "RGBs", colors, "deleted", deleted, "visible", visible,
          "re-encoded tombstones", markers)


def _offline() raises:
    var a = Editor(WRITER)
    var peer = Editor(READER)
    assert_true(a.paint(LEFT_WING, TRY))
    assert_true(a.undo())
    _inspect("offline undo", a, peer, DEFAULT_RGB, [TRY])

    var b = Editor(WRITER)
    var late = Editor(READER)
    assert_true(b.paint(LEFT_WING, TRY))
    assert_true(b.paint(LEFT_WING, FINAL))
    _inspect("offline overwrite", b, late, FINAL, [TRY, FINAL])


def _paused() raises:
    var a = Editor(WRITER)
    var peer = Editor(READER)
    assert_true(a.paint(LEFT_WING, BASE))
    Pair(7, 8, 9, 2, 1).deliver(peer.replica, 1, _send(a))
    var before = _send(a)
    var pins = Pins()
    var id = a.propose(LEFT_WING, REVIEW, paired=True)
    assert_true(bytes_equal(before, _send(a)))
    assert_true(pins.store(a))
    assert_equal(pins.at(0).rgb, REVIEW)
    assert_equal(a.accept(id, False), DENIED)
    assert_true(bytes_equal(before, _send(a)))
    assert_true(a.reject(id))
    assert_true(bytes_equal(before, _send(a)))
    var revision = pins.revision
    assert_true(pins.recall(a, 0, revision, a.pending))
    assert_true(bytes_equal(before, _send(a)))
    print("Unconfirmed review, pin, denial, dismissal and recall kept identical frame bytes")

    # Only approval commits the suggested RGB. No intervening delivery.
    var recalled = a.pending
    assert_equal(a.accept(recalled, True), APPLIED)
    assert_true(a.undo())
    assert_equal(a.replica.color(LEFT_WING), BASE)
    _inspect("paused approval undo", a, peer, BASE, [BASE, REVIEW, BASE])


def main() raises:
    _offline()
    _paused()
    print("PASS Ink publication disclosure")
