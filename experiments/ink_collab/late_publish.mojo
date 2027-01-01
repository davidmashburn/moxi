"""Hold a checked color frame across events that happen before its SQLite append."""

from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from ymo.any import any_at
from ymo.binary import Buf, Reader, bytes_equal
from ymo.doc import decode_update
from ymo.journal import Journal
from live import Live, PAUSE, RECEIVE, SHARE
from mailbox import create_room
from peers import MAX_FRAME
from persistence import Persistence
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING
from sharing import Grant, Intent
from visible_update import visible_update, _ANY, _DELETED
from workspace import A_LEFT, A_RIGHT, A_UNDO, TEAL


@fieldwise_init
struct Held(Movable):
    var intent: Intent
    var frame: List[UInt8]


def _current(a: Live, grant: Grant) -> Intent:
    return Intent(grant.scope(a._mail, a.member, a.generation), a._local._seq)


@no_inline
def _press(mut a: Live, action: Int) raises:
    a.dispatch(action, a.w.a.pending, a.generation, a.w.pins.revision, a.last.revision)


@no_inline
def _prepare(mut a: Live, mut grant: Grant, action: Int) raises -> Held:
    if action == SHARE:
        var click = _current(a, grant)
        assert_true(grant.start(click, click, True))
    var before = a._mail.deferred
    _press(a, action)
    assert_equal(a._mail.deferred, before + 1)
    assert_true(a.online and grant.allows(a._mail, a.member, a.generation))
    a._local.check_current()
    var intent = _current(a, grant)
    var update = visible_update(a.w.a.replica)
    var frame = Buf()
    a._mail._route._write_header(frame, len(update))
    frame.write_bytes(update)
    assert_true(len(frame.data) <= MAX_FRAME)
    return Held(intent, frame.as_list())


@no_inline
def _finish(mut a: Live, mut grant: Grant, job: Held, *, grant_only: Bool = False) raises -> Bool:
    # Even the control authorizes again. It asks only whether sharing is allowed now.
    if not a.online or not grant.allows(a._mail, a.member, a.generation):
        return False
    if not grant_only:
        if job.intent != _current(a, grant):
            return False
        a._local.check_current()
    return a._mail.append_prepared(job.frame)


@no_inline
def _inspect(a: Live, head: Int, seq: Int, colors: List[Int], tombstones: Int) raises:
    var db = Journal(a._mail._outbox, expected=a._mail._mine, read_only=True)
    assert_equal(db.head(), head)
    assert_equal(a.sent(), head)
    if not seq:
        return
    var reader = Reader(db.read(seq, a.member))
    for _ in range(7):
        _ = reader.read_varuint()
    var size = reader.read_varuint()
    assert_equal(size, reader.remaining())
    var packet = decode_update(reader.read_bytes(size))
    var found = List[Int]()
    var removed = 0
    for item in packet.blocks:
        if item.kind == _DELETED:
            removed += item.length
        else:
            assert_equal(item.kind, _ANY)
            for i in range(item.length):
                found.append(any_at(item.payload, i).number)
    assert_equal(found, colors)
    assert_equal(removed, tombstones)


@no_inline
def _undo(room: String, svg: String, control: Bool) raises:
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    var grant = Grant()
    var initial = _prepare(a, grant, SHARE)
    assert_true(_finish(a, grant, initial))
    var old = _prepare(a, grant, A_LEFT)
    var vector = a.w.a.replica.state_vector()
    var fresh = _prepare(a, grant, A_UNDO)
    assert_true(bytes_equal(vector, a.w.a.replica.state_vector()))
    assert_true(old.intent.scope == fresh.intent.scope)
    assert_equal(fresh.intent.private_head, old.intent.private_head + 1)
    var local = Persistence(a._local._path, svg)
    var saved = local.restore(existing_only=True)
    assert_equal(saved.a.replica.color(LEFT_WING), DEFAULT_RGB)
    assert_equal(local._seq, fresh.intent.private_head)
    _inspect(a, 1, 1, List[Int](), 0)
    assert_equal(_finish(a, grant, old, grant_only=control), control)
    _press(b, RECEIVE)
    assert_equal(b.seen(), 1 + Int(control))
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL if control else DEFAULT_RGB)
    assert_true(_finish(a, grant, fresh))
    var last = 2 + Int(control)
    _inspect(a, last, last, List[Int](), 1)
    if control:
        _inspect(a, last, 2, [TEAL], 0)  # Still readable after the correction.
    _press(b, RECEIVE)
    assert_equal(b.seen(), last)
    assert_equal(b.w.a.replica.color(LEFT_WING), DEFAULT_RGB)
    print(room, "equal vectors, private heads", old.intent.private_head, fresh.intent.private_head,
          "old teal appended", control, "final public head", last, "final RGB payloads 0")


@no_inline
def _transitions(svg: String) raises:
    var room = String("changes")
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var grant = Grant()
    var paused = _prepare(a, grant, SHARE)
    grant.cancel()
    _press(a, PAUSE)
    assert_false(_finish(a, grant, paused))
    var revoked = _prepare(a, grant, SHARE)
    grant.set_enabled(False)
    assert_false(_finish(a, grant, revoked))
    grant.set_enabled(True)
    assert_false(_finish(a, grant, revoked))
    _press(a, PAUSE)
    var resumed = _prepare(a, grant, SHARE)
    assert_equal(revoked.intent.private_head, resumed.intent.private_head)
    assert_false(_finish(a, grant, revoked))
    _inspect(a, 0, 0, List[Int](), 0)
    assert_true(_finish(a, grant, resumed))
    var older = _prepare(a, grant, A_LEFT)
    var newer = _prepare(a, grant, A_RIGHT)
    assert_true(_finish(a, grant, newer))
    assert_false(_finish(a, grant, older))
    _inspect(a, 2, 2, [TEAL, TEAL], 0)
    var b = Live(room, svg, 2)
    _press(b, RECEIVE)
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL)
    assert_equal(b.w.a.replica.color(RIGHT_WING), TEAL)

    # The cached intent can still match while another opening has saved locally.
    var stale = _prepare(a, grant, A_UNDO)
    var other = Live(room, svg, 1)
    _press(other, A_LEFT)
    assert_true(other._local._seq > a._local._seq)
    assert_true(stale.intent == _current(a, grant))
    var rejected = False
    try:
        _ = _finish(a, grant, stale)
    except err:
        assert_equal(String(err), String("Ink session changed in another window. Reopen it."))
        rejected = True
    assert_true(rejected)
    _inspect(a, 2, 2, [TEAL, TEAL], 0)
    print("Pause, revoke, regrant, out-of-order finish and competing private save rejected")


def main() raises:
    var args = argv()
    var svg: String
    with open(args[1], "r") as source:
        svg = source.read()
    _undo("grant-only", svg, True)
    _undo("revision-checked", svg, False)
    _transitions(svg)
