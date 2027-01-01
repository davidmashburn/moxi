#!/usr/bin/env bash
# Instrument the actual pair of full sends in a disposable Duet module.
set -euo pipefail
cd "$(dirname "$0")/../.."
here=experiments/ink_collab
if [[ $# -gt 1 || ( $# -gt 0 && $1 != --cost ) ]]; then
    echo "Usage: $0 [--cost]" >&2
    exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/ink-duet-wire.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
ulimit -c 0
python3 - "$here/duet.mojo" "$work/wire_model.mojo" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
for anchor, addition in (
    ("from marks import Strokes", "from duet_wire_filter import Outbound, RAW\nfrom std.time import perf_counter_ns"),
    ("struct Duet(Movable):", "    var timed: Bool\n    var elapsed: Int\n    var size: Int\n    var mode: Int\n    var outgoing: List[Outbound]\n    var sent: List[List[UInt8]]"),
    ("        self._serial = 0", "        self.timed = False\n        self.elapsed = 0\n        self.size = 0\n        self.mode = RAW\n        self.outgoing = [Outbound(), Outbound()]\n        self.sent = List[List[UInt8]]()"),
    ("    def _exchange(mut self) raises:", "        var started = Int(perf_counter_ns()) if self.timed else 0"),
    ("        self._artists[SECOND].strokes.receive(left)", """        if self.timed:
            self.elapsed = Int(perf_counter_ns()) - started"""),
):
    if source.count(anchor + "\n") != 1:
        raise SystemExit("Review Duet's send boundary before running.")
    source = source.replace(anchor + "\n", anchor + "\n" + addition + "\n")
sends = """        var left = self._artists[FIRST].strokes.update()
        var right = self._artists[SECOND].strokes.update()"""
if source.count(sends) != 1:
    raise SystemExit("Review Duet's paired encodes.")
source = source.replace(sends, """        var left: List[UInt8]
        var right: List[UInt8]
        try:
            left = self.outgoing[FIRST].send(self._artists[FIRST].strokes, self.mode)
            right = self.outgoing[SECOND].send(self._artists[SECOND].strokes, self.mode)
        except err:
            self.linked = False
            raise Error(String(err))
        self.size = len(left) + len(right)
        if not self.timed:
            self.sent.append(left.copy())
            self.sent.append(right.copy())""")
if source.count(".strokes.receive(") != 2:
    raise SystemExit("Review additional exchange paths.")
Path(sys.argv[2]).write_text(source)
PY
nice -n 19 "${MOJO:-mojo}" build -O1 -j 1 -D ASSERT=all -I src -I "${YMO_ROOT:-../ymo}" \
    -I "$here" -I "$work" "$here/duet_wire.mojo" -o "$work/check"
nice -n 19 "$work/check"
if [[ $# == 0 ]]; then
    exit
fi
for fixture in small lines dots; do
    for mode in raw gc mirror; do
        if [[ $(uname -s) == Darwin ]]; then
            /usr/bin/time -l nice -n 19 "$work/check" "$fixture" "$mode" 2>"$work/resources" || {
                cat "$work/resources" >&2
                exit 1
            }
            grep 'maximum resident set size' "$work/resources" || true
        else
            nice -n 19 "$work/check" "$fixture" "$mode"
        fi
    done
done
