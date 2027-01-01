"""Run beside relay's accepted.bin and undone.bin. One cooperative local sender.

The private row models a live opening's grant and save, using checked fixtures
as opaque pictures. The public journal is separate. No cross-file atomicity.
"""

from contextlib import closing
from multiprocessing import get_context
import os
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory

PAUSE, UNDO = "Pause", "Undo"
ACCEPTED, UNDONE = (Path(name + ".bin").read_bytes() for name in ("accepted", "undone"))
OPEN = (1, 1, 1, ACCEPTED)  # grant generation, enabled, private revision, picture
CHANGED = {PAUSE: (2, 0, 1, ACCEPTED), UNDO: (1, 1, 2, UNDONE)}
EXIT = 73


def connect(path):
    db = sqlite3.connect(path, timeout=0, isolation_level=None)
    db.execute("PRAGMA synchronous=FULL")
    return closing(db)


def setup(root):
    private, public = root / "private.db", root / "public.db"
    with connect(private) as db:
        db.execute("CREATE TABLE session(generation, enabled, revision, picture)")
        db.execute("INSERT INTO session VALUES(?,?,?,?)", OPEN)
    with connect(public) as db:
        db.execute("CREATE TABLE outbox(seq INTEGER PRIMARY KEY, frame BLOB)")
    return private, public


def state(db):
    return db.execute("SELECT * FROM session").fetchone()


def frames(public):
    with connect(public) as peer:
        return [row[0] for row in peer.execute("SELECT frame FROM outbox ORDER BY seq")]


def change(private, action):
    # Second connection. A busy action has NOT taken effect and must be retried.
    with connect(private) as other:
        try:
            other.execute("BEGIN IMMEDIATE")
        except sqlite3.OperationalError as error:
            if error.sqlite_errorcode == sqlite3.SQLITE_BUSY:
                return False
            raise
        assert state(other) == OPEN
        other.execute("UPDATE session SET generation=?, enabled=?, revision=?, picture=?",
                      CHANGED[action])
        other.commit()
        return True


def publish(private, public, expected_head, *, guard=True, interrupt=None, crash=False):
    # A held job prepared at OPEN. Read and append with the same lock order everywhere.
    with connect(private) as owner:
        if guard:
            owner.execute("BEGIN IMMEDIATE")
        if state(owner)[:3] != OPEN[:3]:
            return False
        if interrupt:
            assert change(private, interrupt) == (not guard)
            assert state(owner) == (OPEN if guard else CHANGED[interrupt])
        with connect(public) as out:
            out.execute("BEGIN IMMEDIATE")
            head = out.execute("SELECT coalesce(max(seq), 0) FROM outbox").fetchone()[0]
            if head != expected_head:
                return False
            out.execute("INSERT INTO outbox VALUES(?,?)", (head + 1, ACCEPTED))
            out.commit()
        if guard and interrupt:
            assert not change(private, interrupt)  # Still busy after public commit.
        if crash:
            assert owner.in_transaction
            os._exit(EXIT)
        owner.commit()
        return True


def trial(root, action, guard, crash=False):
    private, public = setup(root)
    if crash:
        child = get_context("spawn").Process(target=publish, args=(private, public, 0),
                                             kwargs=dict(interrupt=action, crash=True))
        child.start()
        child.join()
        assert child.exitcode == EXIT
    else:
        assert publish(private, public, 0, guard=guard, interrupt=action)
    assert frames(public) == [ACCEPTED]
    if guard:
        with connect(private) as db:
            assert state(db) == OPEN
        # Even an unacknowledged public commit survives. Reject its stale head.
        assert not publish(private, public, 0)
        print(action, "BUSY during send, retry required", "(sender exited)" if crash else "")
        assert change(private, action)
    else:
        print("CONTROL", action, "committed before old accepted frame became visible")
    with connect(private) as db:
        assert state(db) == CHANGED[action]
    # A current public head cannot hide a stale private grant or revision.
    assert not publish(private, public, 1)
    assert frames(public) == [ACCEPTED]
    if guard:
        print("PASS", action, "retry committed, held frame refused at current public head")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    assert ACCEPTED and UNDONE and ACCEPTED != UNDONE
    print("accepted and undone bytes", len(ACCEPTED), len(UNDONE))
    for action in (PAUSE, UNDO):
        for guarded, crash in ((False, False), (True, False), (True, True)):
            with TemporaryDirectory(prefix="ink-publish-") as tmp:
                trial(Path(tmp), action, guarded, crash)
