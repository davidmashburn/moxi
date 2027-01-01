#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-catchup.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-fund --no-audit --logs-max=0 \
        --prefix "$work" yjs@13.6.33
fi
cp catchup.cjs "$work/"
nice -n 18 node "$work/catchup.cjs"
