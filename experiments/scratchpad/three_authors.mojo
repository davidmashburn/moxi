"""Finite, in-memory three-author update-v1 delivery and history trial.

Each case starts from the same seeded document and authors the same edits.
Only packet arrival order and duplication change. No UI or transport is used.
"""

from std.testing import assert_equal, assert_false, assert_true
from ymo.doc import (
    Doc, Edit, can_redo, can_undo, delete_edit, equal_snapshots, insert_edit,
    manager, redo, snapshot, stop_capturing, transact, undo,
)

comptime AUTHOR_A = 11
comptime AUTHOR_B = 22
comptime AUTHOR_C = 33
comptime CONTROL = 44
comptime SEED = 100
comptime PREFIX = 0
comptime TAIL = 1
comptime REPLACEMENT = 2
comptime SUFFIX = 3
comptime ORIGINAL_ONLY = 0
comptime ADJACENT_DUPLICATES = 1
comptime DELAYED_DUPLICATES = 2
# Replacing a fully deleted seed inserts after concurrent children of that
# seed. This is the pinned ordered-control result, not a formula parser claim.
comptime EDITED = " of squaremean!"
comptime UNDONE = "sum of square!"


def track(mut doc: Doc) raises:
    manager(doc)
    doc.undo.use_manual_clock = True
    doc.undo.manual_time_ms = 1


def insert(mut doc: Doc, index: Int, text: String) raises -> List[UInt8]:
    var edits = List[Edit]()
    edits.append(insert_edit(index, text))
    return transact(doc, edits)


struct Trio:
    var a: Doc
    var b: Doc
    var c: Doc
    var control: Doc
    var updates: List[List[UInt8]]

    def __init__(out self) raises:
        var seed = Doc(SEED, "formula")
        seed.insert(0, "sum")
        var base = seed.encode_update()
        var a = Doc(AUTHOR_A, "formula")
        var b = Doc(AUTHOR_B, "formula")
        var c = Doc(AUTHOR_C, "formula")
        var control = Doc(CONTROL, "formula")
        a.apply_update(base)
        b.apply_update(base)
        c.apply_update(base)
        control.apply_update(base)
        # Seeding precedes the managers. Remote updates must never become
        # another author's undo entries.
        track(a)
        track(b)
        track(c)
        var updates = List[List[UInt8]]()
        updates.append(insert(a, 3, " of "))
        stop_capturing(a)
        updates.append(insert(a, 7, "square"))
        stop_capturing(a)
        var replacement = List[Edit]()
        replacement.append(delete_edit(0, 3))
        replacement.append(insert_edit(0, "mean"))
        updates.append(transact(b, replacement))
        stop_capturing(b)
        updates.append(insert(c, 3, "!"))
        stop_capturing(c)
        # Ordered control has no local edits or undo manager.
        for index in range(len(updates)):
            control.apply_update(updates[index])
        assert_equal(control.to_string(), EDITED)
        self.a = a^
        self.b = b^
        self.c = c^
        self.control = control^
        self.updates = updates^

    def check(self, expected: String) raises:
        var target = snapshot(self.control)
        assert_equal(self.control.to_string(), expected)
        assert_equal(self.a.to_string(), expected)
        assert_equal(self.b.to_string(), expected)
        assert_equal(self.c.to_string(), expected)
        assert_true(equal_snapshots(snapshot(self.a), target))
        assert_true(equal_snapshots(snapshot(self.b), target))
        assert_true(equal_snapshots(snapshot(self.c), target))

    def history(mut self) raises:
        assert_true(can_undo(self.a))
        assert_true(can_undo(self.b))
        assert_true(can_undo(self.c))
        assert_false(can_redo(self.a))
        assert_false(can_redo(self.b))
        assert_false(can_redo(self.c))
        var before = self.b.encode_state_vector()
        undo(self.b)
        assert_false(can_undo(self.b))
        assert_true(can_redo(self.b))
        assert_equal(self.b.to_string(), UNDONE)
        # An additional undo cannot consume A's or C's contributions.
        var once = snapshot(self.b)
        undo(self.b)
        assert_true(equal_snapshots(once, snapshot(self.b)))
        var inverse = self.b.encode_diff(before)
        self.c.apply_update(inverse)
        self.a.apply_update(inverse)
        self.c.apply_update(inverse)
        self.a.apply_update(inverse)
        self.control.apply_update(inverse)
        self.check(UNDONE)
        assert_true(can_undo(self.a))
        assert_true(can_undo(self.c))
        assert_false(can_redo(self.a))
        assert_false(can_redo(self.c))
        before = self.b.encode_state_vector()
        redo(self.b)
        assert_true(can_undo(self.b))
        assert_false(can_redo(self.b))
        var redone = snapshot(self.b)
        redo(self.b)
        assert_true(equal_snapshots(redone, snapshot(self.b)))
        var forward = self.b.encode_diff(before)
        self.a.apply_update(forward)
        self.c.apply_update(forward)
        self.a.apply_update(forward)
        self.c.apply_update(forward)
        self.control.apply_update(forward)
        self.check(EDITED)
        assert_true(can_undo(self.a))
        assert_true(can_undo(self.c))
        assert_false(can_redo(self.a))
        assert_false(can_redo(self.c))


