"""Two trusted scratchpad hosts with independent journals and a bounded script."""

from std.ffi import external_call
from std.sys import argv
from std.testing import assert_equal, assert_true, assert_raises
from local_channel import Channel, TRUNCATED
from ymo.any import any_int, any_string
from ymo.binary import bytes_equal
from ymo.doc import (
    delete_edit, insert_any_edit, transact, snapshot, encode_snapshot,
    decode_snapshot, equal_snapshots,
)
from ymo.journal import Journal, Request
from model import Scratchpad, STREAM, PEER, SCRIPT, ROOT, KIND, STALE, APPLIED
from proposer import PHRASE
from panel import SET_SEVEN, PROPOSE, ACCEPT

comptime SERVER = "server"
comptime CLIENT = "client"
comptime INIT = "init"
comptime EDIT = "edit"
comptime JOIN = "join"
comptime LOST = "lost"
comptime APPROVE = "approve"
comptime VERIFY = "verify"
comptime FIRST_WRITER = 4
comptime MERGED = "[9,2,7,4,5]"
comptime FINAL = '[9,2,7,4,5,"sum of square"]'


def offline(mut app: Scratchpad, server: Bool) raises:
    assert_equal(app.revision, 1)
    if server:
        app.dispatch(SET_SEVEN)
        assert_equal(app.left.to_json(), "[1,2,7,4,5]")
    else:
        # The second host owns a different cell and a distinct Yjs client ID.
        app._commit(
            Request(STREAM, FIRST_WRITER, 1, "replace:0:9"),
            [delete_edit(0, 1), insert_any_edit(0, any_int(9))],
        )
        assert_equal(app.left.to_json(), "[9,2,3,4,5]")
    assert_equal(app.revision, 2)


def accept_cell(db: Journal, server: Bool, packet: List[UInt8]) raises:
    # Reconstruct the only permitted peer operation from the shared seed.
    # Never grant the socket a general mutation or approval capability.
    var writer = FIRST_WRITER if server else PEER
    var index = 0 if server else 2
    var value = 9 if server else 7
    var seed = db.restore(STREAM, writer, ROOT, KIND, 1)
    var expected = transact(seed, [
        delete_edit(index, 1), insert_any_edit(index, any_int(value)),
    ])
    if not bytes_equal(expected, packet):
        raise Error("unexpected peer operation")
    var req = Request(STREAM, writer, 1, String("replace:", index, ":", value))
    assert_equal(db.receive(req, 2, ROOT, KIND, packet), 3)


def join(mut app: Scratchpad, db: Journal, channel: Channel, lost: Bool) raises:
    var before = app.revision
    assert_true(before == 2 or before == 3)
    app.dispatch(PROPOSE)
    assert_true(app.pending)
    var old = app.suggestion
    var delayed = app.reducer.result()
    var local = db.read(2, STREAM)
    # Sending our own operation back must fail before any durable write.
    with assert_raises():
        accept_cell(db, channel.server, local)
    assert_equal(db.head(), before)
    var incoming = channel.exchange(local)
    accept_cell(db, channel.server, incoming)
    if before == 2:
        if channel.server:
            # Approval races the refresh. The write-time guard must still win.
            assert_equal(app.decide(old, True), STALE)
        else:
            assert_true(app.follow_once())
            assert_equal(app.diagnostic, STALE)
            assert_equal(app.decide(old, True), STALE)
        assert_true(not app.pending and not app.complete(delayed))
    else:
        # A replay of the same receipt must not invalidate a new review.
        assert_true(not app.follow_once() and app.pending)
    assert_equal(app.revision, 3)
    assert_equal(app.left.to_json(), MERGED)
    assert_equal(app.metrics, ["27", "5.4", "35", "9"])
    assert_equal(app.extra, "")
    assert_equal(db.head(), 3)
    if lost:
        # The other process exited inside receive, before acknowledging.
        var ack = List[UInt8]()
        assert_equal(channel.read(ack), TRUNCATED)


def approve(mut app: Scratchpad, db: Journal, channel: Channel) raises:
    if channel.server:
        if app.revision == 3:
            app.dispatch(PROPOSE)
            app.dispatch(ACCEPT)
            assert_equal(app.diagnostic, APPLIED)
        assert_equal(app.revision, 4)
        channel.send(db.read(4, STREAM))
    else:
        var packet = List[UInt8]()
        var n = channel.read(packet)
        if n <= 0:
            raise Error("missing approved update")
        packet.resize(n, 0)
        var merged = db.restore(STREAM, SCRIPT, ROOT, KIND, 3)
        var expected = transact(merged, [insert_any_edit(5, any_string(PHRASE))])
        if not bytes_equal(packet, expected):
            raise Error("unexpected expression update")
        var req = Request(STREAM, SCRIPT, 1, "approved expression")
        assert_equal(db.receive(req, 3, ROOT, KIND, packet), 4)
        _ = app.refresh()
    assert_equal(app.left.to_json(), FINAL)
    assert_equal(app.extra, "175")
    assert_equal(db.head(), 4)


def connected(mut app: Scratchpad, db: Journal, phase: String, server: Bool) raises:
    var listener = external_call["local_start", Int32](Int32(server))
    if server and listener < 0:
        raise Error("cannot bind private socket")
    var channel = Channel(listener)
    if server:
        _ = external_call["close", Int32](listener)
    var seed = db.read(1, STREAM)
    assert_true(bytes_equal(seed, channel.exchange(seed)))
    if phase == JOIN or phase == LOST:
        join(app, db, channel, phase == LOST)
        if phase == LOST:
            return
    elif phase == APPROVE:
        approve(app, db, channel)
    elif phase == VERIFY:
        assert_equal(app.revision, 4)
        assert_equal(app.left.to_json(), FINAL)
        assert_equal(app.extra, "175")
    elif phase == INIT:
        assert_equal(app.revision, 1)
    else:
        raise Error("unknown phase")
    var state = snapshot(app.left)
    var other = channel.exchange(encode_snapshot(state))
    assert_true(equal_snapshots(state, decode_snapshot(other)))
    assert_true(bytes_equal(app.left.encode_update(), channel.exchange(app.left.encode_update())))


def main() raises:
    var args = argv()
    if len(args) != 3 or (args[1] != SERVER and args[1] != CLIENT):
        raise Error("expected role and phase")
    var app = Scratchpad(args[1] + ".db")
    var db = Journal(app.path, expected=app.workspace)
    if args[2] == EDIT:
        offline(app, args[1] == SERVER)
    else:
        connected(app, db, args[2], args[1] == SERVER)
    db.audit()
    assert_equal(app.left.to_json(), app.right.to_json())
    print(args[1], args[2], db.head(), app.left.to_json(), app.extra)
