# Two translucent strokes on one tile

**Keep both stroke records and agree on paint order before compositing.**
A single shared tile value converged by erasing one artist's entire stroke,
including pixels that nobody else touched. Replaying in arrival order kept
both strokes but gave the two artists different colors at the crossing.

## Pixel evidence

The transparent 64 × 64 tile holds a horizontal red line from (8, 32) to
(56, 32) and a vertical blue line from (32, 8) to (32, 56). Each brush is
one pixel wide at alpha 128/255. The table gives straight RGBA8 in hex.

| Moxi renderer and paint order | Red only (16, 32) | Blue only (32, 16) | Crossing (32, 32) |
|---|---|---|---|
| RasterImage, red then blue | FF000080 | 0000FF80 | 5500AAC0 |
| RasterImage, blue then red | FF000080 | 0000FF80 | AA0055C0 |
| Canvas, red then blue | FF000080 | 0000FF80 | 5400AABF |
| Canvas, blue then red | FF000080 | 0000FF80 | AA0054BF |
| Tile register, blue wins | 00000000 | 0000FF80 | 0000FF80 |
| Tile register, red wins | FF000080 | 00000000 | FF000080 |

Reversing stroke order changed just the crossing on each backend.
RasterImage and Canvas disagreed at five of 4,096 pixels in either order.
The differences were the crossing and all four endpoints. RasterImage
assigned alpha 128 at each start and 64 at each end. Canvas assigned 113
at both ends. The same list of operations therefore reproduces paint order without
guaranteeing identical pixels across renderers.

## Replication and bytes

Two offline ymo documents each wrote once, exchanged updates in opposite
orders and received duplicates. A third document loaded their merged
update. Swapping the two client IDs changed the tile winner. Both times,
the shared tile differed from ordered RasterImage replay at 49 pixels,
including 48 exclusive pixels of the losing stroke.

The alternative gives each artist a distinct write-once key in this trial.
Both peers replay `s001` (red) before `s002` (blue), irrespective of arrival
or client ID. Rebuild from a clear tile when an earlier record arrives.
The ordering is an explicit artistic choice. Reversing the order produces
a different valid image. A map alone does not enforce immutability.

| Representation | Payload per gesture | Yjs v1 update per gesture | Merged update |
|---|---:|---:|---:|
| One raw RGBA tile | 16,384 B | 16,410 B | 16,436 B |
| Two stroke keys | 8 B | 32 B | 62 B |

The tiny record encodes four tile-local integer coordinates and four color
bytes. Width and brush behavior are fixed. This comparison excludes
compression, network envelopes, longer histories, brush resources and
checkpoint costs. It does not bound replay time. Before using checkpoints
with late edits, establish which earlier operations a checkpoint covers
and test reconstruction against complete replay. Native and GPU renderers,
pressure brushes and user-controlled layer order remain untested.

## Run

From the repository root in the Mojo environment with the sibling ymo
checkout, run

```sh
mojo run -O1 -D ASSERT=all -I src -I ../ymo -I experiments/ink_collab experiments/ink_collab/raster.mojo
```

Recorded on macOS arm64 with Mojo 1.1.0 (8189361e), Moxi `57a3b34f`
and ymo `6e3be01`.
