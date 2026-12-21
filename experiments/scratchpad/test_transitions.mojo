"""Compare both peers' visible transitions with batch evaluation after each delivery."""

from std.math import isnan
from std.testing import assert_equal, assert_false, assert_true
from mojj.incremental import SquareMean
from mojj.strings import Expr
from ymo.any import AnyValue, any_int
from ymo.binary import bytes_equal
from ymo.doc import Doc, Edit, delete_edit, insert_any_edit, transact
from ymo.simulated import SimulatedLink, reconcile


# This seed delivers the replacement before the initial array.
comptime SYNC_SEED = 1


struct Observer:
    var reducer: SquareMean
    var previous: List[Float64]

    def __init__(out self, actor: Int):
        self.reducer = SquareMean(actor)
        self.previous = List[Float64]()

    def check(mut self, doc: Doc) raises:
        var values = List[Float64]()
        for i in range(doc.any_length()):
            var cell = doc.get_any(i)
            assert_equal(cell.tag, any_int(0).tag)
            values.append(Float64(cell.number))

        # Pending packets and retries do not create visible revisions.
        if self.reducer.revision < 0 or values != self.previous:
            _ = self.reducer.update(self.reducer.revision + 1, values)
            self.previous = values.copy()
        var expected = Expr["mean of square"].reduce(values)
        var context = (
            "sync seed " + String(SYNC_SEED) + " peer " + String(self.reducer.dataset_version)
            + " revision " + String(self.reducer.revision) + " " + doc.to_json()
        )
        assert_equal(self.reducer.count, len(values), context)
        assert_equal(self.reducer.rebuilds, 1, context)
        if len(values) == 0:
            assert_true(isnan(expected) and isnan(self.reducer.value), context)
        else:
            assert_equal(self.reducer.value, expected, context)


def _replace(mut doc: Doc, value: Int) raises -> List[UInt8]:
    var edits = List[Edit]()
    edits.append(delete_edit(1, 1))
    edits.append(insert_any_edit(1, any_int(value)))
    return transact(doc, edits)


def main() raises:
    var link = SimulatedLink(SYNC_SEED)
    var left = Doc(1, "array", "array")
    var right = Doc(2, "array", "array")
    var a = Observer(1)
    var b = Observer(2)
    a.check(left)
    b.check(right)

    var initial = List[AnyValue]()
    for n in [1, -2, 3]:
        initial.append(any_int(n))
    left.insert_any(0, initial)
    a.check(left)
    link.send(left.encode_update(), to_right=True)
    var change = _replace(left, 7)
    a.check(left)
    link.send(change, to_right=True)
    assert_true(link.deliver(left, right))
    b.check(right)
    assert_equal(right.state(1), 0)
    assert_equal(b.reducer.revision, 0)
    assert_true(link.deliver(left, right))
    b.check(right)
    assert_equal(right.to_json(), String("[1,7,3]"))
    link.send(change, to_right=True)
    assert_true(link.deliver(left, right))
    b.check(right)
    assert_equal(b.reducer.revision, 1)

    # Concurrent replacements survive as two adjacent insertions.
    link.partitioned = True
    link.send(_replace(left, 8), to_right=True)
    link.send(_replace(right, 9), to_right=False)
    a.check(left)
    b.check(right)
    assert_false(link.deliver(left, right))
    link.partitioned = False
    for _ in range(2):
        assert_true(link.deliver(left, right))
        a.check(left)
        b.check(right)
    assert_equal(left.to_json(), String("[1,8,9,3]"))
    assert_equal(right.to_json(), left.to_json())

    # A lost deletion leaves equal clocks but different visible values.
    var clear = List[Edit]()
    clear.append(delete_edit(0, right.any_length()))
    link.send(transact(right, clear), to_right=False)
    b.check(right)
    link.drop()
    assert_equal(right.any_length(), 0)
    assert_equal(left.any_length(), 4)
    assert_true(bytes_equal(left.encode_state_vector(), right.encode_state_vector()))
    reconcile(left, right)
    a.check(left)
    b.check(right)
    assert_equal(left.any_length(), 0)

    # Recover from the empty mean. A late replay must not resurrect old cells.
    var insert = List[Edit]()
    insert.append(insert_any_edit(0, any_int(-6)))
    link.send(transact(left, insert), to_right=True)
    a.check(left)
    assert_true(link.deliver(left, right))
    b.check(right)
    link.send(change, to_right=True)
    assert_true(link.deliver(left, right))
    b.check(right)
    assert_equal(right.to_json(), String("[-6]"))
    assert_equal(left.to_json(), right.to_json())
    assert_equal(a.reducer.revision, 6)
    assert_equal(b.reducer.revision, 5)
    print("scratchpad visible transitions ok")
