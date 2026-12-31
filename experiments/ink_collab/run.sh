#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest=experiments/ink_collab
ymo=${YMO_ROOT:-"$PWD/../ymo"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
args=(-O1 -I src -I "$dest" -I "$ymo" -I experiments/scratchpad)
case ${1:-test} in
  test)
    for test in policy_test replica_test replica_stress moth_test moth_scene_test session_test binding_test workspace_test; do
      mojo build "${args[@]}" -D ASSERT=all "$dest/$test.mojo" -o "$work/$test"
      "$work/$test"
    done
    ;;
  native|build|replay)
    if [[ $(uname -s) != Darwin ]]; then echo 'The window requires macOS.' >&2; exit 2; fi
    window=native/macos_window.m
    if [[ $1 == replay ]]; then
      window=native/tests/macos_scratchpad_probe.m
      args+=(-D INK_REPLAY=1)
      export MOXI_LIFECYCLE_CAPTURE_DIR=${2:-$work/frames}
      mkdir "$MOXI_LIFECYCLE_CAPTURE_DIR"
    fi
    clang -O2 -fobjc-arc -fmodules -DMOXI_SINGLE_PRESS_SHORTCUTS=1 -c "$window" -o "$work/window.o"
    clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$work/text.o"
    mojo build "${args[@]}" -Xlinker "$work/window.o" -Xlinker "$work/text.o" \
      -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
      "$dest/native.mojo" -o "$work/ink"
    if [[ $1 == build ]]; then
      echo 'Built the interactive Ink collaboration window.'
    else
      "$work/ink"
    fi
    ;;
  *) echo 'Usage: run.sh [test|native|build|replay [new-capture-directory]]' >&2; exit 2 ;;
esac
