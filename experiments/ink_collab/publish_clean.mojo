"""Read every real outbox row, including superseded snapshots, before GC at receipt."""

from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from ymo.any import any_at
from ymo.binary import Reader, bytes_equal
from ymo.doc import decode_update
from ymo.journal import Journal
from ymo.lifecycle import new_client_id
from live import Live, SHARE, PAUSE, RECEIVE
from mailbox import create_room
from peers import Pair, _INK, _VERSION
from replica import Replica, LEFT_WING, RIGHT_WING, DEFAULT_RGB
from sync_trial import _same as _compare
from workspace import (
    A_LEFT, A_RIGHT, A_UNDO, SUGGEST, PREVIEW, PIN, CONFIRM, TEAL, IRIS, CORAL,
)

comptime DELETED = 1
comptime ANY_RGB = 8


@no_inline
def _same(a: Replica, b: Replica) raises:
    _compare(a, b)


@no_inline
def _payload(app: Live, frame: List[UInt8]) raises -> List[Int]:
    ref source = app.w.a.replica
    var route = app._mail._route
    var reader = Reader(frame)
    for value in [_INK, _VERSION, route.document, route.session, route.epoch,
                  app.member, 3 - app.member]:
        assert_equal(reader.read_varuint(), value)
    var size = reader.read_varuint()
    assert_equal(size, reader.remaining())
    var decoded = decode_update(reader.read_bytes(size))
    var full = decode_update(source.update())
    assert_equal(len(decoded.deletes), len(full.deletes))
    for i in range(len(full.deletes)):
        var actual = decoded.deletes[i]
        var expected = full.deletes[i]
        assert_equal(actual.client, expected.client)
        assert_equal(actual.clock, expected.clock)
        assert_equal(actual.length, expected.length)
    var colors = List[Int]()
    for item in decoded.blocks:
        if item.kind == DELETED:
            continue
        assert_equal(item.kind, ANY_RGB)
        for offset in range(item.length):
            var rgb = any_at(item.payload, offset).number
            colors.append(rgb)
            if app._mail.clean:
                var id = String(item.client, "/", item.clock + offset)
                var wing = LEFT_WING if id == source.version(LEFT_WING) else RIGHT_WING
                assert_equal(id, source.version(wing))
                assert_equal(rgb, source.color(wing))

    return colors^


@no_inline
def _audit(app: Live, frame: List[UInt8]) raises -> List[Int]:
    var colors = _payload(app, frame)
    ref source = app.w.a.replica
    var route = app._mail._route
    # One independent late reader for each row. Its randomly chosen ID
    # cannot collide with any writer, unlike the staged filter's own ID.
    var client = new_client_id()
    while client == source._doc.store.client_id or source._doc.store.state(client):
        client = new_client_id()
    var late = Replica(client)
    var reverse = Pair(route.document, route.session, route.epoch, route.peer, route.member)
    reverse.deliver(late, route.member, frame)
    _same(source, late)
    assert_false(late.undo())
    if app._mail.clean:
        var scratch = Replica(client)
        scratch.receive(source.update())
        assert_true(bytes_equal(frame, route.send(scratch)))
    else:
        assert_true(bytes_equal(frame, route.send(source)))
    return colors^


struct Audit:
    var rows: List[List[UInt8]]
    var colors: List[Int]
    var filtered: Int

    def __init__(out self):
        self.rows = List[List[UInt8]]()
        self.colors = List[Int]()
        self.filtered = 0

    @no_inline
    def verify(self, app: Live) raises:
        var db = Journal(app._mail._outbox, expected=app._mail._mine, read_only=True)
        assert_equal(db.head(), len(self.rows))
        for i in range(len(self.rows)):
            assert_true(bytes_equal(self.rows[i], db.read(i + 1, app.member)))

    @no_inline
    def press(mut self, mut app: Live, action: Int) raises:
        app.dispatch(action, app.w.a.pending, app.generation, app.w.pins.revision, app.last.revision)
        if app.sent() > len(self.rows):
            assert_equal(app.sent(), len(self.rows) + 1)
            var db = Journal(app._mail._outbox, expected=app._mail._mine, read_only=True)
            var frame = db.read(app.sent(), app.member)
            self.colors = _audit(app, frame)
            self.rows.append(frame^)
            self.filtered += Int(app._mail.clean)
        self.verify(app)


@no_inline
def _paused(
    mut a: Live, mut b: Live, mut out_a: Audit, mut out_b: Audit, start_clean: Bool, resume_clean: Bool
) raises:
    a._mail.clean = start_clean
    b._mail.clean = resume_clean
    out_a.press(a, A_LEFT)
    out_a.press(a, A_UNDO)
    out_a.press(a, SHARE)
    assert_equal(a.sent(), 1)
    if start_clean:
        assert_equal(len(out_a.colors), 0)
    else:
        assert_equal(out_a.colors, [TEAL])
    out_b.press(b, RECEIVE)
    _same(a.w.a.replica, b.w.a.replica)
    out_b.press(b, SHARE)
    assert_equal(len(out_b.colors), 0)
    assert_true(a.poll())


