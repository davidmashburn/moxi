#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if ! command -v mojo >/dev/null; then
  exec pixi run --locked --manifest-path "${MOXI_PIXI_MANIFEST:-$PWD/pixi.toml}" bash "$PWD/examples/investigation-tools/build.sh" "$@"
fi
dir=examples/investigation-tools
out=dist/investigation-tools
mkdir -p "$out"
mojo --version
clang --version
host=native/macos_window.m
name=investigation
replay=0
tests=model-tests
case "${1:-}" in
  "") ;;
  --replay)
    host=native/tests/macos_window_replay.m
    name=investigation-replay
    replay=1
    tests=model-replay-tests
    ;;
  *) echo "Usage: $0 [--replay]" >&2; exit 2 ;;
esac
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c "$host" -o "$out/$name.o"
mojo build -D "MOXI_REPLAY=$replay" -I src -I examples/application-operations -Xlinker "$out/$name.o" -Xlinker -framework -Xlinker Cocoa "$dir/main.mojo" -o "$out/$name"
mojo build -D "MOXI_REPLAY=$replay" -I src -I examples/application-operations -Xlinker "$out/$name.o" -Xlinker -framework -Xlinker Cocoa "$dir/tests.mojo" -o "$out/$tests"
