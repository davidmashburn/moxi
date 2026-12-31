"""One upper wing, competing paints, and a peer that missed the partition."""

from std.collections import List
from ymo.any import any_int
from ymo.doc import Doc, Edit, manager, map_delete_edit, map_set_edit, transact, undo
from replica import Replica, LEFT_WING

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D


struct Choices:
    """One live key per paint the next writer has not superseded."""

    var doc: Doc
    var actor: Int

    def __init__(out self, actor: Int) raises:
        self.actor = actor
        self.doc = Doc(actor, "ink.fills", "map")
        manager(self.doc, capture_timeout_ms=0)

    def versions(self) raises -> List[String]:
        return self.doc.map_keys()

    def colors(self) raises -> List[Int]:
        # Equal paints are one swatch but have distinct causal identities.
        # Key iteration follows integration order, so sort for display.
        var result = List[Int]()
        for key in self.versions():
            var rgb = self.doc.map_get(key).number
            if rgb not in result:
                var index = len(result)
                while index > 0 and result[index - 1] > rgb:
                    index -= 1
                result.insert(index, rgb)
        return result^

    def replace(mut self, observed: List[String], rgb: Int) raises -> List[UInt8]:
        # Only trusted snapshots of this wing supply keys. A fresh actor
        # on restart prevents concurrent reuse of a writer's next clock.
        var key = String("upper-left/", self.actor, "/", self.doc.state(self.actor))
        var edits = List[Edit]()
        for old in observed:
            if self.doc.map_has(old):
                edits.append(map_delete_edit(old))
        edits.append(map_set_edit(key, any_int(rgb)))
        return transact(self.doc, edits)

    def paint(mut self, rgb: Int) raises -> List[UInt8]:
        var seen = self.versions()
        return self.replace(seen, rgb)

    def check(self, expected: List[Int], count: Int) raises:
        if self.colors() != expected or len(self.versions()) != count:
            raise Error("Wrong swatches or live version count")


def single_winner() raises -> Int:
    var a = Replica(1)
    var b = Replica(2)
    a.paint(LEFT_WING, TEAL)
    b.paint(LEFT_WING, IRIS)
    a.sync(b)
    var state = a.update()
    var late = Replica(3)
    late.receive(state)
    if late.color(LEFT_WING) != IRIS or late.version(LEFT_WING) != b.version(LEFT_WING):
        raise Error("Unexpected map winner")
    return len(state)


def conflict() raises:
    var a = Choices(1)
    var b = Choices(2)
    var x = a.paint(TEAL)
    var y = b.paint(IRIS)
    a.doc.apply_update(y)
    b.doc.apply_update(x)
    a.check([TEAL, IRIS], 2)
    b.check([TEAL, IRIS], 2)
    var merged = a.doc.encode_update()
    print("Two concurrent paints, single winner and choices bytes", single_winner(), len(merged))

    # C sees only the merged snapshot, then reopens with another writer ID.
    var late = Choices(3)
    late.doc.apply_update(merged)
    late.check([TEAL, IRIS], 2)
    var c = Choices(4)
    c.doc.apply_update(late.doc.encode_update())
    c.check([TEAL, IRIS], 2)
    var reviewed = a.versions()
    var keep = a.replace(reviewed, TEAL)
    var unseen = c.paint(CORAL)
    a.check([TEAL], 1)
    c.check([CORAL], 1)
    a.doc.apply_update(unseen)
    c.doc.apply_update(keep)
    a.check([TEAL, CORAL], 2)
    c.check([TEAL, CORAL], 2)

    # A resolution may arrive before either paint it supersedes. Try all
    # 24 orders with duplicate transactions and compare live identities.
    var messages = List[List[UInt8]]()
    messages.append(x^)
    messages.append(y^)
    messages.append(keep^)
    messages.append(unseen^)
    var orders = 0
    for i in range(4):
        for j in range(4):
            if i == j:
                continue
            for k in range(4):
                if k == i or k == j:
                    continue
                var peer = Choices(5)
                for index in [i, j, k, 6 - i - j - k]:
                    peer.doc.apply_update(messages[index])
                    peer.doc.apply_update(messages[index])
                peer.check([TEAL, CORAL], 2)
                for key in a.versions():
                    if not peer.doc.map_has(key):
                        raise Error("A duplicate or delayed packet changed live identities")
                orders += 1
    print("Duplicated delivery permutations", orders)

    # A later writer that has observed both survivors replaces them both.
    var final_paint = c.paint(IRIS)
    a.doc.apply_update(final_paint)
    a.doc.apply_update(merged)
    a.check([IRIS], 1)
    var reopened = Choices(6)
    reopened.doc.apply_update(a.doc.encode_update())
    reopened.check([IRIS], 1)


