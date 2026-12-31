"""Local command order across a Studio geometry history and shared ymo fills."""

from std.testing import assert_equal, assert_false, assert_true
from moxi_vector.studio import Studio
from ymo.any import any_int
from ymo.doc import (
    manager, select_undo_manager, add_tracked_origin, remove_tracked_origin,
    map_set_edit, transact, undo, redo, can_undo, can_redo,
)
from ink_review.replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB, _key
from studio_fixture import fixture
import base

comptime TEAL = 0x087F81
comptime IRIS = 0x8657CD
comptime MOVE = "move"


@no_inline
def _copy(source: Studio) raises -> Studio:
    """Reopen only the manifest and editable vector blocks of this fixture."""
    var book = Studio()
    var remaining = base.read_manifest(book, base.manifest(source))
    var blocks = base.CopyCursor()
    blocks.slot = 0
    while remaining:
        remaining = base.read_block(book, blocks.next_block(source), remaining)
    assert_equal(book.cursor, 0)
    return book^


struct Timeline:
    var geometry: Studio
    var fills: Replica
    var past: List[String]
    var future: List[String]
    var serial: Int

    def __init__(out self) raises:
        self.geometry = _copy(fixture(False, False, False))
        self.fills = Replica(1)
        self.past = List[String]()
        self.future = List[String]()
        self.serial = 0

    def move(mut self) raises:
        assert_true(self.geometry.move_marks([2], 12.25, -3.5))
        self.past.append(MOVE)
        self.future.clear()

    def paint(mut self, wing: Int, rgb: Int) raises:
        # Give each command exactly one history item. A single manager could
        # skip over a shadowed fill into a paint older than the last move.
        self.serial += 1
        var name = String("fill-", self.serial)
        ref doc = self.fills._doc
        manager(doc, 0, name=name)
        remove_tracked_origin(doc, None)
        add_tracked_origin(doc, name)
        _ = transact(doc, [map_set_edit(_key(wing), any_int(rgb))], name)
        assert_true(can_undo(doc))
        self.past.append(name)
        self.future.clear()

    def step(mut self, *, forward: Bool = False) raises -> Bool:
        while (len(self.future) if forward else len(self.past)):
            var name = self.future.pop() if forward else self.past.pop()
            if name == MOVE:
                var cursor = self.geometry.cursor
                if forward:
                    self.geometry.redo()
                else:
                    self.geometry.undo()
                assert_equal(self.geometry.cursor, cursor + (1 if forward else -1))
            else:
                ref doc = self.fills._doc
                select_undo_manager(doc, name)
                if forward:
                    redo(doc)
                    if not can_undo(doc):
                        continue
                else:
                    undo(doc)
                    if not can_redo(doc):
                        continue
            if forward:
                self.past.append(name)
            else:
                self.future.append(name)
            return True
        return False

    @no_inline
    def check(self, left: Int, right: Int, moved: Bool) raises:
        # Only a disposable copy owns the projected recolors. No receipt or
        # local fill should create a command on the geometry history.
        assert_equal(self.geometry.cursor, Int(moved))
        var shown = _copy(self.geometry)
        var expected = fixture(False, False, moved)
        var fresh = Replica(3)
        fresh.receive(self.fills.update())
        for slot in [LEFT_WING, RIGHT_WING]:
            var rgb = left if slot == LEFT_WING else right
            assert_equal(fresh.color(slot), rgb)
            assert_equal(fresh.version(slot), self.fills.version(slot))
            assert_equal(self.fills.color(slot), rgb)
            if rgb != DEFAULT_RGB:
                assert_true(shown.recolor([slot], UInt32(rgb) << 8))
                # Independent oracle. Both original fills have alpha 127.
                expected.marks[slot].color = (UInt32(rgb) << 8) | 127
        assert_false(fresh.undo())
        assert_true(base.manifest(shown) == base.manifest(expected))
        var a = base.CopyCursor()
        var b = base.CopyCursor()
        a.slot = 0
        b.slot = 0
        while a.slot < len(shown.marks):
            assert_true(a.next_block(shown) == b.next_block(expected))
            assert_equal(a.slot, b.slot)
        assert_equal(a.slot, len(expected.marks))


