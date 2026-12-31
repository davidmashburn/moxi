#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 0 && ( $# != 1 || $1 != --yjs ) ]]; then
    echo 'usage: filtered.sh [--yjs]' >&2
    exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-filtered.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I src \
    -I "${YMO_ROOT:-../ymo}" -I experiments/ink_collab \
    experiments/ink_collab/filtered_test.mojo -o "$work/filtered"
nice -n 15 "$work/filtered" "$@" | tee "$work/report"
if [[ $# == 1 ]]; then
    if [[ -z ${NODE_PATH:-} ]]; then
        npm install --offline --ignore-scripts --no-audit --no-fund --logs-max=0 \
            --prefix "$work" yjs@13.6.33
    fi
    cp experiments/ink_collab/filtered.cjs "$work/"
    (cd "$work" && node filtered.cjs)
fi
