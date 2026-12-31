"""Real V1 updates for the local sparse register exchange with Yjs."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from register import Register

comptime EXPORT = "export"
comptime RESUME = "resume"
comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D
comptime GOLD = 0xE69D23


def _save(peer: Register, path: String) raises:
    var packet = peer.update()
    with open(path, "w") as f:
        f.write_bytes(packet[:])


def _load(mut peer: Register, path: String) raises:
    with open(path, "r") as f:
        var packet = f.read_bytes()
        peer.receive(packet)
        peer.receive(packet)


def _export() raises:
    var a = Register(1)
    var b = Register(2)
    a.paint(TEAL)
    a.paint(TEAL)
    b.paint(IRIS)
    _save(a, "a.bin")
    _save(b, "b.bin")
    a.receive(b.update())
    assert_true(a.visible() == ["1/2", "2/1"])
    _save(a, "merged.bin")
    assert_true(a.undo())
    assert_true(a.visible() == ["1/1", "2/1"])
    _save(a, "withdrawn.bin")


def _resume() raises:
    var c = Register(3)
    # Only the JS record supplies knowledge of writers 1 and 2.
    _load(c, "js.bin")
    assert_true(c.visible() == ["4/1"])
    assert_equal(c.color("4/1"), CORAL)
    assert_false(c.undo())
    c.paint(GOLD)
    _load(c, "withdrawn.bin")
    _load(c, "merged.bin")
    assert_true(c.visible() == ["3/1"])
    _save(c, "paint.bin")
    assert_true(c.undo())
    assert_false(c.undo())
    assert_true(c.visible() == ["4/1"])
    assert_equal(c.color("4/1"), CORAL)
    _save(c, "restored.bin")


def main() raises:
    var args = argv()
    if len(args) == 2 and args[1] == EXPORT:
        _export()
    elif len(args) == 2 and args[1] == RESUME:
        _resume()
    else:
        raise Error("Expected export or resume")
