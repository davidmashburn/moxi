#!/usr/bin/env bash
# Fault injection is linked into this test executable only.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-persistence.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
"${CC:-cc}" -std=c11 -DYMO_FAULT_TEST -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/persistence_test.mojo" -o "$work/trial"
cd "$work"
unset YMO_CRASH
printf 'unrelated' > other
./trial other refuse
test "$(cat other)" = unrelated
mkdir existing
./trial existing refuse
test ! -e existing/ink.db
# Use the real marker and base to reach the expected-identity SQLite open.
./trial hot seed
mkdir marked
cp hot/base.svg hot/ink-moth-v1.id marked/
./trial marked refuse
test ! -e marked/ink.db
python3 - <<'PY'
import sqlite3

db = sqlite3.connect("marked/ink.db")
db.execute("create table unrelated (value text)")
db.close()
PY
cp marked/ink.db unrelated.db
./trial marked refuse
cmp marked/ink.db unrelated.db

# An ordinary small transaction may leave every dirty page in memory until
# COMMIT. Force uncommitted pages to disk, then exit without closing SQLite.
status=0
python3 - <<'PY' || status=$?
import os
import sqlite3

db = sqlite3.connect("hot/ink.db")
db.executescript("""
    PRAGMA journal_mode=DELETE;
    PRAGMA synchronous=FULL;
    PRAGMA cache_size=8;
    PRAGMA cache_spill=ON;
    BEGIN IMMEDIATE;
    UPDATE ymo_updates SET payload=zeroblob(1048576) WHERE seq=1;
""")
if db.total_changes != 1:
    raise RuntimeError("Expected one disposable snapshot")
os._exit(77)
PY
test "$status" = 77
test -s hot/ink.db-journal
cp hot/ink.db dirty.db
cp hot/ink.db-journal dirty.journal
./trial hot refuse-read
cmp hot/ink.db dirty.db
cmp hot/ink.db-journal dirty.journal
./trial hot offline
test ! -e hot/ink.db-journal
./trial hot read-offline
./trial hot merge
./trial hot connected

for point in before after; do
    ./trial "$point" seed
    status=0
    YMO_CRASH=$point ./trial "$point" merge || status=$?
    if [[ $status != 77 ]]; then
        echo "Expected $point-COMMIT exit 77, saw $status" >&2
        exit 1
    fi
    if [[ $point == before ]]; then
        ./trial "$point" offline
        ./trial "$point" merge
    fi
    ./trial "$point" connected
done
cp before/ink.db after/ink.db
./trial after refuse
echo "PASS Ink sessions: offline and connected reopen, stale writers, conflicts, approval reset, missing and unrelated databases, read-only refusal, hot rollback recovery, both commit faults"
