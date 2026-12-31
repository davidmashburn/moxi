#!/usr/bin/env bash
# Optional interop check. Run in a Mojo environment with ../ymo available.
# Set NODE_PATH to use a preinstalled Yjs, otherwise npm must have it cached.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-oracle.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

"${MOJO:-mojo}" build -I "$root/src" -I "${YMO_ROOT:-$root/../ymo}" -I "$here" \
    "$here/oracle.mojo" -o "$work/oracle"
if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-audit --no-fund \
        --prefix "$work" yjs@13.6.33
fi
cp "$here/oracle.cjs" "$work/"
(cd "$work" && node oracle.cjs)
