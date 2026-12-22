#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
ymo=${YMO_ROOT:-"$PWD/../ymo"}
mojj=${MOJJ_ROOT:-"$PWD/../mojj"}
mode=${1:-test}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dest=experiments/scratchpad
if [[ $mode == formula ]]; then
  mojo build -O2 -I src -I "$dest" -I "$ymo" -I "$mojj/src" "$dest/formula.mojo" -o "$tmp/formula"
  "$tmp/formula"
  exit
fi
flags=(-std=c11)
if [[ $mode == test || $mode == peers ]]; then flags+=(-DYMO_FAULT_TEST); fi
cc "${flags[@]}" -O2 -Wall -Wextra -Werror -c "$ymo/native/journal.c" -o "$tmp/journal.o"
args=(-I src -I "$dest" -I "$ymo" -I "$mojj/src" -Xlinker "$tmp/journal.o" -Xlinker -lsqlite3)
case $mode in
  peers)
    sync="$ymo/experiments/local_sync"
    cc -std=c11 -O2 -Wall -Wextra -Werror -c "$sync/transport.c" -o "$tmp/transport.o"
    mojo build "${args[@]}" -I "$sync" -Xlinker "$tmp/transport.o" \
      "$dest/peers.mojo" -o "$tmp/peer"
    bash "$dest/test_peers.sh" "$tmp"
    ;;
  test)
    mojo build "${args[@]}" "$dest/test_model.mojo" -o "$tmp/check"
    "$tmp/check" "$tmp"
    "$tmp/check" "$tmp" seed
    cp "$tmp/blocked.db" "$tmp/fork-a.db"
    cp "$tmp/blocked.db" "$tmp/fork-b.db"
    "$tmp/check" "$tmp" fork
    sqlite3 "$tmp/blocked.db" "CREATE TRIGGER fail BEFORE INSERT ON ymo_updates BEGIN SELECT RAISE(ABORT,'blocked'); END"
    "$tmp/check" "$tmp" blocked
    "$tmp/check" "$tmp" prepare
    status=0
    YMO_CRASH=after "$tmp/check" "$tmp" approve || status=$?
    test "$status" = 77
    "$tmp/check" "$tmp" retry
    mojo run -I "$ymo" -I "$mojj/src" "$dest/test_transitions.mojo"
    mojo run -I src -I "$dest" "$dest/test_panel.mojo"
    ;;
  bench)
    mojo build -O2 "${args[@]}" "$dest/perf.mojo" -o "$tmp/bench"
    "$tmp/bench" "$tmp/bench.db"
    ;;
  replay|replay-test)
    trace=${2:-"$dest/fixture"}
    mojo build "${args[@]}" "$dest/replay.mojo" -o "$tmp/replay"
    "$tmp/replay" "$trace" "$tmp/replay.db"
    if [[ $mode == replay-test ]]; then
      bash "$dest/test_replay.sh" "$tmp/replay" "$trace" "$tmp"
    fi
    ;;
  native|probe|build)
    window=native/macos_window.m
    if [[ $mode == probe ]]; then
      window=native/tests/macos_scratchpad_probe.m
      if [[ -n ${MOXI_LIFECYCLE_CAPTURE_DIR:-} ]]; then
        mkdir -p "$MOXI_LIFECYCLE_CAPTURE_DIR"
      fi
      args+=(-D SCRATCHPAD_PROBE=1)
      db="$tmp/test.db"
      trace="$tmp"
      if [[ -n ${2:-} ]]; then
        trace=$2
        mkdir "$trace"
      fi
    else
      mkdir -p dist
      db=${2:-"$PWD/dist/scratchpad.db"}
    fi
    clang -O2 -fobjc-arc -fmodules -DMOXI_SINGLE_PRESS_SHORTCUTS=1 -c "$window" -o "$tmp/window.o"
    clang -O2 -fobjc-arc -fmodules -c native/macos_text.m -o "$tmp/text.o"
    mojo build "${args[@]}" -Xlinker "$tmp/window.o" -Xlinker "$tmp/text.o" \
        -Xlinker -framework -Xlinker Cocoa -Xlinker -framework -Xlinker CoreText \
        "$dest/native.mojo" -o "$tmp/pad"
    if [[ $mode == build ]]; then
      mv "$tmp/pad" dist/scratchpad
    elif [[ $mode == probe ]]; then
      "$tmp/pad" "$db" "$trace"
      # Read an older prefix after Reset. No window, writes or reseeding.
      before=$(cksum < "$db")
      "$tmp/pad" "$db" --inspect 3 | grep -Fx '{"head":4,"revision":3,"document":[1,2,7,4,5,"sum of square"],"sum":19,"mean":3.8,"mean_of_squares":19,"maximum":7,"sum_of_squares":95}'
      "$tmp/pad" "$db" --inspect | grep -Fx '{"head":4,"revision":4,"document":[1,2,3,4,5],"sum":15,"mean":3,"mean_of_squares":11,"maximum":5,"sum_of_squares":null}'
      for rev in "" 0 5 2x 03; do
        if "$tmp/pad" "$db" --inspect "$rev" >"$tmp/bad-revision" 2>&1; then exit 1; fi
      done
      if "$tmp/pad" "$tmp/missing.db" --inspect >"$tmp/missing" 2>&1; then exit 1; fi
      if (cd "$tmp" && ./pad --inspect) >"$tmp/missing-path" 2>&1; then exit 1; fi
      test ! -e "$tmp/--inspect"
      test ! -e "$tmp/missing.db"
      test "$before" = "$(cksum < "$db")"
      echo "PASS read-only history and missing or invalid revision refusal"
      # A second session exits immediately after approval, before Reopen.
      "$tmp/pad" "$tmp/restart.db" "$tmp" close
      "$tmp/pad" "$tmp/restart.db" "$tmp" restore
      "$tmp/pad" "$tmp/pair.db" "$tmp" author &
      author=$!
      result=0
      "$tmp/pad" "$tmp/pair.db" "$tmp" peer || result=$?
      wait "$author"
      exit "$result"
    else
      "$tmp/pad" "$db" "${@:3}"
    fi
    ;;
  *) echo 'expected test, peers, bench, build, native, probe, formula, replay or replay-test' >&2; exit 2 ;;
esac
