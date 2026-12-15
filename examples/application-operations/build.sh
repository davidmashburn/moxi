#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then
  exec pixi run --locked --manifest-path "${MOXI_PIXI_MANIFEST:-$PWD/pixi.toml}" bash "$PWD/examples/application-operations/build.sh" "$@"
fi
dir=examples/application-operations
out=dist/application-operations
mkdir -p "$out"
host=native/macos_window.m
name=notebook
replay=0
if [[ ${1:-} == --replay ]]; then host=native/tests/macos_window_replay.m; name=notebook-replay; replay=1; fi
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c "$host" -o "$out/$name.o"
mojo build -D "MOXI_REPLAY=$replay" -I src -Xlinker "$out/$name.o" -Xlinker -framework -Xlinker Cocoa "$dir/main.mojo" -o "$out/$name"
