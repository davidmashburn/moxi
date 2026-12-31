"""Can an artist withdraw a resolution without reviving overwritten fills?

Four writers each get one immutable paint slot. A fifth peer only observes.
This fixed-size encoding makes all delivery orders cheap to enumerate.
"""

from ymo.any import any_int
from ymo.doc import Doc, transact, map_set_edit
from ymo.binary import bytes_equal

comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D
comptime RGB_BITS = 24
comptime RGB_MASK = (1 << RGB_BITS) - 1
comptime COUNT = 4
comptime FIRST = 0
comptime SECOND = 1
comptime RESOLVER = 2
comptime PAINTER = 3
comptime READER = 4
comptime ORIGINALS = (1 << FIRST) | (1 << SECOND)
comptime CHOICE = 1 << RESOLVER
comptime NEW_PAINT = 1 << PAINTER
comptime SAW_ORIGINALS = 1
comptime SAW_CHOICE = 2
comptime SAW_NEITHER = 3
comptime ROOT = "ink.paint"
comptime PAINT = "fill/"
comptime WITHDRAW = "withdraw/"


struct History:
    var local: Int
    var doc: Doc

    def __init__(out self, local: Int) raises:
        self.local = local
        self.doc = Doc(local + 1, ROOT, "map")

    def receive(mut self, update: List[UInt8]) raises:
        self.doc.apply_update(update)

    def write(mut self, rgb: Int) raises -> List[UInt8]:
        var own = String(PAINT, self.local)
        if self.local >= COUNT or self.doc.map_has(own) or not 0 <= rgb <= RGB_MASK:
            raise Error("Expected one paint per writer")
        # Carry the complete observed past even if an ancestor packet is
        # delayed. Otherwise removing an intermediate resolution could
        # uncover old colors when that packet finally arrives.
        var past = 0
        for i in range(COUNT):
            var key = String(PAINT, i)
            if self.doc.map_has(key):
                past |= (1 << i) | (self.doc.map_get(key).number >> RGB_BITS)
        if past & (1 << self.local):
            raise Error("Writer slot was already used")
        return transact(self.doc, [map_set_edit(own, any_int((past << RGB_BITS) | rgb))])

    def withdraw(mut self) raises -> List[UInt8]:
        var key = String(WITHDRAW, self.local)
        if not self.doc.map_has(String(PAINT, self.local)) or self.doc.map_has(key):
            raise Error("No local paint to withdraw")
        return transact(self.doc, [map_set_edit(key, any_int(1))])

    def visible(self) raises -> Int:
        var paints = 0
        var covered = 0
        for i in range(COUNT):
            var key = String(PAINT, i)
            if self.doc.map_has(key) and not self.doc.map_has(String(WITHDRAW, i)):
                paints |= 1 << i
                covered |= self.doc.map_get(key).number >> RGB_BITS
        return paints & ~covered

    def check(self, expected: Int) raises:
        var actual = self.visible()
        if actual != expected:
            raise Error(String("Wrong visible versions ", actual, " expected ", expected))
        for i in range(COUNT):
            if actual & (1 << i):
                var rgb = self.doc.map_get(String(PAINT, i)).number & RGB_MASK
                if rgb != (CORAL if i == PAINTER else IRIS if i == SECOND else TEAL):
                    raise Error("Paint identity changed")


@no_inline
def permutations(messages: List[List[UInt8]], expected: Int) raises -> Int:
    var count = 0
    for a in range(5):
        for b in range(5):
            if b == a:
                continue
            for c in range(5):
                if c == b or c == a:
                    continue
                for d in range(5):
                    if d == c or d == b or d == a:
                        continue
                    var late = History(READER)
                    for index in [a, b, c, d, 10 - a - b - c - d]:
                        late.receive(messages[index])
                        late.receive(messages[index])
                    late.check(expected)
                    var fresh = History(READER + 1)
                    fresh.receive(late.doc.encode_update())
                    fresh.check(expected)
                    count += 1
    return count


@no_inline
def trial(seen: Int) raises:
    var expected = NEW_PAINT | ORIGINALS if seen == SAW_NEITHER else NEW_PAINT
    var first = History(FIRST)
    var second = History(SECOND)
    var resolver = History(RESOLVER)
    var painter = History(PAINTER)
    var a = first.write(TEAL)
    var b = second.write(IRIS)
    resolver.receive(a)
    resolver.receive(b)
    resolver.check(ORIGINALS)
    var keep = resolver.write(TEAL)
    resolver.check(CHOICE)
    # Only deliver the resolution when testing causal overwrite. It
    # names both original writes even without delivering their packets.
    if seen == SAW_CHOICE:
        painter.receive(keep)
        painter.check(CHOICE)
    elif seen == SAW_ORIGINALS:
        painter.receive(a)
        painter.receive(b)
    var later = painter.write(CORAL)
    # Withdraw offline before seeing coral. A local check of the current
    # winner alone would permit this undo in both histories.
    var drop = resolver.withdraw()
    resolver.check(ORIGINALS)
    resolver.receive(later)
    resolver.check(expected)
    painter.receive(keep)
    painter.receive(a)
    painter.receive(b)
    painter.check(NEW_PAINT if seen == SAW_CHOICE else NEW_PAINT | CHOICE)
    painter.receive(drop)
    painter.check(expected)
    var packets = List[List[UInt8]]()
    packets.append(a^)
    packets.append(b^)
    packets.append(keep^)
    packets.append(later^)
    packets.append(drop^)
    var total = permutations(packets, expected)
    if total != 120:
        raise Error("Incomplete delivery trial")
    print("Painter observation", seen, "orders", total,
          "merged bytes", len(resolver.doc.encode_update()))
    # After both retractions the original dispute must be visible. Delayed packets cannot undo withdrawals.
    var remove = painter.withdraw()
    resolver.receive(remove)
    resolver.check(ORIGINALS)
    var frozen = resolver.doc.encode_update()
    for packet in packets:
        resolver.receive(packet)
    if not bytes_equal(frozen, resolver.doc.encode_update()):
        raise Error("Redelivery changed history")
    resolver.check(ORIGINALS)


def main() raises:
    trial(SAW_ORIGINALS)
    trial(SAW_CHOICE)
    trial(SAW_NEITHER)
    print("PASS local withdrawal before receiving a concurrent or later overwrite")
