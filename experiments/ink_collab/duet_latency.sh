#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-duet-cost.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
cd "$root"
git archive 285208cc experiments/ink_collab | tar -x -C "$work"
for path in src native tests experiments/scratchpad; do
    ln -s "$root/$path" "$work/$path"
done
dest="$work/experiments/ink_collab"
cp "$here/duet_latency.mojo" "$dest/"
python3 "$here/duet_latency_stage.py" "$dest"
cd "$work"
nice -n 18 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I src -I "$ymo" \
    -I experiments/scratchpad -I "$dest" "$dest/duet_latency.mojo" -o "$work/trial"
nice -n 18 "$work/trial"
