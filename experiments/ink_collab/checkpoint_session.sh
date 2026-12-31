#!/usr/bin/env bash
# Run the test in isolation, or copy a trusted session to a new directory.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
fixture=$root/examples/vector_editor/fixtures/moth.svg
if [[ $# == 3 && $1 == copy ]]; then
    python3 - "$2" "$3" <<'PY'
from pathlib import Path
import sys

source, output = map(Path, sys.argv[1:])
if not source.is_dir() or output.exists() or source.resolve() in output.resolve().parents:
    raise SystemExit("Use an existing source and a new output outside the source")
PY
elif [[ $# != 1 || $1 != test ]]; then
    echo 'Usage: checkpoint_session.sh test | copy existing-session new-directory' >&2
    exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-checkpoint.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/checkpoint_session.mojo" -o "$work/trial"
if [[ $1 == copy ]]; then
    "$work/trial" "$fixture" "$@"
    exit
fi
cd "$work"
./trial "$fixture" seed
python3 - "$fixture" <<'PY'
from pathlib import Path
from statistics import median
import sqlite3
import subprocess
import sys

trial = ["./trial", sys.argv[1]]
original = Path("cases/long")
output = Path("cases/checkpoint")

def contents(folder):
    return {p.name: p.read_bytes() for p in folder.iterdir()}

before = contents(original)
subprocess.run([*trial, "copy", original, output], check=True)
if contents(original) != before or not (output / "COMPLETE").is_dir():
    raise RuntimeError("Copy changed the source or did not finish")
for folder, expected in ((original, 513), (output / "session", 1)):
    path = folder / "ink.db"
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
    try:
        rows, = db.execute("select count(*) from ymo_updates").fetchone()
        latest, = db.execute("select length(payload) from ymo_updates order by seq desc limit 1").fetchone()
    finally:
        db.close()
    if rows != expected:
        raise RuntimeError("Unexpected journal length")
    print(folder, "rows", rows, "db_bytes", path.stat().st_size, "latest_bytes", latest)

# Both journals are disposable test data. The copy command never edits its source.
out = subprocess.check_output([*trial, "bench"], text=True)
times = [int(value) for status, value in map(str.split, out.splitlines()) if status == "save_ns"]
if len(times) != 32:
    raise RuntimeError("Incomplete edit trial")
print("Median save ms, 16 more edits each", median(times[:16]) / 1e6, median(times[16:]) / 1e6)
print("PASS verified checkpoint, independent offline copies, approval reset, conflict restore and new edits")
PY
