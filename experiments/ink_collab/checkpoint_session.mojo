"""Write a verified, independent Ink session under a fresh output directory."""

from std.os import mkdir
from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true, assert_raises
from std.time import perf_counter_ns
from ymo.binary import bytes_equal
from ymo.journal import Journal
from persistence import Persistence, _snapshot
from journal_growth import _verify
from replica import LEFT_WING
from session import DENIED, NO_REQUEST
from workspace import (
    Workspace, LINK, A_LEFT, B_LEFT, A_RIGHT, B_RIGHT, SUGGEST, RESTORE_LEFT, TEAL, IRIS,
)


comptime _SESSION = "/session"
comptime _SEED = "seed"
comptime _BENCH = "bench"
comptime _COPY = "copy"


@no_inline
def _current(store: Persistence) raises:
    var db = Journal(store._path + "/ink.db", expected=store._identity, read_only=True)
    if db.head() != store._seq or db.prefix(store._seq) != store._prefix:
        raise Error("Source revision changed. Copy again to a new directory.")


@no_inline
def checkpoint_session(path: String, output: String, base: String) raises:
    """Require trusted, separate paths and exclusive use of the new directory."""
    if not output or "\0" in output:
        raise Error("Invalid output directory")
    var source = Persistence(path, base)
    var app = source.restore(existing_only=True)
    # Even a never-edited session needs an explicit first row in the new log.
    if source._seq == 0:
        app.generation += 1
    mkdir(output)
    var target = Persistence(output + _SESSION, base)
    _ = target.restore()
    target.save(app)
    var check = Persistence(output + _SESSION, base)
    var restored = check.restore(existing_only=True)
    if (check._seq != 1 or check._identity == source._identity
            or check._identity != target._identity
            or restored.generation != app.generation + 1):
        raise Error("Invalid session copy")
    # Normalize only the deliberate invalidation of previously displayed controls.
    restored.generation = app.generation
    if not bytes_equal(_snapshot(restored), _snapshot(app)):
        raise Error("Session state differs after reopening")
    var receipt = String("source ", source._identity, " revision ", source._seq,
                         " prefix ", source._prefix, " copy ", check._identity)
    with open(output + "/revision.txt", "w") as file:
        file.write(receipt)
    with open(output + "/revision.txt", "r") as file:
        if file.read() != receipt:
            raise Error("Incomplete checkpoint receipt")
    _current(source)
    # An interrupted copy may already contain a valid empty database.
    # Only a verified copy gets this final marker.
    mkdir(output + "/COMPLETE")
    print(receipt)
    print("Verified", output + _SESSION)


@no_inline
def _press(mut app: Workspace, action: Int) raises:
    var generation = app.generation
    var pending = app.a.pending
    app.dispatch(action, pending, generation)


@no_inline
def _seed(base: String) raises:
    # The test wrapper runs this in a private, empty working directory.
    mkdir("cases")
    var original = Persistence("cases/offline", base)
    var app = original.restore()
    checkpoint_session("cases/offline", "cases/blank", base)
    _press(app, A_LEFT)
    _press(app, B_LEFT)
    _press(app, SUGGEST)
    var old = app.a.pending
    assert_true(old > 0)
    original.save(app)
    checkpoint_session("cases/offline", "cases/branch", base)
    with assert_raises():
        checkpoint_session("cases/offline", "cases/branch", base)
    var fork = Persistence("cases/branch/session", base)
    var offline = fork.restore(existing_only=True)
    assert_false(offline.connected)
    assert_equal(offline.a.replica.color(LEFT_WING), TEAL)
    assert_equal(offline.b.replica.color(LEFT_WING), IRIS)
    assert_equal(offline.a.pending, NO_REQUEST)
    assert_false(offline.a.undo())
    _press(offline, SUGGEST)
    assert_true(offline.a.pending > old)
    assert_equal(offline.a.accept(old, True), DENIED)
    _press(offline, LINK)
    assert_true(offline.left.available)
    fork.save(offline)
    checkpoint_session("cases/branch/session", "cases/merged", base)
    var branch = Persistence("cases/merged/session", base)
    var merged = branch.restore(existing_only=True)
    assert_true(merged.choosing() and merged.left.by_a)
    assert_equal(merged.left.rgb, TEAL)
    var old_reader = Persistence("cases/merged/session", base)
    _ = old_reader.restore(existing_only=True)
    _press(merged, RESTORE_LEFT)
    branch.save(merged)
    var reader = Persistence("cases/merged/session", base)
    var latest = reader.restore(existing_only=True)
    assert_false(latest.choosing())
    assert_equal(latest.b.replica.color(LEFT_WING), TEAL)
    _current(original)
    with assert_raises():
        _current(old_reader)

    var long_log = Persistence("cases/long", base)
    var pair = long_log.restore()
    _press(pair, LINK)
    long_log.save(pair)
    var steps = [A_LEFT, B_RIGHT, A_RIGHT, B_LEFT]
    for i in range(512):
        _press(pair, steps[i % 4])
        long_log.save(pair)


@no_inline
def _bench(path: String, base: String) raises:
    var store = Persistence(path, base)
    var app = store.restore(existing_only=True)
    var steps = [A_LEFT, B_RIGHT, A_RIGHT, B_LEFT]
    for i in range(16):
        _press(app, steps[i % 4])
        var start = Int(perf_counter_ns())
        store.save(app)
        print("save_ns", Int(perf_counter_ns()) - start)
    var verify = Persistence(path, base)
    var resumed = verify.restore(existing_only=True)
    # A live writer can encode superseded items differently from a fresh reader.
    _verify(app, resumed)


def main() raises:
    var args = argv()
    var base: String
    with open(args[1], "r") as file:
        base = file.read()
    if len(args) == 5 and args[2] == _COPY:
        checkpoint_session(args[3], args[4], base)
    elif len(args) == 3 and args[2] == _SEED:
        _seed(base)
    elif len(args) == 3 and args[2] == _BENCH:
        _bench("cases/long", base)
        _bench("cases/checkpoint/session", base)
    else:
        raise Error("Use checkpoint_session.sh")
