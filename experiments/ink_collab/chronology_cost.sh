#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/studio.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-chronology-cost.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
stage_studio_modules "$work"
cp "$here/chronology.mojo" "$here/chronology_cost.mojo" "$work/"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" \
    -I "$root/examples/mobile/vector-editor" -I "$root/examples/mobile" \
    -I "$work" -I "${YMO_ROOT:-$root/../ymo}" "$work/chronology_cost.mojo" -o "$work/trial"
uptime
nice -n 15 "$work/trial" | tee "$work/samples" | grep -v '^time '
uptime
python3 - "$work/samples" <<'PY'
import statistics
import sys

groups = {}
with open(sys.argv[1]) as f:
    for row in f:
        if row.startswith("time "):
            policy, n, stride, count, *ns = map(int, row.split()[1:])
            groups.setdefault((n, stride, policy, count), []).append(ns)
assert len(groups) == 11
print("paints stride policy named_managers write_ms undo17_ms redo17_ms branch_ms")
for (n, stride, policy, count), rows in sorted(groups.items()):
    assert len(rows) == 3
    print(n, stride, ("shared", "command", "run")[policy], count,
          *(round(statistics.median(values)/1e6, 3) for values in zip(*rows)))
PY
