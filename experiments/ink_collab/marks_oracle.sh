#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-mark-oracle.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I src \
    -I "${YMO_ROOT:-../ymo}" -I experiments/ink_collab \
    experiments/ink_collab/marks_oracle.mojo -o "$work/marks"
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-audit --no-fund --logs-max=0 \
        --prefix "$work" yjs@13.6.33
fi
cp experiments/ink_collab/marks_oracle.cjs "$work/"
(cd "$work" && nice -n 15 node marks_oracle.cjs)
