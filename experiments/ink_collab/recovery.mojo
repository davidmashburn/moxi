"""Single-stream fault trial for trusted, locally generated Ink snapshots.

The public ymo journal edit/receive adapters don't support maps. Use its
private atomic row API only in this isolated test, with one full V1 update
per approved request. Never ingest externally supplied packets here.
"""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_raises, assert_true
from ymo.binary import bytes_equal
from ymo.journal import Journal, Request
from replica import DEFAULT_RGB, LEFT_WING, RIGHT_WING
from session import Editor, APPLIED, DENIED, NO_REQUEST, REPLAY, STALE


comptime STREAM = 1
comptime OUTCOME = "L:ink.fills:map-v1:applied"
comptime ORIGINAL = 11
comptime RESTARTED = 22
comptime TEAL = 0x168A88
comptime CORAL = 0xEF645D
comptime IRIS = 0x8657CD
comptime WRITE = "write"
comptime BEFORE = "before"
comptime AFTER = "after"


def _review(editor: Editor, base: Int) raises -> Request:
    # Scope the session-local review handle to a never-reused writer ID.
    if editor.pending == NO_REQUEST or editor.paired:
        raise Error("This receipt trial requires an active single-wing review")
    return Request(
        STREAM, editor.replica._doc.store.client_id, editor.pending,
        String("accept/", base, "/", editor.target, "/", editor.suggested,
               "/", editor._basis),
    )


def _retry(db: Journal, req: Request) raises -> Int:
    # A retry is read-only. An absent receipt never authorizes fresh work.
    var seq = db.lookup(req)
    if seq == 0:
        return DENIED
    _ = db._binding(req.stream, seq, OUTCOME)
    return REPLAY


def _commit(
    db: Journal, var staged: Editor, base: Int, req: Request, approved: Bool
) raises -> Int:
    # Consume the disposable editor even on conflict or failed commit.
    if _retry(db, req) == REPLAY:
        return REPLAY
    var actual = _review(staged, base)
    if (req.stream != actual.stream or req.actor != actual.actor
            or req.command != actual.command or req.body != actual.body):
        return DENIED
    var result = staged.accept(req.command, approved)
    if result != APPLIED:
        return result
    var snapshot = staged.replica.update()
    # _append rechecks the expected head under SQLite's write lock. If a
    # competing writer won with this same key, verify the exact payload too.
    var seq = db._append(req, base, snapshot, OUTCOME)
    if not bytes_equal(snapshot, db.read(seq, STREAM)):
        raise Error("Different snapshot already committed for this request")
    return APPLIED


def _restore(db: Journal, seq: Int, client: Int) raises -> Editor:
    var fresh = Editor(client)
    if seq:
        _ = db._binding(STREAM, seq, OUTCOME)
        fresh.replica.receive(db.read(seq, STREAM))
    return fresh^


def _fixture() raises -> Editor:
    var e = Editor(ORIGINAL)
    assert_true(e.paint(RIGHT_WING, TEAL))
    assert_equal(e.propose(LEFT_WING, CORAL), 1)
    return e^


def _write(db: Journal) raises:
    assert_equal(db.head(), 0)
    var staged = _fixture()
    var req = _review(staged, 0)
    var wrong = req
    wrong.command += 1
    assert_equal(_commit(db, _fixture(), 0, wrong, True), DENIED)
    assert_equal(_commit(db, _fixture(), 0, req, False), DENIED)
    var stale = _fixture()
    assert_true(stale.paint(LEFT_WING, IRIS))
    assert_equal(_commit(db, stale^, 0, req, True), STALE)
    assert_equal(db.head(), 0)
    _ = _commit(db, staged^, 0, req, True)
    raise Error("Expected journal fault injection")


def _restart(db: Journal, committed: Bool) raises:
    db.audit()
    # Reproduce the caller's original envelope, never its approval token.
    var req = _review(_fixture(), 0)
    var seq = db.head()
    assert_equal(seq, 1 if committed else 0)
    var current = _restore(db, seq, RESTARTED)
    assert_equal(current.pending, NO_REQUEST)
    assert_equal(current.accept(req.command, True), DENIED)
    assert_false(current.undo())
    if not committed:
        assert_equal(_retry(db, req), DENIED)
        assert_equal(current.replica.color(LEFT_WING), DEFAULT_RGB)
        assert_equal(current.replica.color(RIGHT_WING), DEFAULT_RGB)
        assert_equal(db.head(), 0)
        return

    assert_equal(current.replica.color(LEFT_WING), CORAL)
    assert_equal(current.replica.color(RIGHT_WING), TEAL)
    var saved = db.read(seq, STREAM)
    var before = current.replica.update()
    var conflict = req
    conflict.body += "/changed"
    with assert_raises():
        _ = _retry(db, conflict)
    var unknown = req
    unknown.command += 1
    assert_equal(_retry(db, unknown), DENIED)
    # A new session can reuse a small handle. The old receipt must not
    # authorize the new pending proposal, even if the numbers match.
    assert_equal(current.propose(LEFT_WING, IRIS), req.command)
    var next = _review(current, seq)
    assert_equal(next.actor, RESTARTED)
    assert_equal(_retry(db, next), DENIED)
    assert_equal(_commit(db, current^, seq, req, True), REPLAY)
    assert_equal(db.head(), seq)
    var restored = _restore(db, seq, RESTARTED)
    assert_true(bytes_equal(before, restored.replica.update()))
    assert_equal(restored.propose(LEFT_WING, IRIS), req.command)
    assert_equal(_commit(db, restored^, seq, next, True), APPLIED)
    var late = _restore(db, seq, 33)
    _ = late.propose(RIGHT_WING, IRIS)
    var obsolete = _review(late, seq)
    with assert_raises():
        _ = _commit(db, late^, seq, obsolete, True)
    assert_equal(_retry(db, req), REPLAY)
    assert_equal(_retry(db, obsolete), DENIED)
    assert_equal(db.head(), seq + 1)
    assert_true(bytes_equal(saved, db.read(seq, STREAM)))
    var final = _restore(db, seq + 1, 44)
    assert_equal(final.replica.color(LEFT_WING), IRIS)
    assert_equal(final.replica.color(RIGHT_WING), TEAL)
    assert_equal(final.replica.version(LEFT_WING), String(RESTARTED, "/0"))
    db.audit()


def main() raises:
    var args = argv()
    if len(args) != 3:
        raise Error("Expected a temporary database path and fault phase")
    var db = Journal(args[1])
    if args[2] == WRITE:
        _write(db)
    elif args[2] == BEFORE or args[2] == AFTER:
        _restart(db, args[2] == AFTER)
        print("PASS Ink recovery: fault ", args[2], " COMMIT")
    else:
        raise Error("Unexpected fault phase")
