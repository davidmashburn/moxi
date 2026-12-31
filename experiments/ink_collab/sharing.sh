#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
ymo=${YMO_ROOT:-$root/../ymo}
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-sharing.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
# One staged event loop, with its send guard bypassed only for the control.
python3 - "$here/live.mojo" "$work/guarded_live.mojo" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
for anchor, addition in (
    ("from mailbox import Mailbox", "from sharing import Grant, STOPPED"),
    ("struct Live:", "    var grant: Grant\n    var one_time_control: Bool"),
    ("        self.member = member", "        self.grant = Grant()\n        self.one_time_control = False"),
    ("    def _publish(mut self) raises -> Bool:", """        if not self.one_time_control and not self.grant.allows(self._mail, self.member, self.generation):
            if self.online:
                self.generation += 1
            self.online = False
            self.grant.cancel()
            self.w.status = STOPPED
            return False"""),
):
    if source.count(anchor + "\n") != 1:
        raise SystemExit("Live changed. Review the trial insertion point.")
    source = source.replace(anchor + "\n", anchor + "\n" + addition + "\n")
if source.count("self._mail.publish_if_fits(") != 1:
    raise SystemExit("Review Live publication sites.")
Path(sys.argv[2]).write_text(source)
PY
"${CC:-cc}" -std=c11 -c "$ymo/native/journal.c" -o "$work/journal.o"
nice -n 15 "${MOJO:-mojo}" build -j 1 -O1 -D ASSERT=all -I "$root/src" -I "$ymo" -I "$here" -I "$work" \
    -Xlinker "$work/journal.o" -Xlinker -lsqlite3 "$here/sharing_test.mojo" -o "$work/trial"
cd "$work"
./trial "$root/examples/vector_editor/fixtures/moth.svg"
