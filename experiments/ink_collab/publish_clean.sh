#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-publication.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
# Only replace the encoder in a disposable mailbox. Both modes use the
# same persistence, dispatch, journal admission and readback checks.
cp "$here"/{live,publish_clean}.mojo "$work/"
sed '
    /var _read_only: Bool/a\
    var clean: Bool
    /self\._read_only = read_only/a\
        self.clean = False
    /var frame = self\._route\.encode_if_fits(source)/c\
        var frame: List[UInt8]\
        if self.clean:\
            var scratch = Replica(source._doc.store.client_id)\
            scratch.receive(source.update())\
            frame = self._route.encode_if_fits(scratch)\
        else:\
            frame = self._route.encode_if_fits(source)
' "$here/mailbox.mojo" > "$work/mailbox.mojo"
grep -q 'scratch.receive(source.update())' "$work/mailbox.mojo"
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" \
    -I "$work" -I "$here" -Xlinker "$work/journal.o" -Xlinker -lsqlite3 \
    "$work/publish_clean.mojo" -o "$work/trial"
cd "$work"
nice -n 15 ./trial "$root/examples/vector_editor/fixtures/moth.svg"
