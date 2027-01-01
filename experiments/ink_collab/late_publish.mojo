"""Hold a checked color frame across events that happen before its SQLite append."""

from std.ffi import external_call
from std.sys import argv
from std.testing import assert_equal, assert_true, assert_false
from ymo.any import any_at
from ymo.binary import Buf, Reader, bytes_equal
from ymo.doc import decode_update
from ymo.journal import Journal, Request
from ymo.lifecycle import new_guid
from live import Live, PAUSE, RECEIVE, SHARE
from mailbox import Mailbox, create_room
from peers import MAX_FRAME
from persistence import Persistence, _DATABASE, _FORMAT, _STREAM, _snapshot
from replica import Replica, DEFAULT_RGB, LEFT_WING, RIGHT_WING
from sharing import Grant, Intent
from visible_update import visible_update, _ANY, _DELETED
from workspace import A_LEFT, A_RIGHT, A_UNDO, TEAL


comptime GRANT_ONLY = 0
comptime PRIVATE_HEAD = 1
comptime BOTH_HEADS = 2


@fieldwise_init
struct Held(Movable):
    var intent: Intent
    var public_head: Int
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
    return _capture(a, grant)


@no_inline
def _capture(a: Live, mut grant: Grant) raises -> Held:
    assert_true(a.online and grant.allows(a._mail, a.member, a.generation))
    a._local.check_current()
    var intent = _current(a, grant)
    var public_head = a.sent()
    var update = visible_update(a.w.a.replica)
    var frame = Buf()
    a._mail._route._write_header(frame, len(update))
    frame.write_bytes(update)
    assert_true(len(frame.data) <= MAX_FRAME)
    return Held(intent, public_head, frame.as_list())


@no_inline
def _eligible(a: Live, mut grant: Grant, job: Held, policy: Int) raises -> Bool:
    # Even the control authorizes again. It asks only whether sharing is allowed now.
    if not a.online or not grant.allows(a._mail, a.member, a.generation):
        return False
    if policy != GRANT_ONLY:
        if job.intent != _current(a, grant):
            return False
        if policy == BOTH_HEADS and job.public_head != a.sent():
            return False
        a._local.check_current()
    return True


@no_inline
def _finish(mut a: Live, mut grant: Grant, job: Held, policy: Int = BOTH_HEADS) raises -> Bool:
    if not _eligible(a, grant, job, policy):
        return False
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
    assert_equal(_finish(a, grant, old, GRANT_ONLY if control else PRIVATE_HEAD), control)
    _press(b, RECEIVE)
    assert_equal(b.seen(), 1 + Int(control))
    assert_equal(b.w.a.replica.color(LEFT_WING), TEAL if control else DEFAULT_RGB)
    if control:
        # The bad send changed the base beneath the pending correction.
        assert_false(_finish(a, grant, fresh))
        var replacement = _capture(a, grant)
        assert_true(replacement.intent == fresh.intent)
        assert_equal(replacement.public_head, fresh.public_head + 1)
        assert_true(_finish(a, grant, replacement))
    else:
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
def _observe(room: String, svg: String, a: Live, mut b: Live) raises:
    # Compare a fresh read of the latest public row and a continuing peer
    # with the writer, including item identity, not just matching colors.
    var box = Mailbox(room, svg, a.member, read_only=True)
    var restored = Replica(1)
    box.restore_own(restored)
    _press(b, RECEIVE)
    assert_equal(box.published, a.sent())
    assert_equal(b.seen(), a.sent())
    for wing in [LEFT_WING, RIGHT_WING]:
        var rgb = a.w.a.replica.color(wing)
        var version = a.w.a.replica.version(wing)
        assert_equal(restored.color(wing), rgb)
        assert_equal(restored.version(wing), version)
        assert_equal(b.w.a.replica.color(wing), rgb)
        assert_equal(b.w.a.replica.version(wing), version)