def equal_colors() raises:
    var a = Choices(1)
    var b = Choices(2)
    var x = a.paint(TEAL)
    var y = b.paint(TEAL)
    var review = a.versions()
    a.doc.apply_update(y)
    a.check([TEAL], 2)
    # A review of only the first teal must leave the other teal alive,
    # even when it arrived between opening the review and committing it.
    var partial = a.replace(review, IRIS)
    a.check([TEAL, IRIS], 2)
    b.doc.apply_update(partial)
    b.doc.apply_update(x)
    b.check([TEAL, IRIS], 2)
    a.doc.apply_update(b.paint(CORAL))
    a.check([CORAL], 1)


def check_restored(peer: Choices, originals: List[String], remote: String) raises:
    # Characterize a hazard, not the desired product behavior.
    peer.check([TEAL, IRIS, CORAL], 3)
    for key in originals:
        if not peer.doc.map_has(key):
            raise Error("Expected undo to restore the original version keys")
    if not peer.doc.map_has(remote) or peer.doc.map_get(remote).number != CORAL:
        raise Error("Remote coral was lost")


def resolution_undo(saw_resolution: Bool) raises:
    var first = Choices(1)
    var second = Choices(2)
    _ = first.paint(TEAL)
    first.doc.apply_update(second.paint(IRIS))
    var seed = first.doc.encode_update()

    # The resolver's only local transaction is the choice of teal.
    var resolver = Choices(3)
    var painter = Choices(4)
    resolver.doc.apply_update(seed)
    painter.doc.apply_update(seed)
    var originals = resolver.versions()
    var keep = resolver.replace(originals, TEAL)
    if saw_resolution:
        painter.doc.apply_update(keep)
    var coral = painter.paint(CORAL)
    var versions = painter.versions()
    var remote = versions[0]
    painter.doc.apply_update(keep)
    resolver.doc.apply_update(coral)

    var late = Choices(5)
    late.doc.apply_update(resolver.doc.encode_update())
    if saw_resolution:
        late.check([CORAL], 1)
        resolver.check([CORAL], 1)
        painter.check([CORAL], 1)
    else:
        late.check([TEAL, CORAL], 2)
        resolver.check([TEAL, CORAL], 2)
        painter.check([TEAL, CORAL], 2)

    var clock = resolver.doc.encode_state_vector()
    undo(resolver.doc)
    var change = resolver.doc.encode_diff(clock)
    late.doc.apply_update(change)
    late.doc.apply_update(coral)
    late.doc.apply_update(keep)
    painter.doc.apply_update(change)
    var reopened = Choices(6)
    reopened.doc.apply_update(resolver.doc.encode_update())
    check_restored(resolver, originals, remote)
    check_restored(painter, originals, remote)
    check_restored(late, originals, remote)
    check_restored(reopened, originals, remote)
    print("Undo restored both original keys alongside coral, painter saw resolution", saw_resolution)


def growth() raises:
    var one = Replica(1)
    var many = Choices(1)
    print("paints single_full choices_full single_reload choices_reload single_diff choices_diff")
    for n in range(1, 101):
        var v1 = one.state_vector()
        var v2 = many.doc.encode_state_vector()
        var rgb = TEAL if n % 2 else IRIS
        one.paint(LEFT_WING, rgb)
        _ = many.paint(rgb)
        if n == 1 or n == 10 or n == 50 or n == 100:
            var first = one.update()
            var second = many.doc.encode_update()
            var single = Replica(2)
            single.receive(first)
            var choices = Choices(2)
            choices.doc.apply_update(second)
            choices.check([rgb], 1)
            if single.color(LEFT_WING) != rgb:
                raise Error("Wrong reloaded color")
            print(n, len(first), len(second), len(single.update()),
                  len(choices.doc.encode_update()), len(one.diff(v1)),
                  len(many.doc.encode_diff(v2)))


def main() raises:
    conflict()
    equal_colors()
    resolution_undo(False)
    resolution_undo(True)
    growth()
    print("Alternatives checks passed")
