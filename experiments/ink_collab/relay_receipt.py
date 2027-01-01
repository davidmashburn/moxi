"""Run next to relay's output files. Test commit ordering with opaque, verified bytes.

One local receiver, one delivery. A persisted receipt means the sender can stop
retrying. The receiver still needs a separate post-commit acknowledgment path.
"""

from contextlib import closing
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory

EARLY, BEFORE, AFTER, NORMAL = "early", "before", "after", "normal"
EXIT = 71
BASE, WIRE, MERGED = (Path(name).read_bytes() for name in
                      ("before.private", "b1.recv", "review.private"))


def state(db):
    return db.execute("SELECT revision, picture, receipt FROM receiver").fetchone()


def receive(path, phase=NORMAL, expected=1):
    # This trial has a single receipt slot keyed by the complete delivery bytes.
    with closing(sqlite3.connect(path.as_uri() + "?mode=rw", uri=True)) as db:
        db.execute("PRAGMA synchronous=FULL")
        db.execute("PRAGMA cache_size=4")
        db.execute("BEGIN IMMEDIATE")
        revision, picture, receipt = state(db)
        if receipt == WIRE:
            return False
        if revision != expected or picture != BASE:
            raise ValueError("Stale merge")
        db.execute("UPDATE receiver SET receipt=?", (WIRE,))
        if phase == EARLY:
            db.commit()  # Unsafe control. Retry now skips the lost private merge.
            os._exit(EXIT)
        db.execute("UPDATE receiver SET revision=revision+1, picture=?", (MERGED,))
        if phase == BEFORE:
            os._exit(EXIT)
        db.commit()
        if phase == AFTER:
            os._exit(EXIT)
        return True


def run(directory):
    # A keeps a wing the incoming drawing lacks. B contributes the dot.
    assert BASE and WIRE and MERGED and len({BASE, WIRE, MERGED}) == 3
    print("base, wire, merged bytes", len(BASE), len(WIRE), len(MERGED),
          "wire equals merged", WIRE == MERGED)
    for phase in (EARLY, BEFORE, AFTER, NORMAL):
        path = directory / (phase + ".db")
        with closing(sqlite3.connect(path)) as db:
            db.execute("CREATE TABLE receiver(revision INTEGER, picture BLOB, receipt BLOB)")
            db.execute("INSERT INTO receiver VALUES(1, ?, NULL)", (BASE,))
            db.commit()
        if phase == NORMAL:
            # Another private save ended with byte-identical art. Its revision changed.
            with closing(sqlite3.connect(path)) as db:
                db.execute("UPDATE receiver SET revision=2")
                db.commit()
            try:
                receive(path)
            except ValueError as error:
                assert str(error) == "Stale merge"
            else:
                raise AssertionError("Stale base accepted")
            with closing(sqlite3.connect(path)) as db:
                assert state(db) == (2, BASE, None)
            print("PASS stale revision rejected despite identical base bytes")
            continue
        child = subprocess.run([sys.executable, __file__, str(path), phase], timeout=15)
        assert child.returncode == EXIT
        with closing(sqlite3.connect(path)) as db:
            assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
            if phase == EARLY:
                assert state(db) == (1, BASE, WIRE)
                assert not receive(path)
                assert state(db) == (1, BASE, WIRE)
                print("CONTROL early receipt suppressed retry with old picture")
                continue
            assert state(db) == ((1, BASE, None) if phase == BEFORE else (2, MERGED, WIRE))
            assert receive(path) == (phase == BEFORE)
            assert not receive(path)
            assert state(db) == (2, MERGED, WIRE)
            print("PASS exit", phase, "commit, retry and duplicate left one merged revision")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    if len(sys.argv) == 3 and sys.argv[2] in (EARLY, BEFORE, AFTER):
        receive(Path(sys.argv[1]), sys.argv[2])
    elif len(sys.argv) == 1:
        with TemporaryDirectory(prefix="ink-receipt-") as tmp:
            run(Path(tmp).resolve())
    else:
        raise SystemExit("Usage: python3 relay_receipt.py")
