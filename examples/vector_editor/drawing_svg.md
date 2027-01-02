# Bounded editable drawing SVG

The whole-document codec is suitable for an explicit **Save editable SVG** and
its matching reopen action. It writes ordinary visible SVG plus exact author
metadata, streams through existing `SvgStream`, and accepts only this writer's
canonical version 1 format. Vector and pixel layers share one document.

**Treat editable files as originals.** They contain hidden layers, off-page
pixels and the original RGB under transparent samples. Anyone with the file
can recover those values. Use PNG to share just the rendered page. Erased marks, undo/redo/history, live ink, predictions,
selection, and tools are omitted. Imported global mark slots compact. Current
layer, layer visibility/lock/opacity, mark fill/color, translations, and every
retained point's three Float64 bit patterns are preserved.

## Callable interface

```mojo
from moxi_vector.drawing_svg import (
    DrawingSvgLimits, DrawingSvgEncoder, DrawingSvgDecoder,
    DrawingSvgSource, DrawingSvgDocument,
)

var limits = DrawingSvgLimits(
    max_file_bytes=1024*1024*1024,
    max_archive_bytes=110*1024*1024,
    max_marks=1000000,
    max_points_per_mark=600000,
    max_layers=64,
    read_chunk_bytes=8192,
)
var writer = DrawingSvgEncoder(studio, width, height, limits)
# SvgStream owns the app's existing synchronous sink or bounded queue adapter.
while not writer.advance(stream, studio, max_points=256, max_marks=64):
    pass

trait DrawingSvgSource(Movable, Deinitable):
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        ...

var decoder = DrawingSvgDecoder[HostSource](source^, limits)
while not decoder.advance(max_points=256, max_marks=64):
    pass
var document = decoder.take()
# document.studio, document.width, document.height may now replace live state.
```

`advance` returns true when finished and exposes `last_points` and `last_marks`.
The point budget counts metadata vertices, classification, and SVG emission
**together**. The mark budget bounds visited slots, including skipped erased
marks and empty/hidden layer transitions. Budgets must be 1...4096. Both phases
can advance in the same call. The preflight measures up to four tile frames
per call. Model I/O charges one point per 64 bytes of clip or pixel frame
and visits at most one pixel frame per call. PNG projection takes a separate
bounded step as described below. Constructors and advances may throw.

The source fills at most the borrowed capacity synchronously, retains no span,
and returns a positive count, zero for EOF, or an error. Positive short reads are
accepted; negative or oversized counts fail. A host C adapter can call its own
`intptr_t read(context, uint8_t *buffer, intptr_t capacity)` callback from this
method. Retry EINTR internally; zero means actual EOF. No filesystem or device
API is required by the codec.

The encoder forces `stream.exact=True` and `compact_integrals=True` before
starting the page. A host queue should reserve at least
`1024*(max_points+1)+chunk_bytes+16384` bytes before an advance. The final constant
is also exported as `DRAWING_SVG_FIXED_BURST_BYTES`; it covers page/model headers
and up to 64 empty visible layer wrappers. Sink blocking and allocations are
outside a real-time compute guarantee. Finish/close/durability/atomic replacement
remain host responsibilities.

The source Studio must remain immutable during export. Revision, mark-storage
identity, mark/layer counts, and current-layer changes are checked. Direct
transient field mutation that bypasses Studio revision tracking requires caller
cancellation. Dropping a writer or decoder cancels its work. Errors poison the
operation; a failed decoder clears its staged geometry and `take()` rejects.

The decoder belongs on a worker queue: it reserves up to one validated mark's
point capacity and appends completed marks. Occasional container growth and
releasing failed staging can exceed a UI frame budget. Imported visibility
caches are empty with zero cache budget, and `visibility_bytes` is zero; the host
can configure and rebuild them separately. The normal uncached fallback remains
correct. No import is published until complete visible projection and EOF
verification succeed. Keep the source stable until that verification finishes.

### Plain SVG in memory

