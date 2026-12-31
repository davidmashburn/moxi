# How far back does a tile need to replay?

**Restore the last checkpoint strictly before the earliest changed stroke
on each affected tile.** Regenerate the later checkpoints while replaying
the suffix. Retain the ordered records. An old undo can still force a
complete rebuild, even with frequent snapshots.

[The trial](checkpoints.mojo) continues the [two-stroke experiment](raster.md)
with [RasterImage](coverage.md) as the reference renderer. It matched an
untiled full replay **after all 76 deliveries**, including reversed delivery,
duplicates, undo before insertion and strokes crossing a tile boundary.

## Counterexamples

A blue vertical stroke with ID 10 arrived after ID 32. The left tile had
already cached the drawing through IDs 8, 16 and 24. Restoring the stale
prefix through 16 and replaying the remainder missed **52 pixels**. Painting
the missing stroke on top still left **11 wrong crossings** with red lines
that should have been painted later. Restoring prefix 8 and rebuilding
only the left tile checked 24 slots, drew 18 lines, took 996 major-axis
steps and rewrote two checkpoints. The right tile needed no work.

Drawing directly into unpadded tiles also failed. A red line runs from
(8, 8) to (120, 8). At column 63 the left tile clipped it to an endpoint
with alpha 64 instead of the full image's 128. A one-column margin on each
side moved this artificial endpoint outside the visible tile. Only the
central 64 columns participate in the comparison. The margin is sufficient
for these integer horizontal and vertical lines. Diagonals, other brushes
and wider strokes would need separate seam tests.

## Work and storage

Each run delivers 38 events to a transparent 128 × 64 image. The forward
sequence inserts IDs 1–32 except 10, then delivers 10 twice, removes 1
twice, redelivers 1 and removes 17 and 10. The second run reverses every
event. A removal permanently suppresses its ID. A duplicate does zero
cache work. Each ID specifies immutable geometry and color, so the cache
stores one state byte per ID. An independent oracle derives membership
from the received events, paints all surviving IDs in ascending order on
one image and checks every visible RGBA byte of both tiles.

| Delivery | Tile slots checked | Tile draws | Full image draws | Cached steps | Full steps | Tile copies or clears |
|---|---:|---:|---:|---:|---:|---:|
| Forward | 208 | 149 | 712 | 8,281 | 59,228 | 24 |
| Reverse | 890 | 486 | 480 | 27,048 | 39,417 | 111 |

A step is one iteration of the [line rasterizer's major-axis loop](../../src/moxi/raster.mojo#L133),
counted from the clipped integer endpoints for each draw. One cross-tile
stroke requires two shorter calls. Reverse delivery required more draw
calls than full replay despite fewer steps. Full replay here rebuilds
after every delivery, including duplicates. Copy counts cover whole
buffer restores, clears and checkpoint writes. These work counts do
not measure elapsed time or establish that caching is faster.

The largest observed rebuild removed ID 1. It checked 64 slots across
both tiles, drew 46 lines, stepped 2,557 times and cleared or copied eight
buffers. With this fixed log, one event can visit at most 64 slots and
draw at most 48 tile lines, or 2,672 steps (16 horizontal lines × 115
steps across the two padded tiles plus 16 vertical lines × 52). The bound
grows with the length of the invalidated suffix.

The two live tiles and six snapshots retained **135,168 pixel bytes**
by buffer length (8 × 66 × 64 × 4), plus 32 membership bytes. Of that,
101,376 bytes store checkpoints alone. This excludes allocation overhead,
metadata, the test event list, negative controls and reference images.
A real stroke log would also need storage for geometry and brush versions.
This trial tests local projection only. It does not measure network,
persistence, compaction, redo or other renderers.

Run from the repository root in the Mojo environment.

```sh
nice -n 15 mojo run -O1 -D ASSERT=all -I src experiments/ink_collab/checkpoints.mojo
```
