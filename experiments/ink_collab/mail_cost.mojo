"""Real local Ink Live peers. Run only under mail_cost.sh in a new directory."""

from std.sys import argv
from std.time import perf_counter_ns, sleep
from std.testing import assert_equal, assert_true
from ymo.binary import bytes_equal
from live import Live, SHARE
from mailbox import create_room
from replica import LEFT_WING, RIGHT_WING
from workspace import A_LEFT, A_RIGHT

comptime ROOM = "room"


@no_inline
def _press(mut app: Live, action: Int) raises:
    var request = app.w.a.pending
    var generation = app.generation
    var pins = app.w.pins.revision
    var offers = app.last.revision
    app.dispatch(action, request, generation, pins, offers)


@no_inline
def _poll(mut app: Live, unseen: Bool) raises -> Int:
    var start = Int(perf_counter_ns())
    var changed = app.poll()
    var elapsed = Int(perf_counter_ns()) - start
    assert_equal(changed, unseen)
    return elapsed


@no_inline
def _probe(mut receiver: Live, sender: Live) raises:
    var head = sender.sent()
    var before = receiver.seen()
    var first = _poll(receiver, head != before)
    var saved = receiver._local._seq
    var duplicate = _poll(receiver, False)
    assert_equal(receiver.seen(), head)
    for wing in [LEFT_WING, RIGHT_WING]:
        assert_equal(receiver.w.a.replica.version(wing), sender.w.a.replica.version(wing))
        assert_equal(receiver.w.a.replica.color(wing), sender.w.a.replica.color(wing))
    var expected = receiver.w.a.replica.update()
    # A peer may coalesce deleted items differently. Compare the replica's
    # own bytes across idle polls and logical clocks across the two peers.
    assert_true(bytes_equal(receiver.w.a.replica.state_vector(), sender.w.a.replica.state_vector()))
    print("updates", head, len(sender.w.a.replica.update()), len(expected))
    print("poll", head, before, first, duplicate, saved)
    for _ in range(128):
        print("idle", head, _poll(receiver, False))
    for _ in range(12):
        sleep(0.15)
        print("paced", head, _poll(receiver, False))
    assert_equal(receiver.seen(), head)
    assert_equal(receiver._local._seq, saved)
    assert_true(bytes_equal(expected, receiver.w.a.replica.update()))


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Expected the SVG fixture path from mail_cost.sh")
    var svg: String
    with open(args[1], "r") as f:
        svg = f.read()
    create_room(ROOM, svg)
    var sender = Live(ROOM, svg, 1)
    var receiver = Live(ROOM, svg, 2)
    _press(receiver, SHARE)
    _probe(receiver, sender)
    _press(sender, SHARE)
    _probe(receiver, sender)
    # Each burst is delivered by a single poll, including any skipped IDs.
    for head in [16, 64, 128, 256, 512]:
        while sender.sent() < head:
            var next = sender.sent() + 1
            var action = A_LEFT if next % 2 == 0 else A_RIGHT
            var start = Int(perf_counter_ns())
            _press(sender, action)
            var elapsed = Int(perf_counter_ns()) - start
            assert_equal(sender.sent(), next)
            print("send", next, elapsed)
        _probe(receiver, sender)
