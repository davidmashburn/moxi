"""Process roles for peers.sh. All files are private to the trial."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_raises, assert_true
from ymo.binary import bytes_equal
from peers import MAX_FRAME, Pair
from replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB


comptime DOCUMENT = 8
comptime SESSION = 42
comptime EPOCH = 3
comptime ALICE = 1
comptime BOB = 2
comptime REPLACEMENT = 3
comptime TEAL = 0x168A88
comptime CORAL = 0xEF645D
comptime IRIS = 0x8657CD
comptime OFFLINE_A = "offline-a"
comptime OFFLINE_B = "offline-b"
comptime RESTART_A = "restart-a"
comptime RESTART_B = "restart-b"


def _save(path: String, data: List[UInt8]) raises:
    with open(path, "w") as f:
        f.write_bytes(data[:])


def _load(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes(MAX_FRAME + 1)


def _admission(mut replica: Replica, pair: Pair, frame: List[UInt8]) raises:
    var original = replica.update()
    var changed = pair
    changed.document += 1
    with assert_raises():
        changed.deliver(replica, ALICE, frame)
    changed = pair
    changed.session += 1
    with assert_raises():
        changed.deliver(replica, ALICE, frame)
    changed = pair
    changed.epoch += 1
    with assert_raises():
        changed.deliver(replica, ALICE, frame)
    changed.peer = REPLACEMENT
    with assert_raises():
        changed.deliver(replica, ALICE, frame)
    # A frame copied into a current member's mailbox still names Alice.
    changed.epoch = EPOCH
    with assert_raises():
        changed.deliver(replica, REPLACEMENT, frame)
    changed = pair
    changed.member = REPLACEMENT
    with assert_raises():
        changed.deliver(replica, ALICE, frame)
    var damaged = frame.copy()
    damaged[0] ^= 1
    with assert_raises():
        pair.deliver(replica, ALICE, damaged)
    damaged = frame.copy()
    _ = damaged.pop()
    with assert_raises():
        pair.deliver(replica, ALICE, damaged)
    damaged = frame.copy()
    damaged.append(0)
    with assert_raises():
        pair.deliver(replica, ALICE, damaged)
    damaged.resize(MAX_FRAME + 1, 0)
    with assert_raises():
        pair.deliver(replica, ALICE, damaged)
    assert_true(bytes_equal(original, replica.update()))


def _both(replica: Replica) raises:
    assert_equal(replica.color(LEFT_WING), CORAL)
    assert_equal(replica.color(RIGHT_WING), IRIS)
    assert_equal(replica.version(LEFT_WING), "33/0")
    assert_equal(replica.version(RIGHT_WING), "22/0")


def main() raises:
    var role = argv()[1]
    var a = Pair(DOCUMENT, SESSION, EPOCH, ALICE, BOB)
    var b = Pair(DOCUMENT, SESSION, EPOCH, BOB, ALICE)
    if role == OFFLINE_A:
        var alice = Replica(11)
        alice.paint(LEFT_WING, TEAL)
        _save("alice/local", alice.update())
        _save("alice/first", a.send(alice))
    elif role == OFFLINE_B:
        var bob = Replica(22)
        bob.paint(RIGHT_WING, IRIS)
        _save("bob/local", bob.update())
        _save("bob/first", b.send(bob))
    elif role == RESTART_A:
        var alice = Replica(33)
        alice.receive(_load("alice/local"))
        assert_equal(alice.color(LEFT_WING), TEAL)
        assert_equal(alice.color(RIGHT_WING), DEFAULT_RGB)
        assert_false(alice.undo())
        alice.paint(LEFT_WING, CORAL)
        a.deliver(alice, BOB, _load("bob/first"))
        _both(alice)
        _save("alice/second", a.send(alice))
    elif role == RESTART_B:
        var bob = Replica(44)
        bob.receive(_load("bob/local"))
        var delayed = _load("alice/first")
        _admission(bob, b, delayed)
        b.deliver(bob, ALICE, delayed)
        assert_equal(bob.color(LEFT_WING), TEAL)
        var latest = _load("alice/second")
        b.deliver(bob, ALICE, latest)
        _both(bob)
        var merged = bob.update()
        b.deliver(bob, ALICE, latest)
        b.deliver(bob, ALICE, delayed)
        _both(bob)
        assert_true(bytes_equal(merged, bob.update()))
        assert_false(bob.undo())
        print("PASS Ink peers: restart, routing, framing, merge and delayed duplicates")
    else:
        raise Error("Unknown peer role")
