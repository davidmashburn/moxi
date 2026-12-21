"""Measure semantic input through frame construction, including durable writes."""

from std.sys import argv
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi.event import Event, SemanticActionEvent
from moxi.frame import FramePacket
from moxi.accessibility import ACTION_PRESS
from model import Scratchpad, APPLIED, STALE, CHECKPOINT_INTERVAL
from panel import Panel, SET_SEVEN, PROPOSE, ACCEPT, REOPEN, RESET
from ymo.journal import Journal


def report(label: String, mut values: List[Int]):
    for i in range(1, len(values)):
        var n = values[i]
        var j = i
        while j and values[j - 1] > n:
            values[j] = values[j - 1]
            j -= 1
        values[j] = n
    var count = len(values)
    print(label, "n", count, "us p50", values[(count - 1) // 2] // 1000,
          "p95", values[(count * 95 - 1) // 100] // 1000,
          "max", values[count - 1] // 1000)


# Keep the timed path out of the schedule loop so the optimizer need only
# compile one copy, even when the seven actions are known at compile time.
@no_inline
def measure(
    mut app: Scratchpad, mut panel: Panel, mut packet: FramePacket, expected: Int,
) raises -> Int:
    var event = Event(SemanticActionEvent(expected, ACTION_PRESS))
    var start = Int(perf_counter_ns())
    var action = panel.dispatch(event, packet.semantics)
    app.dispatch_visible(action, packet.semantics)
    packet = panel.frame(app.state())
    var elapsed = Int(perf_counter_ns()) - start
    assert_equal(action, expected)
    assert_true(packet.semantics.is_valid())
    return elapsed


def main() raises:
    var args = argv()
    var app = Scratchpad(args[1])
    var panel = Panel()
    var packet = panel.frame(app.state())
    var ui = List[Int]()
    var edits = List[Int]()
    var opens = List[Int]()
    var checkpoints = List[Int]()
    var schedule = [PROPOSE, SET_SEVEN, ACCEPT, PROPOSE, ACCEPT, REOPEN, RESET]
    # 32 cycles cross three checkpoints. Report successive windows separately.
    for _ in range(4):
        for step in range(8 * len(schedule)):
            var i = step % len(schedule)
            var action = schedule[i]
            var base = app.revision
            var elapsed = measure(app, panel, packet, action)
            if i == 2:
                assert_equal(app.diagnostic, STALE)
            if i == 4:
                assert_equal(app.diagnostic, APPLIED)
            if i == 4 or i == 5:
                assert_equal(app.extra, "95")
            if i == 6:
                assert_equal(app.left.to_json(), "[1,2,3,4,5]")
            if action == REOPEN:
                opens.append(elapsed)
            elif base == app.revision:
                ui.append(elapsed)
            elif app.revision % CHECKPOINT_INTERVAL == 0:
                assert_true("skipped" not in app.diagnostic)
                checkpoints.append(elapsed)
            else:
                edits.append(elapsed)
        assert_equal(len(ui), 24)
        assert_equal(len(opens), 8)
        print("through revision", app.revision)
        report("proposal or stale decision", ui)
        report("durable edit", edits)
        report("reopen", opens)
        ui.clear()
        edits.clear()
        opens.clear()
    assert_equal(len(checkpoints), 3)
    report("durable edit + checkpoint", checkpoints)
    var db = Journal(args[1])
    db.audit()
    assert_equal(db.head(), 97)
