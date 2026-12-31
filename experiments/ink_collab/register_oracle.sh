#!/usr/bin/env bash
# Optional local V1 exchange, following oracle.sh. No registry access.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-register.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

if [[ -z ${NODE_PATH:-} ]]; then
    npm install --offline --ignore-scripts --no-audit --no-fund --no-save \
        --package-lock=false --prefix "$work" yjs@13.6.33
fi
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all \
    -I "$root/src" -I "${YMO_ROOT:-$root/../ymo}" -I "$here" \
    "$here/register_oracle.mojo" -o "$work/register_oracle"
cp "$here/register_oracle.cjs" "$work/"
(cd "$work" && node register_oracle.cjs)