def order3(rank: Int, last: Int) raises -> List[Int]:
    var ordinal = 0
    for first in range(3):
        for second in range(3):
            if second == first:
                continue
            for third in range(3):
                if third == first or third == second:
                    continue
                if ordinal == rank:
                    var result = List[Int]()
                    result.append(last if first == 2 else first)
                    result.append(last if second == 2 else second)
                    result.append(last if third == 2 else third)
                    return result^
                ordinal += 1
    raise Error("invalid permutation rank")


def deliver(
    mut doc: Doc, updates: List[List[UInt8]], order: List[Int], duplicate_mode: Int,
) raises -> Int:
    var prefix_seen = False
    var delayed_tail = 0
    for index in range(len(order)):
        var packet = order[index]
        var before = snapshot(doc)
        doc.apply_update(updates[packet])
        if duplicate_mode == ADJACENT_DUPLICATES:
            doc.apply_update(updates[packet])
        if packet == TAIL and not prefix_seen:
            assert_true(equal_snapshots(before, snapshot(doc)))
            delayed_tail += 1
        if packet == PREFIX:
            prefix_seen = True
    if duplicate_mode == DELAYED_DUPLICATES:
        for index in range(len(order) - 1, -1, -1):
            doc.apply_update(updates[order[index]])
    return delayed_tail


def main() raises:
    var cases = 0
    var delayed_tails = 0
    # A already owns PREFIX+TAIL; B owns REPLACEMENT; C owns SUFFIX.
    # Exhaust all 2 * 6 * 6 distinct remote first-arrival orders. Since no
    # author edits during a drain, cross-recipient interleaving is irrelevant.
    for mode in range(3):
        for a_order in range(2):
            for b_order in range(6):
                for c_order in range(6):
                    print("CASE", cases, "mode", mode, "A", a_order,
                          "B", b_order, "C", c_order)
                    var trio = Trio()
                    var to_a = List[Int]()
                    to_a.append(REPLACEMENT if a_order == 0 else SUFFIX)
                    to_a.append(SUFFIX if a_order == 0 else REPLACEMENT)
                    var to_b = order3(b_order, SUFFIX)
                    var to_c = order3(c_order, REPLACEMENT)
                    delayed_tails += deliver(trio.a, trio.updates, to_a, mode)
                    delayed_tails += deliver(trio.b, trio.updates, to_b, mode)
                    delayed_tails += deliver(trio.c, trio.updates, to_c, mode)
                    trio.check(EDITED)
                    trio.history()
                    cases += 1
    assert_equal(cases, 216)
    assert_equal(delayed_tails, 216)
    print("PASS three authors:", cases, "schedules;", delayed_tails,
          "dependency stalls; snapshot, duplicate, undo and redo checks")
