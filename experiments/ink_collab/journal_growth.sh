#!/usr/bin/env bash
# Keep one disposable session at a time. Uses the same build flags as run.sh.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-growth.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
"${MOJO:-mojo}" build -j 1 -O1 -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/journal_growth.mojo" -o "$work/trial"
cd "$work"
python3 - "$root/examples/vector_editor/fixtures/moth.svg" <<'PY'
from pathlib import Path
import sqlite3
from statistics import median
import subprocess
import sys
from tempfile import TemporaryDirectory

print("edits rows db_B payload_B latest_B save_total_ms last16_ms encode_ms prefix_ms reopen_ms")
for edits in (16, 64, 128, 256, 512):
    with TemporaryDirectory(dir=".") as folder:
        session = Path(folder) / "session"
        output = subprocess.check_output(["./trial", session, sys.argv[1], str(edits)], text=True)
        rows = [line.split() for line in output.splitlines()]
        saves = [int(x) for name, x, *rest in rows if name == "save"]
        probes = [list(map(int, row[1:])) for row in rows if row[0] == "probe"]
        path = session / "ink.db"
        db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
        try:
            count, payload = db.execute("select count(*), sum(length(payload)) from ymo_updates").fetchone()
            latest, = db.execute("select length(payload) from ymo_updates order by seq desc limit 1").fetchone()
            page, = db.execute("pragma page_size").fetchone()
            pages, = db.execute("pragma page_count").fetchone()
            free, = db.execute("pragma freelist_count").fetchone()
        finally:
            db.close()
        if (count != edits + 1 or len(saves) != edits or len(probes) != 5
                or any(p[0] != latest for p in probes) or free or page * pages != path.stat().st_size):
            raise RuntimeError("Unexpected journal counts, snapshot size or page allocation")
        metrics = [sum(saves), median(saves[-16:]), *(median(t) for t in list(zip(*probes))[1:])]
        print(edits, count, page * pages, payload, latest, *(f"{t / 1e6:.4f}" for t in metrics))
PY
