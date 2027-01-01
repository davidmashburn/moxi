"""Trusted fixture only. A generation is one complete, immutable V1 update."""

from contextlib import closing
import os
from pathlib import Path
import sqlite3
import struct
import subprocess
import sys

EAGER, ATOMIC = "eager.db", "atomic.db"
EXIT = 71  # Deliberate writer death, skipping connection cleanup.
AFTER_COMMIT = "committed"
HEADER = struct.Struct("<III")
PARTS = 3


def connect(name):
    db = sqlite3.connect(name, isolation_level=None)
    db.execute("PRAGMA synchronous=FULL")
    return db


def setup(name):
    Path(name).touch(exist_ok=False)
    with closing(connect(name)) as db:
        assert db.execute("PRAGMA journal_mode=WAL").fetchone() == ("wal",)
        db.execute("""CREATE TABLE parts (
            generation INTEGER NOT NULL, slot INTEGER NOT NULL,
            frame BLOB NOT NULL CHECK(length(frame) BETWEEN 13 AND 65536),
            PRIMARY KEY (generation, slot)) WITHOUT ROWID""")


def latest(db):
    # Derive the head and read its rows inside the same SQLite snapshot.
    return [r[0] for r in db.execute("""SELECT frame FROM parts
        WHERE generation=(SELECT MAX(generation) FROM parts) ORDER BY slot""")]


def fixture(generation):
    return [Path(f"part-{generation}-{i}").read_bytes() for i in range(PARTS)]


def wire(generation, rows):
    data = bytearray()
    for row in rows:
        if HEADER.unpack_from(row) != (generation, 73818, len(data)):
            raise ValueError("Wrong fixture generation, length or offset")
        data.extend(row[HEADER.size:])
    if len(data) != 73818:
        raise ValueError("Incomplete fixture")
    return data


def publish(name, generation, rows, stop=None):
    wire(generation, rows)
    with closing(connect(name)) as db:
        if name == ATOMIC:
            db.execute("BEGIN IMMEDIATE")
            stored = [r[0] for r in db.execute(
                "SELECT frame FROM parts WHERE generation=? ORDER BY slot", (generation,))]
            if stored:
                db.rollback()
                if stored != rows:
                    raise ValueError("Generation reused with different bytes")
                return False
            head = db.execute("SELECT COALESCE(MAX(generation),0) FROM parts").fetchone()[0]
            if generation != head + 1:
                raise ValueError("Unexpected generation")
        for slot, row in enumerate(rows):
            db.execute("INSERT INTO parts VALUES (?,?,?)", (generation, slot, row))
            if name == ATOMIC:
                with closing(connect(name)) as reader:
                    assert latest(reader) == (fixture(head) if head else [])
            if stop == str(slot + 1):
                os._exit(EXIT)
        db.commit()
        if stop == AFTER_COMMIT:
            os._exit(EXIT)
        return True


def interrupt(name, generation, stop):
    proc = subprocess.run([sys.executable, __file__, name, str(generation), str(stop)], timeout=15)
    assert proc.returncode == EXIT


def run():
    old, new = fixture(1), fixture(2)
    setup(EAGER)
    setup(ATOMIC)
    with closing(connect(ATOMIC)) as db:
        try:
            db.execute("INSERT INTO parts VALUES (1,0,?)", (wire(1, old),))
        except sqlite3.IntegrityError:
            assert latest(db) == []
        else:
            raise AssertionError("Full update fit in one row")
    assert publish(EAGER, 1, old)
    interrupt(EAGER, 2, 1)
    with closing(connect(EAGER)) as reader:
        assert latest(reader) == new[:1]
        try:
            wire(2, latest(reader))
        except ValueError as error:
            assert str(error) == "Incomplete fixture"
        else:
            raise AssertionError("Exposed prefix passed validation")
    print("Eager head exposes only", len(new[0]) - HEADER.size, "of 73818 bytes")

    interrupt(ATOMIC, 1, 1)
    with closing(connect(ATOMIC)) as reader:
        assert latest(reader) == []
    assert publish(ATOMIC, 1, old)
    for stop in range(1, PARTS + 1):
        interrupt(ATOMIC, 2, stop)
        with closing(connect(ATOMIC)) as reader:
            assert latest(reader) == old
    with closing(connect(ATOMIC)) as reader:
        reader.execute("BEGIN")
        Path("restored-1").write_bytes(wire(1, latest(reader)))
        interrupt(ATOMIC, 2, AFTER_COMMIT)
        assert latest(reader) == old
        reader.commit()
        assert latest(reader) == new

    assert not publish(ATOMIC, 2, new)
    assert not publish(ATOMIC, 1, old)
    conflict = new.copy()
    conflict[1] = new[1][:HEADER.size] + old[1][HEADER.size:]
    try:
        publish(ATOMIC, 2, conflict)
    except ValueError as error:
        assert str(error) == "Generation reused with different bytes"
    else:
        raise AssertionError("Changed retry accepted")
    with closing(connect(ATOMIC)) as reader:
        assert reader.execute("SELECT COUNT(*) FROM parts").fetchone() == (6,)
        assert latest(reader) == new
        Path("restored-2").write_bytes(wire(2, latest(reader)))
    print("Atomic head survived all precommit exits, lost acknowledgment and changed retry")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Enable fixture assertions")
    if len(sys.argv) == 1:
        run()
    else:
        publish(sys.argv[1], int(sys.argv[2]), fixture(int(sys.argv[2])), sys.argv[3])
