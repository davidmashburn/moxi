#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-late-publish.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
# Isolate the sender. Dispatch still saves through Live. Queue its publish request
# instead of blocking the event loop and expose Mailbox's existing append path.
python3 - "$here" "$work" <<'PY'
from pathlib import Path
import sys
src, dst = map(Path, sys.argv[1:])

def stage(name, edits):
    text = (src / name).read_text()
    for before, after in edits:
        if text.count(before) != 1:
            raise SystemExit(f"Review {name} before staging delayed publication.")
        text = text.replace(before, after)
    (dst / name).write_text(text)

stage("mailbox.mojo", [
    ("    var published: Int\n", "    var published: Int\n    var deferred: Int\n"),
    ("        self.published = owner.head()\n", "        self.published = owner.head()\n        self.deferred = 0\n"),
    ("        var frame = self._route.encode_if_fits(source)\n", ""),
    ("        if self._read_only:\n", """        self.deferred += 1
        return True

    @no_inline
    def append_prepared(mut self, frame: List[UInt8]) raises -> Bool:
        if self._read_only:
"""),
])
for name in ["live.mojo", "sharing.mojo", "late_publish.mojo"]:
    stage(name, [])
PY
"${CC:-cc}" -std=c11 -DYMO_FAULT_TEST -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$work" -I "$root/src" -I "$ymo" -I "$here" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$work/late_publish.mojo" -o "$work/trial"
cd "$work"
unset YMO_CRASH
./trial "$root/examples/vector_editor/fixtures/moth.svg"
