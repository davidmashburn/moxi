"""Compare local grouping and merge granularity using two real ymo maps."""

from std.collections import List
from std.testing import assert_equal, assert_raises
from ymo.any import any_array, any_child, any_int
from ymo.doc import Doc, Edit, manager, map_set_edit, transact, undo
from replica import DEFAULT_RGB
from workspace import CORAL, IRIS, TEAL

comptime LEFT = "upper-left"
comptime RIGHT = "upper-right"
comptime BOTH = "upper-pair"
comptime ROOT = "ink.fills"
comptime UNCHANGED = -1
comptime CONCURRENT = 0
comptime DISJOINT = 1
comptime LATER = 2


def _swatch(rgb: Int) raises -> String:
    if rgb == DEFAULT_RGB:
        return "G"
    if rgb == CORAL:
        return "C"
    if rgb == IRIS:
        return "I"
    if rgb == TEAL:
        return "T"
    raise Error("Unexpected palette color")


struct Artist:
    var doc: Doc
    var pair: Bool

    def __init__(out self, writer: Int, pair: Bool) raises:
        self.doc = Doc(writer, ROOT, "map")
        manager(self.doc, capture_timeout_ms=0)
        self.pair = pair

    def color(self, left: Bool) raises -> Int:
        var key = String(LEFT if left else RIGHT)
        if self.pair:
            if not self.doc.map_has(BOTH):
                return DEFAULT_RGB
            return any_child(self.doc.map_get(BOTH), 0 if left else 1).number
        if not self.doc.map_has(key):
            return DEFAULT_RGB
        return self.doc.map_get(key).number

    def visible(self) raises -> String:
        return _swatch(self.color(True)) + _swatch(self.color(False))

    @no_inline
    def paint(mut self, left: Int, right: Int) raises -> List[UInt8]:
        var edits = List[Edit]()
        if self.pair:
            # A single-wing edit must copy the other *observed* color.
            var l = self.color(True) if left == UNCHANGED else left
            var r = self.color(False) if right == UNCHANGED else right
            edits.append(map_set_edit(BOTH, any_array([any_int(l), any_int(r)])))
        else:
            if left != UNCHANGED:
                edits.append(map_set_edit(LEFT, any_int(left)))
            if right != UNCHANGED:
                edits.append(map_set_edit(RIGHT, any_int(right)))
        return transact(self.doc, edits)

    def receive(mut self, update: List[UInt8]) raises:
        self.doc.apply_update(update, "peer")


@no_inline
def _agree(a: Artist, b: Artist, late: Artist) raises -> String:
    var result = a.visible()
    assert_equal(b.visible(), result)
    assert_equal(late.visible(), result)
    return result^


@no_inline
def _undo(mut owner: Artist, mut peer: Artist, mut late: Artist) raises -> String:
    undo(owner.doc)
    var full = owner.doc.encode_update()
    peer.receive(full)
    late.receive(full)
    late.receive(full)
    return _agree(owner, peer, late)


@no_inline
def _check_undos(reader: Artist, kind: Int, a_first: Bool, swap_ids: Bool,
                 first: String, second: String) raises:
    if kind == LATER:
        if a_first:
            assert_equal(first, String("CT" if reader.pair else "GT"))
        else:
            assert_equal(first, String("CI"))
        assert_equal(second, String("CI" if reader.pair else "GI"))
        # B reinstated A's iris under B's own clock. A cannot undo that item.
        ref store = reader.doc.store
        var where = store._map_rightmost(ROOT, BOTH if reader.pair else RIGHT)
        var restored = store._get(where)
        assert_equal(restored.client, 22)
        assert_equal(restored.clock, 1)
        return
    if swap_ids:
        assert_equal(first, String("GG" if a_first else "CI"))
    elif a_first:
        assert_equal(first, String("GT"))
    else:
        assert_equal(first, String("GG" if reader.pair else "CG"))
    assert_equal(second, String("GG"))


@no_inline
def _trial(pair: Bool, kind: Int, a_first: Bool, swap_ids: Bool = False) raises:
    var seed = Artist(5, pair)
    var base = seed.paint(DEFAULT_RGB, DEFAULT_RGB)
    var a = Artist(22 if swap_ids else 11, pair)
    var b = Artist(11 if swap_ids else 22, pair)
    a.receive(base)
    b.receive(base)
    var one = a.paint(CORAL, UNCHANGED if kind == DISJOINT else IRIS)
    assert_equal(len(a.doc.undo.undo_stack), 1)
    if kind == LATER:
        b.receive(one)
        assert_equal(b.visible(), String("CI"))
    var two = b.paint(UNCHANGED, TEAL)
    assert_equal(len(b.doc.undo.undo_stack), 1)
    a.receive(two)
    b.receive(one)
    # A cold reader gets the newest delta twice before its prerequisites.
    var late = Artist(33, pair)
    late.receive(two)
    late.receive(two)
    late.receive(one)
    late.receive(base)
    late.receive(one)
    var merged = _agree(a, b, late)
    var expect = String("CT")
    if swap_ids:
        expect = "CI"
    elif pair and kind != LATER:
        expect = "GT"
    assert_equal(merged, expect)
    assert_equal(len(late.doc.undo.undo_stack), 0)
    undo(late.doc)
    assert_equal(late.visible(), merged)
    var first: String
    var second: String
    if a_first:
        first = _undo(a, b, late)
        second = _undo(b, a, late)
    else:
        first = _undo(b, a, late)
        second = _undo(a, b, late)
    _check_undos(late, kind, a_first, swap_ids, first, second)
    # Retrying pre-undo deltas after both undos must not revive edits.
    late.receive(one)
    late.receive(two)
    assert_equal(_agree(a, b, late), second)
    var label = String("disjoint" if kind == DISJOINT else "concurrent")
    if kind == LATER:
        label = "later"
    if swap_ids:
        label = "reversed IDs"
    print("pair" if pair else "keys", label, "AB" if a_first else "BA",
          merged, first, second, "delta bytes", len(one), len(two))


def _interrupt(mut doc: Doc) raises:
    doc.map_set(LEFT, any_int(CORAL))
    raise Error("Stopped before the second assignment")


@no_inline
def _local(pair: Bool) raises:
    var seed = Artist(5, pair)
    var a = Artist(11, pair)
    a.receive(seed.paint(DEFAULT_RGB, DEFAULT_RGB))
    _ = a.paint(CORAL, IRIS)
    assert_equal(a.visible(), String("CI"))
    assert_equal(len(a.doc.undo.undo_stack), 1)
    undo(a.doc)
    assert_equal(a.visible(), String("GG"))
    if not pair:
        with assert_raises():
            _ = transact(a.doc, _interrupt)
        assert_equal(a.visible(), String("CG"))


def main() raises:
    for pair in [False, True]:
        _local(pair)
        for a_first in [True, False]:
            for kind in [CONCURRENT, DISJOINT, LATER]:
                _trial(pair, kind, a_first)
            _trial(pair, CONCURRENT, a_first, swap_ids=True)
    print("PASS palette grouping, merge, replay, local undo and interrupted callback")
