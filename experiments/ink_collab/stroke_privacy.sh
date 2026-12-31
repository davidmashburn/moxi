#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-stroke-privacy.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 18 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I src \
    -I "${YMO_ROOT:-../ymo}" -I experiments/ink_collab \
    experiments/ink_collab/stroke_privacy.mojo -o "$work/trial"
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-audit --no-fund --logs-max=0 \
        --prefix "$work" yjs@13.6.33
fi
cp experiments/ink_collab/stroke_privacy.cjs "$work/"
(cd "$work" && nice -n 18 ./trial && nice -n 18 node stroke_privacy.cjs)
