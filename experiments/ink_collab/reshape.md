# Two artists reshaping the same wing

**For a fixed contour, share one value per named knot.** Moving the wing
tip and moving the lower bend both survived when each knot owned its anchor
and both handles. With one value for the whole path, one artist's gesture
vanished even though the artists touched different knots.

When both artists edited the tip, both layouts selected one complete
gesture. Swapping client IDs reversed which gesture survived. The higher
ID won in these concurrent first writes. Client IDs convey no artistic
priority. For a shared editor, keep both same-knot alternatives available
for review. This trial does not implement that recovery.

## What the trial checked

The base is the unmodified 19-path moth SVG. The fixture guard verifies
both upper wings before assigning the names `tip` and `bend` to knots 1
and 2 of the left wing. A translated the tip and both handles by
(−12.5, −31.25). B either translated the bend by (−27.75, +14.5) or
halved both tip handles around their original anchor. Combining the new
tip with B's absolute control points would have changed the tangent.

Each artist used Ink's `Studio.edit_knot` offline. Two ymo documents
exchanged Yjs v1 updates in opposite arrival orders. Both layouts use
`encode_bezier` frames in map byte values, either the four-knot contour
or a single knot retaining both handles and outgoing segment kind. Each
peer already has the base. No fixture bytes are included in the updates.

All eight runs produced matching peer SVGs. The check reopens the output
in Ink, compares all four expected knots including handles, restores just
the expected edits and compares the entire canonical SVG against the base.

## Measurements

One macOS arm64 run with Mojo 1.1.0 (8189361e), Moxi `ef3d4c45` and ymo
`6e3be01`. Each row covers two runs. The paired columns show A as client
1 and then client 2. B has the other ID.

| Value | Edits | Surviving gestures | A / B update bytes | Merged update bytes | Mean apply µs, A as 1 / 2 |
|---|---|---|---:|---:|---:|
| Path | Separate | B / A | 193 / 193 | 223 | 179.99 / 21.27 |
| Path | Same tip | B / A | 193 / 193 | 223 | 198.38 / 21.54 |
| Knot | Separate | Both / both | 108 / 109 | 215 | 9.84 / 27.13 |
| Knot | Same tip | B / A | 108 / 108 | 137 | 64.77 / 23.80 |

Each mean times 100 applications of B's update to fresh receivers already
holding A's update, after one warmup. This excludes setup, serialization,
Ink projection, network and rendering. The per-process maximum resident
set was 11,452,416 bytes for path and 11,419,648 for knot, including the
runtime, fixture and verification. Timing varied widely. These measurements
do not establish a speed or memory advantage.

The named knots apply only to this verified base with fixed topology.
Insertions, splits, deletion, reversal, topology conflicts, larger paths,
undo, persistence and visual judgment of the combined shape remain untested.
Reopening verifies geometry, not aesthetic quality.

## Run

From the repository root in the Mojo environment with ymo checked out
next to Moxi, build once and run the two modes separately.

```sh
work=$(mktemp -d)
mojo build -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab \
  experiments/ink_collab/reshape.mojo -o "$work/reshape"
/usr/bin/time -l "$work/reshape" path
/usr/bin/time -l "$work/reshape" knot
unlink "$work/reshape"
rmdir "$work"
```
