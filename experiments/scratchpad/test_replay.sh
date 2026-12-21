#!/usr/bin/env bash
# Run from run.sh with a private temporary directory and a successful replay.
set -euo pipefail
program=$1
trace=$2
tmp=$3
fixture="$tmp/corrupt"
mkdir "$fixture"
cp "$trace"/{events.json,session.json,observations.jsonl} "$fixture/"

expect_failure() {
  local db=$1 message=$2
  if "$program" "$fixture" "$db" > "$tmp/error.log" 2>&1; then
    echo "replay unexpectedly passed ($message)" >&2
    exit 1
  fi
  grep -Fq "$message" "$tmp/error.log" || { cat "$tmp/error.log"; exit 1; }
}

# A direct invocation cannot reuse an old replay or a live workspace.
before=$(cksum < "$tmp/replay.db")
expect_failure "$tmp/replay.db" 'replay requires a new journal path'
test "$before" = "$(cksum < "$tmp/replay.db")"

touch "$tmp/empty.db"
expect_failure "$tmp/empty.db" 'replay requires a new journal path'
test ! -s "$tmp/empty.db"
ln -s "$tmp/unrelated.db" "$tmp/symlink.db"
expect_failure "$tmp/symlink.db" 'replay requires a new journal path'
test ! -e "$tmp/unrelated.db"

# This changes the delivery record without changing any visible state.
sed 's/"to_peer"/"to_host"/' "$trace/observations.jsonl" > "$fixture/observations.jsonl"
expect_failure "$tmp/order.db" 'native replay diverged at event 0'

# Truncating inputs and observations together must still fail.
sed '$d' "$trace/observations.jsonl" > "$fixture/observations.jsonl"
sed 's/,\[[^][]*\]\]$/]/' "$trace/events.json" > "$fixture/events.json"
expect_failure "$tmp/short.db" 'incomplete probe session'
test ! -f "$tmp/short.db"
echo 'PASS occupied paths, symlinks, altered deliveries and paired truncation refused'
