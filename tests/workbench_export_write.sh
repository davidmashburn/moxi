#!/usr/bin/env bash
# Standalone regression: requires clang and Mojo on PATH; no pixi invocation.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/moxi-export-write.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export TMPDIR="$scratch/"
clang -Wall -Wextra -Werror -c "$root/tests/workbench_export_write_host.c" -o "$scratch/host.o"
link=(-Xlinker "$scratch/host.o")
if [ "$(uname -s)" = Linux ]; then link+=(-Xlinker -ldl); fi
mojo build -I "$root/src" "${link[@]}" \
    "$root/tests/workbench_export_write.mojo" -o "$scratch/test"
"$scratch/test"
