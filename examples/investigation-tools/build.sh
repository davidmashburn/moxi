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
  --workbench-replay)
    host=native/tests/macos_window_replay.m
    name=workbench-replay
    ;;
  --cohort-replay)
    host=native/tests/macos_window_offscreen_replay.m
    out="$out/cohort-replay"
    mkdir -p "$out/investigation-tools"
    replay=1
    ;;
  *) echo "Usage: $0 [--replay|--workbench-replay|--cohort-replay]" >&2; exit 2 ;;
esac
clang -O2 -Wall -Wextra -Werror -fobjc-arc -fmodules -c "$host" -o "$out/$name.o"
link=(-Xlinker "$out/$name.o" -Xlinker -framework -Xlinker Cocoa)
if [[ "${1:-}" == --cohort-replay ]]; then
  mojo build -I src -I examples "${link[@]}" "$dir/workbench_replay.mojo" -o "$out/moxi-data-workbench"
  exec mojo build -D MOXI_REPLAY=1 -I src -I examples/application-operations "${link[@]}" "$dir/main.mojo" -o "$out/investigation-tools/investigation"
fi
if [[ "$name" == workbench-replay ]]; then
  exec mojo build -I src -I examples "${link[@]}" "$dir/workbench_replay.mojo" -o "$out/$name"
fi
mojo build -D "MOXI_REPLAY=$replay" -I src -I examples/application-operations "${link[@]}" "$dir/main.mojo" -o "$out/$name"
mojo build -D "MOXI_REPLAY=$replay" -I src -I examples/application-operations "${link[@]}" "$dir/tests.mojo" -o "$out/$tests"
