"""One wing. Immutable paints, sparse observed maxima and permanent withdrawals."""

from std.collections import Dict, List
from std.testing import assert_equal, assert_false, assert_true
from ymo.any import any_int, any_string
from ymo.doc import Doc

comptime _DROP = "withdraw/"
comptime _TEAL = 0x168A88
comptime _IRIS = 0x8657CD
comptime _CORAL = 0xEF645D


def _include(mut maxima: Dict[Int, Int], key: String) raises:
    var parts = key.split("/")
    var actor = Int(String(parts[0]))
    var index = Int(String(parts[1]))
    if index > maxima.get(actor, 0):
        maxima[actor] = index


struct Register(Movable):
    var _doc: Doc
    var _actor: Int
    var _count: Int

    def __init__(out self, actor: Int) raises:
        self._doc = Doc(actor, "ink.paint", "map")
        self._actor = actor
        self._count = 0

    def receive(mut self, packet: List[UInt8]) raises:
        self._doc.apply_update(packet)

    def update(self) raises -> List[UInt8]:
        return self._doc.encode_update()

    def vector(self) raises -> List[UInt8]:
        return self._doc.encode_state_vector()

    def diff(self, vector: List[UInt8]) raises -> List[UInt8]:
        return self._doc.encode_diff(vector)

    def color(self, id: String) raises -> Int:
        if id.startswith(_DROP) or not self._doc.map_has(id):
            raise Error("Unknown paint")
        var data = self._doc.map_get(id).text
        return Int(String(data.split(" ")[0]))

    def _inherit(self, mut maxima: Dict[Int, Int], key: String) raises:
        var data = self._doc.map_get(key).text
        var parts = data.split(" ")
        for i in range(1, len(parts)):
            _include(maxima, String(parts[i]))

    def paint(mut self, rgb: Int) raises:
        if not 0 <= rgb <= 0xFFFFFF:
            raise Error("Expected packed RGB")
        var past = Dict[Int, Int]()
        for key in self._doc.map_keys():
            if not key.startswith(_DROP):
                # Even a withdrawn record tells us what its writer saw.
                # A foreign dependency may have no local packet yet.
                _include(past, key)
                self._inherit(past, key)
        if past.get(self._actor, 0) != self._count:
            raise Error("This writer ID has already been used")
        var data = String(rgb)
        for actor in past.keys():
            data += String(" ", actor, "/", past[actor])
        var id = String(self._actor, "/", self._count + 1)
        self._doc.map_set(id, any_string(data))
        self._count += 1

    def undo(mut self) raises -> Bool:
        # A covered local paint is still eligible. Its withdrawal can
        # matter later if another writer also retracts a covering paint.
        for offset in range(self._count):
            var key = String(_DROP, self._actor, "/", self._count - offset)
            if not self._doc.map_has(key):
                self._doc.map_set(key, any_int(1))
                return True
        return False

    def visible(self) raises -> List[String]:
        var live = Dict[Int, Int]()
        var covered = Dict[Int, Int]()
        for key in self._doc.map_keys():
            if not key.startswith(_DROP) and not self._doc.map_has(String(_DROP, key)):
                _include(live, key)
                self._inherit(covered, key)
        # A writer sees its own prefix, so at most one of its IDs survives.
        var result = List[String]()
        for actor in live.keys():
            if live[actor] > covered.get(actor, 0):
                var id = String(actor, "/", live[actor])
                var pos = len(result)
                while pos > 0 and result[pos - 1] > id:
                    pos -= 1
                result.insert(pos, id)
        return result^


def _check(r: Register, ids: List[String]) raises:
    assert_equal(r.visible(), ids)
    var late = Register(99)
    late.receive(r.update())
    assert_equal(late.visible(), ids)
    for id in ids:
        assert_equal(late.color(id), r.color(id))
    assert_false(late.undo())


def _repeated() raises:
    var a = Register(1)
    a.paint(_TEAL)
    a.paint(_TEAL)
    _check(a, ["1/2"])
    assert_true(a.undo())
    _check(a, ["1/1"])
    a.paint(_IRIS)
    _check(a, ["1/3"])
    assert_true(a.undo())
    _check(a, ["1/1"])
    assert_true(a.undo())
    assert_false(a.undo())
    _check(a, [])
    a.paint(_CORAL)
    _check(a, ["1/4"])
    assert_equal(a.color("1/2"), _TEAL)
    assert_equal(a.color("1/4"), _CORAL)


