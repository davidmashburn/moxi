# Editable cubic geometry trial

`moxi_vector.bezier` keeps editable author knots separate from disposable render
points. It has no filesystem, XML, platform, or device dependency. Each knot has
an anchor, absolute incoming and outgoing handles, and an outgoing LINE/CUBIC
kind. Closing includes the last knot's outgoing segment to the first knot.
Unused handles survive edits and binary round trips.

## Integration

Create `BezierPath()`, then use `append_line(x,y)`,
`append_cubic(c1x,c1y,c2x,c2y,x,y)`, `append_knot(knot)`, `set_knot`, and
`set_closed`. Read with `count()`, `knot(index)`, `segment_count()`, and
`segment(index)`. Mutating underscored storage or public revision/closed fields
directly bypasses cursor invalidation and is unsupported.

`BezierFlattenCursor(path,error_px=0.25,zoom=1,width=1)` constructs a cache with
`advance(path,max_work=512) -> Bool`; after completion, `take()` moves out a
`List[InkVertex]`. Keep author geometry in the mark and rebuild this cache when
geometry, width, or scale changes. World error is `error_px / zoom`. The cursor
tests distance of controls to the finite chord, including reversal and zero-chord
cases. Every accepted chord has a conservative continuous geometric error
certificate; this is stronger than checking only selected parameter samples.
Closed output repeats the first endpoint. Width is uniform; pressure paths
continue to use the existing pressure model.

`bezier_bounds(path,width=0)` computes derivative extrema and expands for a
round stroke. Nearly repeated derivative roots use a conservative control hull
fallback. Bounds include a floating-point outward guard and remain in local
coordinates. Keep translation in the existing mark offset.

`BezierSvgCursor(path,color:UInt32,width=1,filled=False,offset_x=0,offset_y=0)`
streams exact Float64 M/L/C/Z commands through the existing `SvgStream[S]`:
`advance(mut stream,path,max_segments=256) -> Bool`. Styles are round uniform
strokes or nonzero and even-odd fills, with exact unsigned RGB and byte alpha. A lone LINE
anchor is an editor tap and emits an open zero-length line, including when its
author path is closed: SVG closing would suppress the round cap. Color, width,
fill, and translation stay outside the geometry frame.

`path.split(segment,t)` performs de Casteljau subdivision and returns an undo
token. The shape changes only by Float64 roundoff; `undo_split(token)` restores
the original knot bits if no intervening edit occurred. A token belongs to that
same path instance. `delete_knot(index,preserve_shape=True)` accepts only redundant
collinear line nodes whose deletion does not remove an excursion. It rejects
cubic joins, corners, and open endpoints. Explicit `False` permits shape changes.

For persistence, `bezier_frame_bytes(path)` sizes the frame,
`encode_bezier(path,max_bytes=4MiB)` returns bytes, and
`decode_bezier(data,offset=0,max_bytes=4MiB,max_knots=65536)` stages a new path.
`bezier_frame_length(data,offset=0,max_bytes=4MiB)` needs only a 32-byte header,
so the host can bound a sequential read before allocating the remaining frame.
It may return a frame length larger than the bytes currently available. Decode
validates all record boundaries, coordinates, tags, checksum and exact frame
consumption before allocating knots. Following frames are permitted.

The little-endian version-1 header is `<8sHHIIIQ`: `MOXBEZ01`, version, closed
flag, knot count, total frame bytes, reserved zero, FNV-1a64 checksum. Checksum
covers bytes 0..23 and payload and detects accidental corruption, not hostile
authentication. Each record is one tag, anchor x/y Float64, then optional in/out
Float64 pairs: 17–49 bytes. Bit-identical anchor handles are omitted; signed zero
is preserved. A surrounding mark frame should carry geometry kind and style.

Optional picking uses `BezierHitCursor(path,x,y,radius=0,filled=False)` and
`advance(path,max_work=512)`. Its `result` is PENDING, MISS, HIT, or UNRESOLVED.
The convenience `bezier_hit` runs it to completion. Subtract mark translation
before querying; use stroke half-width plus pick padding for radius. Filled
queries use the chosen winding rule and radius zero, including implicit closure.
`bezier_fill_valid(path)` excludes collinear/no-area paths. Boundary points are
included when certified. Exact cubic tangencies and exhausted budgets can return
UNRESOLVED; callers must preserve that state or use a documented UI fallback.
No nearest-parameter solver is provided.

