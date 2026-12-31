"""Measure an opt-in Ink session in a fresh directory from journal_growth.sh."""

from std.sys import argv
from std.time import perf_counter_ns
from std.os.path import exists
from ymo.binary import bytes_equal
from ymo.journal import Journal
from persistence import Persistence, _snapshot
from workspace import Workspace, LINK, A_LEFT, B_RIGHT, A_RIGHT, B_LEFT
from replica import LEFT_WING, RIGHT_WING


@no_inline
def _verify(app: Workspace, resumed: Workspace) raises:
    if (not resumed.connected or resumed.choosing()
            or resumed.generation != app.generation + 1
            or resumed.a._next != app.a._next or resumed.b._next != app.b._next):
        raise Error("Resumed session metadata differs")
    for wing in [LEFT_WING, RIGHT_WING]:
        if (app.a.replica.version(wing) != resumed.a.replica.version(wing)
                or app.b.replica.version(wing) != resumed.b.replica.version(wing)
                or app.a.replica.color(wing) != resumed.a.replica.color(wing)
                or app.b.replica.color(wing) != resumed.b.replica.color(wing)):
            raise Error("Resumed wing differs")
    if (app.left.base != resumed.left.base or app.right.base != resumed.right.base
            or not bytes_equal(app.a.replica.state_vector(), resumed.a.replica.state_vector())
            or not bytes_equal(app.b.replica.state_vector(), resumed.b.replica.state_vector())):
        raise Error("Resumed version history differs")


@no_inline
def _probe(store: Persistence, app: Workspace) raises:
    var start = Int(perf_counter_ns())
    var encoded = _snapshot(app)
    var snapshot_ns = Int(perf_counter_ns()) - start
    if not bytes_equal(encoded, store._last):
        raise Error("Snapshot differs from verified save")
    var db = Journal(store._path + "/ink.db", expected=store._identity, read_only=True)
    start = Int(perf_counter_ns())
    var prefix = db.prefix(store._seq)
    var prefix_ns = Int(perf_counter_ns()) - start
    if prefix != store._prefix:
        raise Error("History changed")
    start = Int(perf_counter_ns())
    var reader = Persistence(store._path, store._base)
    var resumed = reader.restore(existing_only=True)
    var reopen_ns = Int(perf_counter_ns()) - start
    if reader._seq != store._seq:
        raise Error("Reopened at the wrong revision")
    _verify(app, resumed)
    print("probe", len(encoded), snapshot_ns, prefix_ns, reopen_ns)


def main() raises:
    var args = argv()
    var edits = Int(args[3])
    if edits < 16 or edits > 512 or exists(args[1]):
        raise Error("Use a new disposable session and 16 to 512 edits")
    var base: String
    with open(args[2], "r") as file:
        base = file.read()
    var store = Persistence(args[1], base)
    var app = store.restore()
    app.dispatch(LINK, 0, 0)
    store.save(app)
    var steps = [A_LEFT, B_RIGHT, A_RIGHT, B_LEFT]
    var times = List[Int]()
    for i in range(edits):
        var generation = app.generation
        app.dispatch(steps[i % len(steps)], 0, generation)
        var start = Int(perf_counter_ns())
        store.save(app)
        times.append(Int(perf_counter_ns()) - start)
        if store._seq != i + 2:
            raise Error("Expected one commit per edit")
    for i in range(len(times)):
        print("save", times[i])
    for _ in range(5):
        _probe(store, app)
