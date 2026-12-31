#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-mail-cost.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/mail_cost.mojo" -o "$work/trial"
for pass in 1 2; do
mkdir "$work/run"
cd "$work/run"
uptime
nice -n 15 ../trial "$root/examples/vector_editor/fixtures/moth.svg" > samples
uptime
python3 - <<'PY'
import math
import pathlib
import sqlite3
import statistics

rows = [line.split() for line in pathlib.Path("samples").read_text().splitlines()]
def times(kind, n):
    return sorted(int(row[2]) / 1000 for row in rows if row[0] == kind and int(row[1]) == n)

def median(data):
    return round(statistics.median(data), 1)

db = sqlite3.connect("file:room/sender-1.db?mode=ro", uri=True)
sizes = [0] + [r[0] for r in db.execute("SELECT length(payload) FROM ymo_updates ORDER BY seq")]
assert len(sizes) == 513
print("Times in us. Head, previous, frame B, payload sum B, first, next, idle median/p95/max, paced median/max, last 12 sends median, local seq")
for row in rows:
    if row[0] != "poll":
        continue
    n, prev, first, duplicate, saved = map(int, row[1:])
    idle = times("idle", n)
    paced = times("paced", n)
    send = [v for i in range(max(2, n - 11), n + 1) for v in times("send", i)]
    assert len(idle) == 128 and len(paced) == 12
    print(n, prev, sizes[n], sum(sizes[:n+1]), round(first/1000, 1), round(duplicate/1000, 1),
          median(idle), round(idle[math.ceil(len(idle)*0.95)-1], 1), round(max(idle), 1),
          median(paced), round(max(paced), 1), median(send) if send else "-", saved)
db.close()
for path in sorted(pathlib.Path(".").rglob("*.db")):
    with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as check:
        print(path.name, path.stat().st_size, "B, rows", check.execute("SELECT count(*) FROM ymo_updates").fetchone()[0])
print("trial files incl. binary, B", sum(p.stat().st_size for p in pathlib.Path("..").rglob("*") if p.is_file()))
print("sender/reader update sizes", [(r[1],r[2],r[3]) for r in rows if r[0]=="updates"])
PY
cd "$work"
rm -rf -- "$work/run"
done
