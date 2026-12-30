#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=dist/allocation
mkdir -p "$out"
case "${1:-run}" in
  run) entry=window; source_dir=examples/allocation; host=native/macos_window.m ;;
  check) entry=check; source_dir=tests/allocation; host=native/tests/macos_allocation_probe.m ;;
  oracle) exec mojo run -I src examples/allocation/oracle.mojo ;;
  session) exec mojo run -I src examples/allocation/session_check.mojo ;;
  *) echo "usage: $0 [run|check|oracle|session]" >&2; exit 2 ;;
esac
clang -O2 -fobjc-arc -fmodules -c "$host" -o "$out/$entry.o"
mojo build -I src -I examples/allocation -Xlinker "$out/$entry.o" -Xlinker -framework -Xlinker Cocoa \
  "$source_dir/$entry.mojo" -o "$out/$entry"
exec "$out/$entry"