@no_inline
def _review(
    mut a: Live, mut b: Live, mut out_a: Audit, mut out_b: Audit, resume_clean: Bool
) raises:
    a._mail.clean = resume_clean
    out_a.press(a, PAUSE)
    out_a.press(a, SUGGEST)
    out_a.press(a, PIN)
    out_a.press(a, PREVIEW)
    assert_true(a.w.preview)
    out_a.press(a, CONFIRM)
    assert_equal(a.w.a.replica.color(LEFT_WING), CORAL)
    out_a.press(a, A_UNDO)
    assert_equal(a.sent(), 1)
    out_a.press(a, SHARE)
    if resume_clean:
        assert_equal(len(out_a.colors), 0)
    else:
        # The older redo entry can be collected when we branch.
        assert_true(CORAL in out_a.colors)
    assert_true(b.poll())
    _same(a.w.a.replica, b.w.a.replica)


@no_inline
def _reveal(
    mut a: Live, mut b: Live, mut out_a: Audit, mut out_b: Audit, resume_clean: Bool
) raises:
    # A previously hidden color becomes public when Undo makes it current.
    out_a.press(a, PAUSE)
    out_a.press(a, A_LEFT)
    out_a.press(a, SUGGEST)
    out_a.press(a, CONFIRM)
    out_a.press(a, SHARE)
    if resume_clean:
        assert_equal(out_a.colors, [CORAL])
    assert_true(b.poll())
    assert_equal(b.w.a.replica.color(LEFT_WING), CORAL)
    out_a.press(a, A_UNDO)
    if resume_clean:
        assert_equal(out_a.colors, [TEAL])
    assert_true(b.poll())
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL)
    _same(a.w.a.replica, b.w.a.replica)


@no_inline
def _disjoint(
    mut a: Live, mut b: Live, mut out_a: Audit, mut out_b: Audit, resume_clean: Bool
) raises:
    a._mail.clean = resume_clean
    b._mail.clean = resume_clean
    assert_false(a.online or b.online)
    _same(a.w.a.replica, b.w.a.replica)
    out_a.press(a, SHARE)
    out_b.press(b, SHARE)
    assert_true(a.poll())
    _same(a.w.a.replica, b.w.a.replica)
    # Edit different wings without polling, then undo each locally.
    out_a.press(a, A_LEFT)
    out_b.press(b, A_RIGHT)
    assert_true(a.poll())
    assert_true(b.poll())
    _same(a.w.a.replica, b.w.a.replica)
    assert_equal(a.w.a.replica.color(LEFT_WING), DEFAULT_RGB)
    assert_equal(a.w.a.replica.color(RIGHT_WING), IRIS)
    out_a.press(a, A_UNDO)
    assert_true(b.poll())
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL)
    assert_equal(b.w.a.replica.color(RIGHT_WING), IRIS)
    out_b.press(b, A_UNDO)
    assert_true(a.poll())
    _same(a.w.a.replica, b.w.a.replica)
    assert_equal(a.w.a.replica.color(RIGHT_WING), DEFAULT_RGB)


@no_inline
def _competing(
    mut a: Live, mut b: Live, mut out_a: Audit, mut out_b: Audit
) raises:
    # Same key with random Live writer IDs. Only the winner can undo.
    out_a.press(a, A_RIGHT)
    out_b.press(b, A_RIGHT)
    assert_true(a.poll())
    assert_true(b.poll())
    _same(a.w.a.replica, b.w.a.replica)
    var won = a.w.a.replica.color(RIGHT_WING) == TEAL
    var last_a = a.sent()
    var last_b = b.sent()
    out_a.press(a, A_UNDO)
    out_b.press(b, A_UNDO)
    assert_equal(a.sent(), last_a + Int(won))
    assert_equal(b.sent(), last_b + Int(not won))
    assert_equal(a.poll(), not won)
    assert_equal(b.poll(), won)
    _same(a.w.a.replica, b.w.a.replica)
    assert_equal(a.w.a.replica.color(RIGHT_WING), DEFAULT_RGB)
    out_a.press(a, A_RIGHT)
    assert_true(b.poll())
    _same(a.w.a.replica, b.w.a.replica)
    assert_equal(b.w.a.replica.color(RIGHT_WING), TEAL)


@no_inline
def _before_reopen(
    room: String, svg: String, start_clean: Bool, resume_clean: Bool,
    mut out_a: Audit, mut out_b: Audit,
) raises:
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    _paused(a, b, out_a, out_b, start_clean, resume_clean)
    _review(a, b, out_a, out_b, resume_clean)
    _reveal(a, b, out_a, out_b, resume_clean)


@no_inline
def _trial(room: String, svg: String, start_clean: Bool, resume_clean: Bool) raises:
    create_room(room, svg)
    var out_a = Audit()
    var out_b = Audit()
    _before_reopen(room, svg, start_clean, resume_clean, out_a, out_b)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    _disjoint(a, b, out_a, out_b, resume_clean)
    _competing(a, b, out_a, out_b)
    out_a.verify(a)
    out_b.verify(b)
    print(room, "rows", a.sent() + b.sent(), "filtered", out_a.filtered + out_b.filtered)


def main() raises:
    var svg: String
    with open(argv()[1], "r") as file:
        svg = file.read()
    _trial("original", svg, False, False)
    _trial("filtered", svg, True, True)
    _trial("mixed", svg, False, True)
    print("PASS SQLite sender history, reopen, concurrent edits, undo and subsequent publication")