@no_inline
def _retry(room: String, svg: String, policy: Int) raises:
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    var grant = Grant()
    var initial = _prepare(a, grant, SHARE)
    assert_true(_finish(a, grant, initial, policy))
    var stale = Mailbox(room, svg, a.member)
    var empty = Replica(1)
    stale.restore_own(empty)
    var paint = _prepare(a, grant, A_LEFT)
    assert_equal(paint.public_head, 1)
    assert_true(_finish(a, grant, paint, policy))
    _inspect(a, 2, 2, [TEAL], 0)
    _observe(room, svg, a, b)

    # Losing the mailbox's own bookkeeping is a different failure. Even
    # if the cached head matches, the original SQLite check must refuse.
    swap(stale, a._mail)
    var refused = False
    try:
        _ = _finish(a, grant, paint, policy)
    except err:
        assert_equal(String(err), String("Another writer changed this mailbox. Reopen the room."))
        refused = True
    swap(stale, a._mail)
    assert_true(refused)
    _inspect(a, 2, 2, [TEAL], 0)

    # Drop the caller's acknowledgment after the mailbox returned success.
    # Deliver exactly the same held completion, with no intervening edit.
    assert_true(paint.intent == _current(a, grant))
    var duplicate = policy == PRIVATE_HEAD
    assert_equal(_finish(a, grant, paint, policy), duplicate)
    var head = 2 + Int(duplicate)
    _inspect(a, head, head, [TEAL], 0)
    var db = Journal(a._mail._outbox, expected=a._mail._mine, read_only=True)
    assert_true(bytes_equal(db.read(2, a.member), paint.frame))
    assert_true(bytes_equal(db.read(head, a.member), paint.frame))
    _observe(room, svg, a, b)

    var next_paint = _prepare(a, grant, A_RIGHT)
    assert_equal(next_paint.public_head, head)
    assert_equal(next_paint.intent.private_head, paint.intent.private_head + 1)
    assert_true(_finish(a, grant, next_paint, policy))
    assert_false(_finish(a, grant, paint, policy))
    _inspect(a, head + 1, head + 1, [TEAL, TEAL], 0)
    _observe(room, svg, a, b)
    print(room, "duplicate appended", duplicate, "heads 2", head, head + 1,
          "stale mailbox refused, public and peer versions match")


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


@no_inline
def _reserved(svg: String) raises:
    var room = String("reserved")
    create_room(room, svg)
    var a = Live(room, svg, 1)
    var b = Live(room, svg, 2)
    var grant = Grant()
    var initial = _prepare(a, grant, SHARE)
    assert_true(_finish(a, grant, initial))
    var paint = _prepare(a, grant, A_LEFT)

    # Prepare a distinct, valid private save against the very same base.
    var other = Persistence(a._local._path, svg)
    var drawing = other.restore(existing_only=True)
    drawing.dispatch(A_RIGHT, drawing.a.pending, drawing.generation)
    assert_equal(drawing.a.replica.color(RIGHT_WING), TEAL)
    var snapshot = _snapshot(drawing)
    var base = other._seq
    var request = Request(_STREAM, 1, base + 1, new_guid())
    var path = other._path + _DATABASE
    var rival = Journal(path, expected=other._identity, busy_ms=0)
    var c_path = path.as_c_string_span()
    var guard = external_call["ymo_test_lock", Int](c_path.ptr(), other._identity, Int(0))
    if guard == 0:
        raise Error("Could not reserve private journal")
    try:
        assert_true(_eligible(a, grant, paint, BOTH_HEADS))
        var blocked = False
        try:
            _ = rival._append(request, base, snapshot, _FORMAT)
        except err:
            assert_equal(String(err), String("journal append failed or stale revision"))
            blocked = True
        assert_true(blocked)
        assert_equal(rival.head(), base)
        assert_true(a._mail.append_prepared(paint.frame))
        var public_db = Journal(a._mail._outbox, expected=a._mail._mine, read_only=True)
        assert_true(bytes_equal(public_db.read(2, a.member), paint.frame))
        _inspect(a, 2, 2, [TEAL], 0)
    finally:
        external_call["ymo_close", NoneType](guard)

    assert_equal(rival._append(request, base, snapshot, _FORMAT), base + 1)
    assert_true(bytes_equal(rival.read(base + 1, _STREAM), snapshot))
    _observe(room, svg, a, b)
    assert_equal(b.w.a.replica.color(RIGHT_WING), DEFAULT_RGB)
    print("Private reservation blocked a save through public readback. Same save retried OK.")


def main() raises:
    var args = argv()
    var svg: String
    with open(args[1], "r") as source:
        svg = source.read()
    _undo("grant-only", svg, True)
    _undo("revision-checked", svg, False)
    _transitions(svg)
    _retry("retry-private", svg, PRIVATE_HEAD)
    _retry("retry-both", svg, BOTH_HEADS)
    _reserved(svg)