For small drawings, `studio.plain_svg(studio,width,height)` returns a complete string. It now raises on invalid mark references or empty visible ink. Ink-only drawings keep the original path spelling for comparison. Visible Pen paths and layer clips use the same projection as the editor and preserve curves, paint, placement and clipping. The helper keeps the entire result in memory. For large files, use `PlainSvgProjection` and a bounded `SvgStream` with a staged destination. The editable encoder and verifier also use this projection.

Plain export embeds visible pixel layers as straight sRGB PNG images inside
the same ordered groups as the vector layers. The projection reads committed
pixels, clips the raster to the page and clears RGB where alpha is zero.
Each step scans up to eight stored tiles, partitions one region or feeds
at most 8 KiB of scanline data to the [PNG writer](../../src/moxi/png_writer.mojo).
It retains tile bounds and a bounded PNG and base64 buffer. Large empty
gaps can split one layer into several images. A single image is limited to
8192 pixels per side and 16,777,216 pixels in total. When continuous art
must split at this limit, viewers may interpolate along image edges.
Use the drawing library or editable SVG to keep off-page pixels, hidden layers and exact
pixel values. [Open artwork](svg_import.md) reads embedded PNGs and JPEGs
at their fitted size within the ordinary import limits. The vector-only `read_ordinary` entry
point continues to reject image elements.

## How the app keeps large saves bounded

The app wraps the writer in [SizedDrawingSvg](../../src/moxi_vector/sized_svg.mojo)
and uses a 256 MiB file cap. The higher limit in the example above is a codec
configuration. The first scan counts the model without emitting any bytes.
An estimate combines wrapped base64 length, 1,024 bytes per vertex, 512 bytes
per mark and per layer, and 16 KiB for framing. This only selects the strategy.

For mixed drawings add 512 bytes per stored tile and eight bytes per pixel
in the page intersection of each visible, nonempty plane. Even sparse images
may contain transparent gaps. The PNG rectangles on each layer are disjoint,
so this estimate needs no extra tile scan or image encoding.

- Small estimates reuse the scan and continue writing directly.
- Large estimates run the same encoder into a 4 KiB counting stream. If the
  stream exceeds the cap, the host receives zero data bytes. Otherwise a fresh
  encoder writes the file and checks its length against the measurement.
  The additional scan and encoding work can roughly double CPU time.
- Both strategies enforce the hard cap during writing. A size estimate cannot
  reject a drawing or guarantee that it fits. The native writer may open an
  empty private file immediately. The picker only receives a completed file.

