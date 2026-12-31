"""Process roles run only inside mailbox.sh's disposable directory."""

from std.os import mkdir
from std.os.path import exists
from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true, assert_raises
from std.time import sleep
from ymo.binary import bytes_equal
from ymo.journal import Journal, Request
from mailbox import Mailbox, create_room, _BINDING
from peers import MAX_FRAME
from replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB


comptime BASE = "<svg/>"
comptime BOTH = "both"
comptime RACE = "race"
comptime INIT = "init"
comptime VERIFY = "verify"
comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD


def _barrier(path: String, id: Int) raises:
    mkdir(String(path, id))
    var other = String(path, 3 - id)
    for _ in range(1000):
        if exists(other):
            return
        sleep(0.01)
    raise Error("Timed out waiting for the other writer")


@no_inline
def _writer(path: String, id: Int) raises:
    var box = Mailbox(path, BASE, 1 if path == RACE else id)
    var replica = Replica(10 * id)
    box.restore_own(replica)
    assert_false(box.poll(replica))
    replica.paint(LEFT_WING if id == 1 else RIGHT_WING, TEAL if id == 1 else IRIS)
    _barrier(path + "/opened", id)
    if path == RACE:
        try:
            box.publish(replica)
        except:
            assert_equal(box.published, 0)
            with assert_raises():
                box.publish(replica)
            return
        # A second success would fail this exclusive directory creation.
        mkdir(path + "/won")
        return
    box.publish(replica)
    _barrier(path + "/sent", id)
    assert_true(box.poll(replica))
    assert_false(box.poll(replica))
    assert_equal(replica.color(LEFT_WING), TEAL)
    assert_equal(replica.color(RIGHT_WING), IRIS)


@no_inline
def _verify() raises:
    var winner = Mailbox(RACE, BASE, 1)
    assert_true(exists(RACE + "/won"))
    assert_equal(winner.published, 1)
    var a = Mailbox(BOTH, BASE, 1)
    var b = Mailbox(BOTH, BASE, 2)
    var stale = Mailbox(BOTH, BASE, 1)
    var left = Replica(31)
    var right = Replica(32)
    var old = Replica(33)
    assert_equal(a.received, 0)
    with assert_raises():
        a.publish(left)
    a.restore_own(left)
    b.restore_own(right)
    stale.restore_own(old)
    with assert_raises():
        a.restore_own(left)
    # The last poll was private until each writer explicitly republishes.
    assert_equal(left.color(RIGHT_WING), DEFAULT_RGB)
    assert_equal(right.color(LEFT_WING), DEFAULT_RGB)
    assert_false(left.undo())
    assert_true(a.poll(left))
    a.publish(left)
    a.publish(left)
    with assert_raises():
        stale.publish(old)
    assert_equal(stale.published, 1)
    assert_true(b.poll(right))
    assert_equal(b.received, 3)
    assert_equal(right.version(LEFT_WING), "10/0")
    assert_equal(right.version(RIGHT_WING), "20/0")
    a.publish(left)
    assert_true(b.poll(right))
    assert_equal(b.received, 4)
    assert_false(b.poll(right))
    var same = Mailbox(BOTH, BASE, 1)
    var restart = Replica(34)
    same.restore_own(restart)
    assert_equal(restart.version(RIGHT_WING), "20/0")
    var inspect = Mailbox(BOTH, BASE, 1, read_only=True)
    var snapshot = Replica(35)
    inspect.restore_own(snapshot)
    assert_equal(snapshot.version(RIGHT_WING), "20/0")
    with assert_raises():
        inspect.publish(snapshot)
    assert_equal(inspect.published, 4)
    restart.paint(LEFT_WING, IRIS)
    same.publish(restart)
    assert_true(b.poll(right))
    assert_equal(right.version(LEFT_WING), "34/0")

    # Insert deliberately misrouted and oversized records into a test room.
    # Neither should advance the peer cursor or touch its replica.
    var reader = Mailbox(RACE, BASE, 2)
    var db = Journal(reader._inbox, expected=reader._other)
    var before = right.update()
    var other_room = a._route.send(left)
    _ = db._append(Request(1, 1, 2, "cross"), 1, other_room, _BINDING)
    with assert_raises():
        _ = reader.poll(right)
    other_room.resize(MAX_FRAME + 1, 0)
    _ = db._append(Request(1, 1, 3, "oversize"), 2, other_room, _BINDING)
    with assert_raises():
        _ = reader.poll(right)
    assert_equal(reader.received, 0)
    assert_true(bytes_equal(before, right.update()))


def main() raises:
    var args = argv()
    var role = args[1]
    if role == INIT:
        create_room(BOTH, BASE)
        create_room(RACE, BASE)
        with assert_raises():
            create_room(BOTH, BASE)
        with assert_raises():
            _ = Mailbox(BOTH, BASE, 3)
        with assert_raises():
            _ = Mailbox(BOTH, "<other/>", 1)
    elif role == BOTH or role == RACE:
        _writer(role, Int(args[2]))
    elif role == VERIFY:
        _verify()
    else:
        raise Error("Unknown test phase")
