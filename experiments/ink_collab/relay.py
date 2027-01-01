"""Five isolated artist processes. Only four checked snapshots enter SQLite."""

from contextlib import closing
import os
from pathlib import Path
import sqlite3
import subprocess
import sys

DB = "relay.db"
LIMIT = 65536
DELIVERIES = ("a0", "b0", "b1", "restored")
INTERRUPTED = 71
FIRST_ROW, COMMITTED = "first-row", "committed"


def read(name):
    with closing(sqlite3.connect(DB)) as db:
        return snapshot(db, name)


def snapshot(db, name):
    # One statement gives a consistent snapshot of this immutable generation.
    rows = db.execute("SELECT size, slot, body FROM parts WHERE name=? ORDER BY slot",
                      (name,)).fetchall()
    if not rows:
        raise LookupError("No committed snapshot")
    size = rows[0][0]
    data = bytearray()
    for i, (total, slot, body) in enumerate(rows):
        if total != size or slot != i or len(body) != min(LIMIT, size - len(data)):
            raise ValueError("Inconsistent snapshot")
        data.extend(body)
    if len(data) != size:
        raise ValueError("Incomplete snapshot")
    return data


def publish(name, data, stop=None):
    if name not in DELIVERIES:
        raise ValueError("Unexpected transfer")
    if not data:
        raise ValueError("Empty checked update")
    with closing(sqlite3.connect(DB)) as db:
        db.execute("PRAGMA synchronous=FULL")
        db.execute("BEGIN IMMEDIATE")
        try:
            existing = snapshot(db, name)
        except LookupError:
            pass
        else:
            db.rollback()
            if existing != data:
                raise ValueError("Snapshot name reused with different bytes")
            return db.total_changes
        for offset in range(0, len(data), LIMIT):
            db.execute("INSERT INTO parts VALUES (?,?,?,?)",
                       (name, len(data), offset // LIMIT, data[offset:offset+LIMIT]))
            if stop == FIRST_ROW:
                os._exit(INTERRUPTED)
        db.commit()
        if stop == COMMITTED:
            os._exit(INTERRUPTED)
        return db.total_changes


def deliver(name, retry=False):
    data = Path(name + ".bin").read_bytes()
    changes = publish(name, data)
    assert changes == (0 if retry else (len(data) + LIMIT - 1) // LIMIT)
    incoming = read(name)
    assert incoming == data
    path = Path(name + ".partial")
    path.write_bytes(incoming)
    path.rename(name + ".recv")
    print(name, len(incoming), "bytes in", (len(incoming) + LIMIT - 1) // LIMIT, "rows")


def interrupt(stop):
    process = subprocess.run([sys.executable, __file__, stop], timeout=15)
    assert process.returncode == INTERRUPTED
    assert not Path("restored.recv").exists()


def recover():
    name = "restored"
    data = Path(name + ".bin").read_bytes()
    assert len(data) > LIMIT
    interrupt(FIRST_ROW)
    try:
        read(name)
    except LookupError:
        pass
    else:
        raise AssertionError("Uncommitted snapshot survived writer exit")
    interrupt(COMMITTED)
    assert read(name) == data
    try:
        publish(name, data[:-1] + bytes([data[-1] ^ 1]))
    except ValueError as error:
        assert str(error) == "Snapshot name reused with different bytes"
    else:
        raise AssertionError("Accepted changed bytes under an existing name")
    deliver(name, retry=True)


def stale_compaction():
    # Serialized schedule, no racing connections. Only immutable publication
    # names enter this index. relay_heads.cjs checks the actual Yjs union.
    checkpoint = "a0+b0"
    late = "before"
    for selective in (False, True):
        with closing(sqlite3.connect(":memory:")) as db:
            db.execute("CREATE TABLE heads (name TEXT PRIMARY KEY NOT NULL)")
            with db:
                db.executemany("INSERT INTO heads VALUES (?)", [("a0",), ("b0",)])
            claimed = db.execute("SELECT name FROM heads ORDER BY name").fetchall()
            assert claimed == [("a0",), ("b0",)]

            # A publishes its new wing while maintenance builds the checkpoint.
            with db:
                db.execute("INSERT INTO heads VALUES (?)", (late,))
            with db:
                if selective:
                    db.executemany("DELETE FROM heads WHERE name=?", claimed)
                else:
                    db.execute("DELETE FROM heads")
                db.execute("INSERT INTO heads VALUES (?)", (checkpoint,))
            heads = {row[0] for row in db.execute("SELECT name FROM heads")}
            assert heads == ({checkpoint, late} if selective else {checkpoint})
    print("PASS stale replacement lost before, deleting only a0 and b0 retained it")


def run():
    Path(DB).touch(exist_ok=False)
    with closing(sqlite3.connect(DB)) as db:
        db.execute("""CREATE TABLE parts (
            name TEXT NOT NULL, size INTEGER NOT NULL, slot INTEGER NOT NULL,
            body BLOB NOT NULL CHECK(length(body) BETWEEN 1 AND 65536),
            PRIMARY KEY (name, slot)) WITHOUT ROWID""")
    for step in ("a0", "b0", "b1", "a1", "b2"):
        subprocess.run(["./relay", step], check=True, timeout=90)
        names = ("before", "preview", "review", "accepted", "undone", "restored") if step == "a1" else (step,)
        for name in names:
            for ext in (".private", ".bin", ".svg"):
                assert Path(name + ext).stat().st_size > 0
        if step == "a1":
            for ext in (".svg", ".bin"):
                assert Path("before" + ext).read_bytes() == Path("preview" + ext).read_bytes()
            recover()
        elif step != "b2":
            deliver(step)
    assert Path("restored.svg").read_bytes() == Path("b2.svg").read_bytes()
    assert {p.stem for p in Path(".").glob("*.recv")} == set(DELIVERIES)
    for name in DELIVERIES:
        assert read(name) == Path(name + ".recv").read_bytes() == Path(name + ".bin").read_bytes()
    stale_compaction()
    print("PASS four exact deliveries, interrupted restore, lost acknowledgment,"
          " zero-write retry, changed-byte rejection, private preview and final SVGs")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Enable fixture assertions")
    if sys.argv[1:] in ([FIRST_ROW], [COMMITTED]):
        publish("restored", Path("restored.bin").read_bytes(), stop=sys.argv[1])
    else:
        run()
