#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-relay.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 19 "${MOJO:-mojo}" build -O1 -j 1 -D ASSERT=all -I src -I "${YMO_ROOT:-../ymo}" \
    -I experiments/ink_collab experiments/ink_collab/relay.mojo -o "$work/relay"
cp experiments/ink_collab/{relay.py,relay.cjs,relay_heads.cjs,relay_receipt.py,relay_publish.py} "$work/"
cd "$work"
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-fund --no-audit --logs-max=0 \
        --prefix "$PWD" yjs@13.6.33
fi
nice -n 19 python3 relay.py
nice -n 19 node relay.cjs
nice -n 19 node relay_heads.cjs
nice -n 19 python3 relay_receipt.py
nice -n 19 python3 relay_publish.py
