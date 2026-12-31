#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 2 || ( $1 != replay && $1 != build ) || ! $2 || -e $2 || -L $2 ]]; then
  echo 'Usage: live.sh build NEW_DIRECTORY | replay NEW_CAPTURE_DIRECTORY' >&2
  exit 2
fi
if [[ $(uname -s) != Darwin ]]; then echo 'This trial uses AppKit.' >&2; exit 2; fi
dest=experiments/ink_collab
ymo=${YMO_ROOT:-"$PWD/../ymo"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
args=(-j 1 -O1 -I src -I "$dest" -I "$ymo" -I experiments/scratchpad)
window=native/macos_window.m
if [[ $1 == replay ]]; then
  window="$dest/host/tests/macos_pointer_probe.m"
  args+=(-D ASSERT=all -D INK_REPLAY=1)
fi
cc -std=gnu11 -Wall -Wextra -Werror -c "$dest/host/posix_file_lock.c" -o "$work/lock.o"
cc -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
clang -O2 -fobjc-arc -fmodules -DMOXI_SINGLE_PRESS_SHORTCUTS=1 -c "$window" -o "$work/window.o"
clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$work/text.o"
mojo build "${args[@]}" -Xlinker "$work/lock.o" -Xlinker "$work/journal.o" -Xlinker -lsqlite3 \
  -Xlinker "$work/window.o" -Xlinker "$work/text.o" \
  -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
  "$dest/live_native.mojo" -o "$work/artist"
mkdir -- "$2"
if [[ $1 == build ]]; then
  cp "$work/artist" "$2/artist"
  echo "Built $2/artist. Run it from the Moxi root."
  exit 0
fi

python3 "$dest/live_probe.py" "$work/artist" "$2"
