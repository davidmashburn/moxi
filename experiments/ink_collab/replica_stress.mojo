"""Deterministic adversarial delivery tests. Replay a failure by seed."""

from std.collections import List
from replica import Replica, DEFAULT_RGB, LEFT_WING, RIGHT_WING


struct _Schedule:
    var state: Int

    def __init__(out self, seed: Int):
        self.state = seed

    def choose(mut self, count: Int) -> Int:
        self.state = self.state * 48271 % 2147483647
        return self.state % count


struct _View(ImplicitlyCopyable):
    var left: Int
    var right: Int
    var lv: String
    var rv: String

    def __init__(out self, doc: Replica) raises:
        self.left = doc.color(LEFT_WING)
        self.right = doc.color(RIGHT_WING)
        self.lv = doc.version(LEFT_WING)
        self.rv = doc.version(RIGHT_WING)

    def check(self, doc: Replica, label: String) raises:
        var actual = _View(doc)
        if self.lv != actual.lv or self.rv != actual.rv or (
            self.left != actual.left or self.right != actual.right
        ):
            raise Error(String(
                label, " expected ", self.left, "@", self.lv, " ", self.right, "@", self.rv,
                " got ", actual.left, "@", actual.lv, " ", actual.right, "@", actual.rv,
            ))


def _deliver(mut doc: Replica, data: List[UInt8]) raises:
    doc.receive(data)
    var after = _View(doc)
    doc.receive(data)
    after.check(doc, "duplicate delivery")


def _undo(mut doc: Replica, client: Int) raises:
    var before = _View(doc)
    if not doc.undo():
        before.check(doc, "ineffective undo")
        return
    var after = _View(doc)
    var owner = String(client, "/")
    if before.lv != after.lv:
        if not before.lv.startswith(owner) or before.rv != after.rv or before.right != after.right:
            raise Error(String("unexpected left undo by ", client, " from ", before.lv))
    elif not before.rv.startswith(owner) or before.left != after.left:
        raise Error(String("unexpected right undo by ", client, " from ", before.rv))


def _merge(mut docs: List[Replica], messages: List[List[UInt8]]) raises:
    # Capture all heads before forwarding any. No peer can inherit the
    # merge result from a predecessor, and each sees a different order.
    var heads = List[List[UInt8]]()
    for i in range(len(docs)):
        heads.append(docs[i].update())
    for i in range(len(docs)):
        for offset in range(1, len(docs)):
            _deliver(docs[i], heads[(i + offset) % len(docs)])
    var merged = _View(docs[0])
    for i in range(len(docs)):
        merged.check(docs[i], "three-way merge")
        _deliver(docs[i], messages[i])
        merged.check(docs[i], "stale replay after merge")

    # Import the union in reverse chronological order, without any local
    # history retaining overwritten items from garbage collection.
    var reader = Replica(4)
    for i in range(len(messages)):
        reader.receive(messages[len(messages) - 1 - i])
    merged.check(reader, "fresh import")
    if reader.undo():
        raise Error("Imported history was undoable")
    merged.check(reader, "remote-only undo")
    var compact = reader.update()
    for i in range(len(docs)):
        docs[i].receive(compact)
        merged.check(docs[i], "fresh reader round trip")


def _run(seed: Int) raises:
    var draw = _Schedule(seed)
    var docs = List[Replica]()
    var messages = List[List[UInt8]]()
    for i in range(3):
        docs.append(Replica(i + 1))
        docs[i].paint(LEFT_WING, i)
        messages.append(docs[i].update())
    for step in range(36):
        var actor = draw.choose(len(docs))
        var action = draw.choose(5)
        try:
            if action < 2:
                var target = draw.choose(2)
                var old = docs[actor].version(target)
                var other = docs[actor].version(1 - target)
                # A small palette deliberately generates same-color writes.
                var color = draw.choose(4)
                docs[actor].paint(target, color)
                if docs[actor].color(target) != color or docs[actor].version(target) == old:
                    raise Error("paint did not produce a fresh winning item")
                if docs[actor].version(1 - target) != other:
                    raise Error("paint invalidated the other wing")
            elif action == 2:
                _undo(docs[actor], actor + 1)
            else:
                _deliver(docs[actor], messages[draw.choose(len(messages))])
            messages.append(docs[actor].update())
            if (step + 1) % 18 == 0:
                _merge(docs, messages)
        except err:
            raise Error(String("seed ", seed, ", step ", step, ", actor ", actor + 1, ": ", err))


def _deleted_winner() raises:
    var a = Replica(1)
    var b = Replica(2)
    var c = Replica(3)
    a.paint(LEFT_WING, 1)
    b.paint(LEFT_WING, 2)
    c.paint(LEFT_WING, 3)
    var loser = a.update()
    var stale = c.update()
    c.receive(b.update())
    c.receive(loser)
    if not c.undo() or c.color(LEFT_WING) != DEFAULT_RGB:
        raise Error("Undo of a concurrent winner should leave the slot empty")
    var expected = _View(c)
    _deliver(a, c.update())
    _deliver(b, stale)
    _deliver(b, a.update())
    _deliver(a, stale)
    expected.check(a, "deleted winner on first loser")
    expected.check(b, "deleted winner on second loser")
    # Exercise a long chain where the writer's undo history retains items
    # and a fresh importer may coalesce adjacent deleted clocks.
    for i in range(12):
        a.paint(LEFT_WING, i)
    for i in range(12):
        if not a.undo():
            raise Error(String("Missed undo ", i))
    if a.color(LEFT_WING) != DEFAULT_RGB or a.version(LEFT_WING) == expected.lv:
        raise Error("Undo sequence lost deletion identity")
    var fresh = Replica(4)
    _deliver(fresh, a.update())
    _deliver(fresh, loser)
    _View(a).check(fresh, "deleted chain import")


def main() raises:
    _deleted_winner()
    for seed in range(1, 25):
        _run(seed)
    print("Ink stress checks passed (24 three-replica schedules and deleted winner)")