def _naive() raises:
    var book = _copy(fixture(False, False, False))
    assert_true(book.move_marks([2], 12.25, -3.5))
    var peer = Replica(2)
    peer.paint(LEFT_WING, IRIS)
    var received = UInt32(peer.color(LEFT_WING)) << 8
    assert_true(book.recolor([0], received))
    book.undo()
    assert_equal(book.path_paint(0).color >> 8, UInt32(DEFAULT_RGB))
    assert_equal(book.offset(2).x, Float64(12.25))
    book.undo()
    assert_true(book.can_redo())
    assert_true(book.recolor([0], received))
    assert_false(book.can_redo())

    # A selective fill history alone has no idea the stroke moved in between.
    var paints = Replica(1)
    paints.paint(RIGHT_WING, TEAL)
    assert_true(book.move_marks([2], 12.25, -3.5))
    paints.paint(LEFT_WING, IRIS)
    var other = Replica(2)
    other.receive(paints.update())
    other.paint(LEFT_WING, IRIS)
    paints.receive(other.update())
    assert_true(paints.undo())
    assert_equal(paints.color(RIGHT_WING), DEFAULT_RGB)
    assert_equal(book.offset(2).x, Float64(12.25))
    print("Controls: imported paint undone, geometry redo lost, fill undo crossed a move")


def _interleaved() raises:
    var a = Timeline()
    a.paint(RIGHT_WING, TEAL)
    a.move()
    a.paint(LEFT_WING, IRIS)
    var b = Replica(2)
    b.receive(a.fills.update())
    b.paint(LEFT_WING, IRIS)
    var winner = b.version(LEFT_WING)
    assert_true(a.fills.version(LEFT_WING) != winner)
    a.fills.receive(b.update())
    a.fills.receive(b.update())
    a.check(IRIS, TEAL, True)
    assert_true(a.step())
    a.check(IRIS, TEAL, False)
    assert_true(a.step())
    assert_false(a.step())
    a.check(IRIS, DEFAULT_RGB, False)
    assert_true(a.step(forward=True))
    a.check(IRIS, TEAL, False)
    assert_true(a.step(forward=True))
    assert_false(a.step(forward=True))
    a.check(IRIS, TEAL, True)
    assert_equal(a.fills.version(LEFT_WING), winner)
    b.receive(a.fills.update())
    assert_equal(b.version(LEFT_WING), winner)
    assert_equal(b.version(RIGHT_WING), a.fills.version(RIGHT_WING))
    print("Same RGB, different peer version: undo move then right fill, redo both")


def _branches() raises:
    var a = Timeline()
    a.move()
    var b = Replica(2)
    b.paint(LEFT_WING, IRIS)
    a.fills.receive(b.update())
    assert_true(a.step())
    a.check(IRIS, DEFAULT_RGB, False)
    assert_equal(a.fills.version(LEFT_WING), b.version(LEFT_WING))
    b.paint(LEFT_WING, TEAL)
    a.fills.receive(b.update())
    assert_true(a.step(forward=True))
    a.check(TEAL, DEFAULT_RGB, True)
    assert_true(a.step())
    a.paint(RIGHT_WING, IRIS)
    assert_true(a.geometry.can_redo())
    assert_false(a.step(forward=True))
    a.check(TEAL, IRIS, False)
    assert_true(a.step())
    b.receive(a.fills.update())
    b.paint(RIGHT_WING, TEAL)
    a.fills.receive(b.update())
    assert_false(a.step(forward=True))
    a.check(TEAL, TEAL, False)
    assert_equal(a.fills.version(RIGHT_WING), b.version(RIGHT_WING))
    print("Peer delivery retained move redo, local paint branched, peer blocked fill redo")


def _same_key() raises:
    var a = Timeline()
    a.paint(LEFT_WING, IRIS)
    a.move()
    a.paint(LEFT_WING, TEAL)
    assert_true(a.step())
    a.check(IRIS, DEFAULT_RGB, True)
    assert_true(a.step())
    a.check(IRIS, DEFAULT_RGB, False)
    assert_true(a.step())
    a.check(DEFAULT_RGB, DEFAULT_RGB, False)
    assert_true(a.step(forward=True))
    a.check(IRIS, DEFAULT_RGB, False)
    assert_true(a.step(forward=True))
    assert_true(a.step(forward=True))
    a.check(TEAL, DEFAULT_RGB, True)
    print("Two paints of one path across a move: full undo and redo")


def main() raises:
    _naive()
    _interleaved()
    _branches()
    _same_key()