def _orders(packets: List[List[UInt8]]) raises:
    var count = 0
    for a in range(5):
        for b in range(5):
            if b == a:
                continue
            for c in range(5):
                if c == a or c == b:
                    continue
                for d in range(5):
                    if d == a or d == b or d == c:
                        continue
                    var reader = Register(8)
                    for i in [a, b, c, d, 10 - a - b - c - d]:
                        reader.receive(packets[i])
                        reader.receive(packets[i])
                    _check(reader, ["4/1"])
                    assert_equal(reader.color("4/1"), _CORAL)
                    count += 1
    assert_equal(count, 120)


def _overwrite(later: Bool) raises:
    var a = Register(1)
    var b = Register(2)
    a.paint(_TEAL)
    a.paint(_TEAL)
    b.paint(_IRIS)
    var r = Register(3)
    r.receive(a.update())
    r.receive(b.update())
    _check(r, ["1/2", "2/1"])
    var before = r.vector()
    r.paint(_TEAL)
    var keep = r.diff(before)
    var c = Register(4)
    if later:
        # No original packets. Only the resolution conveys their maxima.
        c.receive(keep)
        _check(c, ["3/1"])
    else:
        c.receive(a.update())
        c.receive(b.update())
    before = c.vector()
    c.paint(_CORAL)
    var overwrite = c.diff(before)
    before = r.vector()
    assert_true(r.undo())
    var drop = r.diff(before)
    _check(r, ["1/2", "2/1"])
    r.receive(overwrite)
    _check(r, ["4/1"])
    c.receive(keep)
    if later:
        _check(c, ["4/1"])
    else:
        _check(c, ["3/1", "4/1"])
    c.receive(drop)
    c.receive(a.update())
    c.receive(b.update())
    _check(c, ["4/1"])
    _orders([a.update(), b.update(), keep^, overwrite^, drop^])
    print("Later", later, "orders", 120, "merged bytes", len(r.update()))

    # Undo a hidden local paint, then withdraw the covering remote paint.
    a.receive(r.update())
    assert_true(a.undo())
    _check(a, ["4/1"])
    assert_true(c.undo())
    _check(c, ["1/2", "2/1"])
    c.receive(a.update())
    a.receive(c.update())
    _check(a, ["1/1", "2/1"])
    _check(c, ["1/1", "2/1"])


def _partial_chain() raises:
    var a = Register(1)
    for _ in range(12):
        a.paint(_TEAL)
    var b = Register(2)
    b.receive(a.update())
    var before = b.vector()
    b.paint(_IRIS)
    var c = Register(3)
    c.receive(b.diff(before))
    before = c.vector()
    c.paint(_CORAL)
    var paint = c.diff(before)
    before = c.vector()
    assert_true(c.undo())
    var d = Register(4)
    # The withdrawal needs the preceding operation from its own actor.
    # Once both arrive, even the withdrawn paint conveys A and B's past.
    d.receive(c.diff(before))
    d.receive(paint)
    _check(d, [])
    d.paint(_TEAL)
    d.receive(a.update())
    d.receive(b.update())
    _check(d, ["4/1"])
    var independent = Register(10)
    independent.paint(_IRIS)
    d.receive(independent.update())
    _check(d, ["10/1", "4/1"])
    assert_true(d.undo())
    _check(d, ["10/1", "2/1"])
    assert_equal(d.color("10/1"), d.color("2/1"))
    assert_true(b.undo())
    d.receive(b.update())
    _check(d, ["1/12", "10/1"])


def _writers() raises:
    var head = Register(1)
    head.paint(_TEAL)
    print("sequential_writers full last_diff")
    for actor in range(2, 51):
        var next = Register(actor)
        next.receive(head.update())
        var before = next.vector()
        next.paint(_TEAL)
        if actor == 10 or actor == 50:
            _check(next, [String(actor, "/1")])
            print(actor, len(next.update()), len(next.diff(before)))
        head = next^


def _growth() raises:
    var a = Register(1)
    print("paints full last_diff after_withdrawals")
    for n in range(1, 101):
        var before = a.vector()
        a.paint(_TEAL)
        if n == 1 or n == 10 or n == 50 or n == 100:
            var snapshot = a.update()
            var diff = a.diff(before)
            _check(a, [String("1/", n)])
            var history = Register(1)
            for _ in range(n):
                history.paint(_TEAL)
            for _ in range(n):
                assert_true(history.undo())
            _check(history, [])
            print(n, len(snapshot), len(diff), len(history.update()))


def main() raises:
    _repeated()
    _overwrite(False)
    _overwrite(True)
    _partial_chain()
    _growth()
    _writers()
    print("PASS sparse paint register and local withdrawal")