The app advances at most 32 slices per display update. Each slice visits up to
512 points and 128 slots. Before each slice, it checks the document revision
and host readiness. Between slices it checks a soft 2 ms time budget. A blocked
writer wakes the app when the queue drains. Stopping, editing the source or
hitting an error discards the staged result. See [large drawing measurements](performance.md#exporting-large-drawings).

## Narrow wire format and checks

The root page header comes first, then `<metadata id="moxi-drawing-v1">` with
76-column base64 lines, followed by the ordinary visible projection. Metadata
comes **before** paths so one sequential source can first stage the model, then
regenerate paths into a comparing sink. No second pass or full-file copy is
required, and no arbitrary XML is parsed.

Little-endian payload:

- A 64-byte header: magic/version, page Float64s, layer/current-layer counts,
  retained mark/point counts, and total payload length.
- One 16-byte tagged style record per stable layer ID. With header feature
  word bit 0 set (offset 12), bits 2 through 7 of the flags in record i give the
  layer ID at paint position i, starting at the bottom. The low two bits
  and opacity belong to layer i. The IDs must form a non-identity
  permutation. Identity order clears bit 0 and leaves the six order bits
  zero. Bit 1 of the header feature word marks a clipped drawing. In that
  case each style record uses flag bits 8 through 31 for a byte length,
  zero on layers without a clip. Bit 2 indicates at least one non-Normal
  layer. Each opacity word stores the percentage in its low byte and
  the blend mode number in bits 8 through 31. Values 0 through 15 follow
  the order in `moxi.compositing.BlendMode`, starting with Normal. The
  projection uses CSS `mix-blend-mode` on non-Normal groups. Unknown
  modes, redundant feature flags and other feature bits are invalid.
- Bit 3 indicates a [pixel table](../../src/moxi_vector/pixel_table.mojo)
  immediately after the styles. A version and count occupy one byte each.
  Each entry has a one-byte stable layer ID with alpha lock in the high bit,
  then UInt32 width, height and tile count. Version 2 adds two UInt32 origins
  offset by 1,048,576 to each entry. Version 1 omits them when all are zero.
  Version 3 requires at least one layer mask. Each entry has both origins
  and a six-byte [mask header](../../src/moxi_vector/mask_runs.mojo).
  Six zeros mean no mask. Otherwise the first byte is 1 and the next byte
  records a white default in bit 0 and enabled state in bit 1. Two UInt16
  fields give tile count and uncompressed storage in 512-byte units.
  IDs increase strictly from 1 or higher. Layer zero stays a vector layer.
  Pixel layers cannot contain vector marks or clipping paths.
- Version 4 keeps the version 3 layer entries and adds eight 14-byte saved
  selection descriptors after them. A layer mask is optional in version 4.
  At least one slot must be populated. Fourteen zero bytes mark an empty
  slot. A populated slot stores UInt32 width and height followed by an
  enabled mask header. Coordinates start at the page origin, independent
  of any layer. A full or empty selection can have zero tiles.
  Selection frames use the same encoding and per-channel limits as masks.
  They follow all layer data in slot order, before vector records. Saved
  selections have no effect on the visible projection.
- For each nonzero clip length in stable layer order, one complete checked
  Bézier frame follows any pixel table. Each is a closed path in page
  coordinates with at most 1,024 knots. A hidden layer keeps its frame.
  The visible projection emits a user-space clip path with an explicit
  clipping rule and references it from the layer group. Older readers
  reject files using unrecognized features.
- After clips, each layer's mask tiles precede its RGBA tiles. Each mask
  frame starts with a UInt32 byte length, followed by a UInt32 tile key and
  a UInt16 payload length with bit 15 set for fractional coverage. Sorted
  frames encode differences from the default value. Binary tiles use 512
  bytes and fractional tiles use 4,096 bytes before compression. The
  decoder checks the declared storage and a 4 MiB limit per mask.
- Each stored RGBA tile has a UInt32 byte length and one
  [tile frame](../../src/moxi_vector/pixel_runs.mojo), in table order and
  then row-major tile order. Frames contain a UInt16 tile column, row and
  span count. A span stores its UInt16 cell offset, a UInt16 count with a
  two-bit mode, and samples as literals, repeated color, shared RGB or
  shared alpha. Missing cells are transparent black. Decoding re-encodes each
  tile to check canonical spans. RGBA tiles, masks and saved selections
  share a 64 MiB limit. With only RGBA data this fits 4,096 tiles at 64 × 64 RGBA8 samples per tile,
  independent of compression.
- One 64-byte tagged record per retained mark, including layer, exact UInt32
  RGBA, appearance kind, point count and Float64 translation. Each point
  then occupies 24 bytes for exact x/y/width Float64 bits. Bit 4 (mask 0x10) on a curve stores even-odd winding. Clear that flag before interpreting the kind. For kinds 2 through
  8, three rows describe each knot (anchor and width, incoming handle and
  segment kind, outgoing handle and a loop marker). The marker is one for
  an ordinary knot and two at the last knot of each compound contour,
  including the last contour. A compound requires at least two loops, all
  closed with at least two knots. Kind 6 is a closed fill
  with an independent stroke. It uses the low 32 bits of the first reserved
  word for stroke RGBA, with nonzero alpha. Kind 7 stores a closed linear
  fill. The first word holds the optional stroke as above (zero for none).
  The second stores the end color as opaque RGBA in its low 32 bits. The
  primary color supplies the start RGB and overall fill alpha. Two extra
  point rows hold local start and end coordinates with width set to one.
  Kind 8 adds a third row for the second radius vector of a radial fill.
  Bits 5–7 of the kind give the number of additional interior stop rows
  (zero through four). Each holds the offset, opaque RGBA integer and 1.
  All rows count against the point limits.
- Bit 8 marks a gradient with one or more translucent stops. In that case
  the final reserved word stores one byte of transparency (255 minus
  opacity) per stop in order, starting at the least significant byte.
  Endpoints are included. Unused bytes stay zero. Readers reject redundant
  or out-of-range data. Earlier readers reject the flag as an excessive
  stop count. Solid and opaque-stop payloads keep their exact bytes.
- An 8-byte FNV-1a checksum trailer over preceding binary bytes. It detects
  accidental metadata damage, including unrendered hidden geometry.

Raw payload length is `72 + 16*layers + clip_bytes + pixel_bytes + 64*marks + 24*points`. The 110 MiB cap
includes the 64-byte per-mark allowance and all framing. Here `pixel_bytes`
counts the optional table, frame lengths, mask data and compressed RGBA spans. Limits can be lowered,
never raised above 600,000 points per mark, 110 MiB raw payload, or 64 layers.
Maximum file length is separately bounded; base64 and ordinary SVG make the
file larger than its raw author payload. File buffers are bounded independently
of mark count; author-model staging necessarily scales with retained geometry.
These serialized caps are **not** a bound on total process RSS, which includes
containers, the previous live document, and the new staged document.

Counts and lengths are checked before allocating point storage. Every decoded
vertex and placement is checked before use; malformed counts cannot request an
unbounded allocation. A mark reservation can precede discovery of a later
nonfinite point, but remains capped at 14.4 MB. Coordinates must be finite within
±1e12, width finite in 0...1e6, and translations finite within ±1e10, matching
current streaming geometry constraints. Page dimensions are finite and positive;
layer opacity is 1...100. Fills require at least three samples; strokes at least
one. This codec preserves source geometry rather than revalidating fill area.

The loader checks strict base64 padding/line breaks, record tags, version,
reserved fields, counts, finite values, checksum, exact regenerated projection,
and immediate EOF. Changed visible geometry, root, styling, transform, layer
opacity/visibility, foreign tags/resources, truncation, or trailing bytes fail.
It does not interpret entities, external resources, CSS, or XML expansion.

This is consistency checking, **not authentication**. A self-consistent producer
of this format is accepted. An intentional hidden-data or lock-only edit with a
recomputed checksum can also be valid because those properties have no visible
projection. Any security provenance requirement would need a separate design.

Inkscape opens/renders the files, but an Inkscape re-save is intentionally rejected
by this narrow loader. Version 1's canonical numeric formatting and projection
must remain available when the exporter changes, or require explicit migration.
This includes the PNG encoder and the partitioning of sparse images.
[The mixed-file test](../../tests/editable_pixels_validate.py) pins a projection
digest and checks malformed models with recomputed checksums.
The current Studio invariant that per-layer display slots retain source order is
assumed; arbitrary independent display-list reordering needs a later format.

## Verification and measurements

Measured locally on 2026-12-27 using the installed Mojo 1.1.0 toolchain, optimized
build, macOS CPU `clock()` microseconds. One representative run, not a statistical
confidence interval. Disk sink and 1,031-byte short source reads were included.
Timing varies with host contention and storage.

| Fixture | Plain stream bytes | Editable bytes | Encode / decode CPU | Encode 256-point burst median / p95 / max |
| --- | ---: | ---: | ---: | ---: |
| 1,000 × 100 uniform points | 2,740,422 | 6,069,148 | 180 / 181 ms | 134 / 239 / 281 µs |
| 1,000 × 100 pressure points | 21,691,272 | 25,019,998 | 798 / 990 ms | 737 / 1,229 / 1,619 µs |
| One 600,000-point uniform mark | 16,636,914 | 36,089,797 | 1,135 / 1,218 ms | 220 / 289 / 665 µs |
| One 100,000-point pressure mark | 21,970,215 | 25,212,571 | 837 / 958 ms | 233 / 2,109 / 2,437 µs |
| 100,000 one-point marks | 11,108,222 | 22,996,106 | 506 / 497 ms | 125 / 202 / 551 µs |

Full benchmark suite peak RSS was **47,136,768 bytes** with original and staged
models resident. Maximum task-owned scratch SVG was 36,089,797 bytes. Output
buffer peaked at its 8,192-byte setting, verifier at 4,096 bytes, input at its
8,192-byte allocation, plus 76 base64 bytes and bounded formatting temporaries.
No file was loaded as a whole in the disk-backed benchmark.

For the 1,000 × 100 ordinary-stroke comparison, the previous buffered per-mark
editable codec produced 6,201,138 bytes in 83 ms CPU. The new whole format produced
6,069,148 bytes in 180 ms, about **2.1% smaller**, while preserving layers/fills/
translations and removing the giant-fragment/full-document buffer requirement.
A buffered canonical plain projection was 2,740,422 bytes in 75 ms CPU. These are
different feature sets; streaming buys bounded output memory, not lower CPU or
compression. Pressure fallback remains the dominant output cost.

Checks retained in `drawing_svg_check.mojo` cover short reads/writes, bit-exact
points/widths/colors, translations, concave and crossing fills, hidden/locked/
translucent layers, erased/redo omission, empty pages, bounded work, revision
cancellation, source/sink failure, file/point/mark/layer limits, malformed metadata,
changed path/style/transform, truncation, foreign tags and trailing data. The
600,001-point encoder source is rejected before emitting bytes. Hard upper-limit
configuration overrides also reject.

Independent Python wire mutations additionally exercised 33 rejection cases,
including recomputed-checksum invalid counts, nonfinite points/offsets/pages,
64-layer overflow, point/payload caps, reserved fields/tags, stale geometry and
revealed hidden layers. A self-consistent changed hidden point was accepted as
specified. The loader rejected a real Inkscape plain-SVG re-save.

Independent Inkscape CLI renders at 1,024 × 768 (4× page scale) yielded **zero
pixel differences** for the layered alpha fixture versus a separate host-style
`SvgStream` traversal, and for the opaque fixture versus existing
`studio.plain_svg`. That comparison used opaque ink. The current helper
also writes per-mark alpha.
Raster evidence covers deterministic fixtures, not every geometry or zoom.
These standalone codec measurements exclude UI operations and general XML fuzzing. The full 110 MiB
payload boundary and a 600,000-point pressure-file import were not allocated;
600,000-point uniform and 100,000-point pressure imports were exercised.

## Reproduce locally

From the vector worktree, use the existing toolchain (no packages required):

```sh
export CONDA_PREFIX="$PWD/.pixi/envs/default"
export MODULAR_HOME="$CONDA_PREFIX/share/max"
export PATH="$CONDA_PREFIX/bin:$PATH"
scratch=$(mktemp -d)
mojo build -O3 -I src tests/vector_editor/drawing_svg_check.mojo -o "$scratch/moxi-drawing-svg-check"
cd "$scratch"
./moxi-drawing-svg-check
/usr/bin/time -l ./moxi-drawing-svg-check --bench
/usr/bin/time -l ./moxi-drawing-svg-check --compare
```

The normal check writes four task-owned fixture SVGs in the temporary working directory. Render a pair:

```sh
/Applications/Inkscape.app/Contents/MacOS/inkscape moxi-drawing-plain.svg --export-filename=moxi-drawing-plain.png --export-width=1024 --export-height=768
/Applications/Inkscape.app/Contents/MacOS/inkscape moxi-drawing-editable.svg --export-filename=moxi-drawing-editable.png --export-width=1024 --export-height=768
python3 - <<'PY'
from PIL import Image
p = Image.open('moxi-drawing-plain.png').convert('RGBA')
e = Image.open('moxi-drawing-editable.png').convert('RGBA')
assert p.size == e.size and p.tobytes() == e.tobytes()
print('pixel-identical', p.size)
PY
```

Use `moxi-drawing-legacy.svg` and `moxi-drawing-opaque.svg` for the
independent legacy opaque pair. `--load /path/to/file.svg` runs the constrained
loader and exits nonzero on failure. Test file adapters use POSIX calls only in
the check executable; the library module has no filesystem dependency.

Recommendation: retain as an optional explicit editable save format. Keep plain
SVG for interchange; use the native archive/journal for compact recovery and
incremental persistence. This codec prioritizes bounded I/O, exact author data,
and verified projection over file size or editor interchange.
