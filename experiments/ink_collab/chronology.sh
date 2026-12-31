#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
source "$here/studio.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-chronology.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
stage_studio_modules "$work"
cp "$here/chronology.mojo" "$work/"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" \
    -I "$root/examples/mobile/vector-editor" -I "$root/examples/mobile" \
    -I "$work" -I "${YMO_ROOT:-$root/../ymo}" "$work/chronology.mojo" -o "$work/trial"
nice -n 15 "$work/trial"
