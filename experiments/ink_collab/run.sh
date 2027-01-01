#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dest=experiments/ink_collab
ymo=${YMO_ROOT:-"$PWD/../ymo"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
args=(-j 1 -O1 -I src -I "$dest" -I "$ymo" -I experiments/scratchpad)
case ${1:-test} in
  test)
    for test in policy_test replica_test replica_stress moth_test moth_scene_test session_test binding_test workspace_test pins_test; do
      mojo build "${args[@]}" -D ASSERT=all "$dest/$test.mojo" -o "$work/$test"
      "$work/$test"
    done
    ;;
  native|build|replay|export)
    if [[ $1 == export ]]; then
      if [[ $# != 3 || ! -d "$2" || -e "$3" ]]; then
        echo "Expected an existing session directory and a new export path." >&2
        exit 2
      fi
    elif [[ $1 == build && $# == 2 && ( -z $2 || -e $2 || -L $2 ) ]]; then
      echo 'The build destination must be a new directory.' >&2
      exit 2
    elif [[ $# -gt 2 ]]; then
      echo 'Too many arguments.' >&2
      exit 2
    fi
    if [[ $(uname -s) != Darwin ]]; then echo 'The window requires macOS.' >&2; exit 2; fi
    window=native/macos_window.m
    if [[ $1 == replay ]]; then
      window=$dest/host/tests/color_review_probe.m
      args+=(-D INK_REPLAY=1)
      export MOXI_LIFECYCLE_CAPTURE_DIR=${2:-$work/frames}
      mkdir "$MOXI_LIFECYCLE_CAPTURE_DIR"
    fi
    cc -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
    args+=(-Xlinker "$work/journal.o" -Xlinker -lsqlite3)
    clang -O2 -fobjc-arc -fmodules -DMOXI_SINGLE_PRESS_SHORTCUTS=1 -c "$window" -o "$work/window.o"
    clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$work/text.o"
    mojo build "${args[@]}" -Xlinker "$work/window.o" -Xlinker "$work/text.o" \
      -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
      "$dest/native.mojo" -o "$work/ink"
    if [[ $1 == build ]]; then
      if [[ $# == 2 ]]; then
        mkdir -- "$2"
        cp "$work/ink" "$2/ink"
        echo "Built $2/ink. Run it from the Moxi root."
      else
        echo 'Built the interactive Ink collaboration window.'
      fi
    elif [[ $1 == replay ]]; then
      "$work/ink" window "$work/session"
      "$work/ink" export "$work/session" "$work/export"
      cmp "$work/export/a.svg" "$work/export/b.svg"
    elif [[ $1 == export ]]; then
      "$work/ink" export "$2" "$3"
    else
      "$work/ink" window "${2:-}"
    fi
    ;;
  *) echo 'Usage: run.sh [test|native [session]|build [new-directory]|replay [new-capture-directory]|export session new-directory]' >&2; exit 2 ;;
esac