## Limits and failure

Hard caps are 65,536 knots, 600,000 flattened points, 2,000,000 subdivision nodes,
depth 30, and a 4 MiB geometry frame. All coordinates and handles must be finite
and within ±1e12. Cursors detect path identity/revision/count/closure changes.
Point, depth, work, numerical precision, or stream failures raise; failed or
incomplete flattening cannot publish a cache. It never silently relaxes error.

Work budgets bound geometric operations, not strict wall time: growing the Mojo
output List can copy its previous capacity. Run very large cache rebuilds on a
worker, or add a paged host output sink before promising a hard frame deadline.
Flatness and hit certificates include conservative numerical guards, but have
not been formally proved for every Float64 input. Extremely tight tolerances at
large coordinates can correctly fail. Retaining old cache geometry is a host
decision. Cancellation means discarding the cursor and its temporary cache.

## Reproduction and observed results

Using the repository's existing Mojo 1.1 toolchain:

```sh
mojo build -O3 -I src examples/vector_editor/bezier_check.mojo -o /tmp/moxi-bezier-check
/usr/bin/time -l /tmp/moxi-bezier-check
/usr/bin/time -l /tmp/moxi-bezier-check --giant
python3 examples/vector_editor/bezier_validate.py /tmp/moxi-bezier-check
```

The Python check uses installed Inkscape, Pillow, and macOS CoreGraphics only as
independent test oracles. It makes and removes synthetic temporary files. No
external SVG resources or user drawings are used. The portable module does not
import those dependencies.

Representative local optimized CPU measurements (microseconds; single runs,
not machine-independent performance guarantees):

| Fixture | Author knots | Flattened points | Flatten time | 512-work burst median / p95 | Frame bytes | Encode / decode |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Smooth 10k cubic chain, zoom 8 | 10,001 | 32,501 | 2,014 | 17 / 19 | 490,049 | 1,003 / 1,604 |
| Cusp chain, zoom 8 | 1,001 | 29,001 | 2,027 | 17 / 21 | 49,049 | 100 / 169 |
| Line chain at hard knot cap | 65,536 | 65,536 | 1,596 | 12 / 13 | 1,114,144 | 2,389 / 4,167 |

Fixed 16 samples per cubic used 160,001 points on the smooth chain, about 4.9
times as many as adaptive output, but computed faster. Fixed sampling is unsafe
as a universal replacement: a cusp fixture still had 0.423 world-unit sampled
error at 16 divisions versus adaptive error below 0.0125 at the tested zoom.
Adaptive output can exceed fixed sampling on difficult geometry because it
actually enforces the tolerance. Repeated runs varied with host load: the smooth chain reached 3.6 ms and
32/37 µs burst median/p95 in the final rerun. Suite peak RSS was about 25.9 MB. A two-knot
giant cubic exhausted the 600k point cap after 1.2m work nodes, 47–63 ms CPU
and 51.7–51.8 MB peak RSS (512-work median/p95 24/33 µs, maximum 2.145 ms
including List growth in the final rerun), without changing author geometry or publishing output.

Checks cover endpoints, loops, taps, cusps, retraces, crossings, sharp corners,
split/undo, lossless frame bits, malformed/truncated frames, revision and resource
limits, short writes, exact SVG controls/styles, and extreme coordinate bounds.
The independent raster check compares exact paths with independently decoded
author controls at 1024². All 22 fill/stroke comparisons changed zero
pixels, including the explicit closed-tap convention.
At 0.02 px flatten tolerance, the worst channel difference was 22/255 on white
and fewer than 0.4% of pixels changed, mostly at antialiased edges. CoreGraphics
checked 22,528 cubic fill/stroke queries with no off-boundary unresolved
cases. Its stroked outline oracle was constructed at 1024× scale because its
default-scale approximation incorrectly rejected a point independently measured
3.46258 units from a curve with stroke radius 3.5.

Not verified: all Float64 inputs, native app interactions, variable-width cubic
editing, arbitrary SVG import, nearest cubic parameter, or persistent host ABI.
No renderer, Studio, recovery journal, or application integration is included.
