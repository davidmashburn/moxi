# Performance and benchmark policy

Moxi treats performance as part of the UI contract. The benchmark suite makes
the amount of work visible in deterministic counters and records host timing
separately. This keeps comparisons useful across Mojo/compiler and GPU-driver
changes without pretending that a single machine's wall-clock result is a
portable guarantee.

## Run the suite

```sh
pixi run benchmark-quick
```

The quick profile runs the typed localized-subtree workload, retained
layout/reconcile/paint, and the portable plot scene once by default. It is the
fast iteration gate. The complete matrix is explicit:

```sh
pixi run benchmark-full
```

The full profile adds statistical/linked and large-data plots, the collection
interaction scenario, indexed plot queries, the Metal plot packet, the
interactive fractal component/canvas path, and the synchronized offscreen
Metal scene. `MOXI_BENCHMARK_RUNS` selects the number of repetitions for either
profile (`1` is a useful smoke run; `3` is the default for full).

Both profiles write a structured JSON report, defined by
[`benchmarks/result-schema.json`](../benchmarks/result-schema.json), under `dist/benchmark-results/`
(`quick.json` or `full.json`), or to `MOXI_BENCHMARK_OUTPUT`. Each report has a
schema version, profile, requested/warmup run counts, git revision and dirty
state, Mojo/compiler version, OS/architecture, command, exit status,
wall-clock seconds, and deterministic metric lines per case. Compare counters
and checksums first; compare timings only when the environment records match.
`/usr/bin/time -p` values include process startup and, for portable cases,
compilation/loading. The Metal binaries are compiled once before their
measured runs.

Use `pixi run benchmark-compare` to compare a full-profile candidate with the
reviewed macOS arm64 baseline. It enforces the registered host matrix in
[`benchmarks/benchmark-policy.json`](../benchmarks/benchmark-policy.json),
requires at least three samples per case, and checks exact deterministic
signatures before applying median and p95 timing limits. The report includes
median absolute deviation (MAD) for dispersion review; it does not turn noisy
wall-clock samples into a cross-machine claim. Run
`pixi run benchmark-policy-check` to validate all checked-in references.

## Workloads and budgets

| Workload | What it exercises | Stable signals |
| --- | --- | --- |
| Retained pipeline | layout, identity reconciliation, paint, scene conversion, fixed/variable-extent range math | passes, child count, paint commands, checksum, operations/frame |
| Typed localized execution | keyed `KeyedSubtreeExecutor[Child]` plus the single-subtree executor, scoped invalidation, retained reconciliation, `App` parent/child dispatch, explicit root fallback accounting, and a 1/10/100-child matrix | passes, child count, initial/final builds, invalidations, dependency visits, dirty tokens, keyed insertions/removals/moves, parent builds, root fallbacks, reconciled nodes, paint commands, total work |
| Interactive fractal | cooperative leaf replay and CPU rasterization, fixed RGBA image upload, CPU encoding, GPU completion, and synchronized frame time | terminal leaves, expansion/raster time, neutral paint time, Metal geometry/submissions, CPU encode/wait/frame time, GPU time/availability, checksum |
| Portable plot | plot scales, axes, labels, line/scatter/bar scene emission, software rasterization | commands/frame, rasterized pixels/frame, checksum |
| Metal plot packet | ordered plot batches, viewport LOD, one native transfer per batch, GPU line/instance expansion, complete chrome composition | source/emitted points, line segments, instances, packet bytes, ordered batches, GPU submissions, vertices, CPU/GPU/frame time, checksum |
| Statistical/link plot | shared typed fixture, histogram/box/heatmap/regression transforms, linked stable-key selection | derived rows, commands, selected keys, operations/frame, checksum |
| Large plot generation | 10,000-point line with extrema-preserving LOD and 100,000-point scatter with bounded representatives | source rows, rendered representatives, command counts, operations/frame |
| Collection interaction foundation | 10,000 stable-key rows, selection/navigation, reorder gesture and command, scrollbar geometry, popup state, and bounded recycler slots | rows, passes, active slots, slot pool, selected keys, reorder commands, thumb extent |
| Scatter stress | 1,000,000 source rows with a 50,000-point geometry budget and viewport-aware packet reduction | source rows, emitted commands/packet instances, packet bytes, wall-clock process time |
| Indexed plot interactions | 100,000- and 1,000,000-row hover queries, packet-cache reuse, and brush selection | cold index build, hot query time, candidates, index rebuilds, packet rebuilds, selected rows |
| Offscreen Metal | scene batching, ASCII geometry plus CoreText Unicode texture text, bounded text-texture caching, file-backed texture upload/draw, curve/arc flattening, concave/compound/self-intersecting tessellation, CPU vertex upload, synchronized completion, dynamic buffer growth | frames, vertices/frame, submissions, text glyphs, text textures, cache hits, rasterizations, images, paths, capacity, reallocations, overflow count, CPU encode/wait/frame time, GPU time/availability, checksum |

`PerformanceCounters` exposes the first two workloads' work accounting to
applications and test harnesses. `PerformanceReport` can turn counters and a
caller-provided elapsed duration into average frame time, FPS, and a 60/120 Hz
budget check. A 60 Hz frame budget is 16.67 ms; 120 Hz is 8.33 ms.

The counters are not a frame-time promise. They are the regression signal to
compare first, followed by wall-clock timing on the same machine and build.
GPU work reports CPU-side scene/vertex work and synchronized completion for the
offscreen benchmark; the visible CAMetalLayer path is measured separately
because it submits asynchronously and only waits when its three-slot ring is
exhausted.

## Keeping work proportional to the interaction

Give each consumer the data and ordering it needs. In Data Workbench, the
table reads filtered rows in display order. The scatter plot and histogram
read those rows in source order. Sorting can reuse both plot scenes. In the
authoring test, a line plot declares that it reads table order, so the same
sort updates its rendered path. Selection follows the row key through
reordering and filtering, including when a selected row is hidden.
[Data Workbench experiment](../experiments/workbench-selection/README.md#declaring-row-order-and-retaining-each-plot)

The application owns data invalidation. Investigation Tools declares the
fixture, cohort keys, and fitted coefficients as the inputs to its two plots.
Reordering or filtering the table leaves the fitted cohort intact. Each
`PlotView` owns scene retention and checks its own bounds and view state.
Both apps use that API with the existing AppKit renderer. At larger data
sizes, count the work needed to detect a change and project the data as well
as the work needed to draw it. A scene cache hit can still follow a full
collection scan or copy.
[Investigation Tools experiment](../examples/investigation-tools/README.md#retaining-the-plots)

Count scene builds, raster builds, and canvas draws independently. The
AppKit host in these examples composites the plots into one raster, so
refreshing one plot can rebuild the raster while the other scene stays
cached. Prepare controls and changed plots before presenting the frame.
The Workbench replay measured one canvas draw per plot-changing frame with
combined publication, compared with two under split publication.
[Workbench publication samples](../experiments/workbench-selection/native-retained-publication-timings.csv)

Verify retained output against a fresh build using the same paint path.
Replay actions that should reuse work and actions that should invalidate it,
including mixed batches and viewport changes. Compare output and check
focus, selection, and row order alongside the work counters. The Workbench
replay used 10,000 rows and measured through AppKit draw completion.
Investigation Tools confirmed reuse with an eight-observation fixture and
its own model and layout. Sustained tail latency, physical input-to-display
latency, and independent authoring remain open.

## Fractal comparison with Xilem

The Moxi example is named `examples/interactive_fractal.mojo` and is exposed
as the `interactive-fractal-demo` task. Its counterpart is
`xilem/examples/interactive_paint.rs` in the Xilem checkout. The comparable
benchmark commands are:

```sh
pixi run fractal-benchmark
(cd ~/Git/xilem && cargo interactive-paint-bench)
```

The current Moxi demo uses a 920x620 CPU raster and uploads that image to
Metal, with AppKit as a fallback. A cooperative cursor replays each leaf path
without retaining the complete curve. Each branch stops at the requested depth or below
one raster pixel. Expansion time now includes CPU rasterization. The neutral
paint and Metal metrics measure presentation of the accumulated image plus
editor guides; line-upload metrics cover only those guides.
The benchmark includes a depth-6 Peano Serpent case with 1,000,000 leaves in addition
to the historical comparison fixtures.

The browser fractal shares the Mojo rasterizer and presents the bitmap with Canvas 2D. Its measurements cover rendering through submission, updating a progress label, and clicking Reset through completion. [Browser measurements and methodology](fractal-benchmarks.md#browser-throughput) · [Shared UI walkthrough](moxi-on-the-web.md)

Earlier measurements below used a different implementation: retained leaf
endpoints, a 2.5-pixel early termination threshold, and GPU-instanced line
expansion. They do not describe the current fractal implementation and cannot
be used to claim its performance. Xilem's checked-in benchmark reports CPU
image rasterization, adaptive parallel rasterization, and vector-scene
construction. New comparisons need matching depth/termination semantics and
fresh measurements of both implementations.

For the previous retained-line implementation on this Apple Silicon host, a
representative 25-iteration Metal run measured
the following per-frame values:

| Preset/depth | endpoint upload | CPU encode | GPU | synchronized frame |
| --- | ---: | ---: | ---: | ---: |
| Koch 5 | 0.001 ms | 0.037 ms | 0.112 ms | 0.439 ms |
| Minkowski 4 | 0.003 ms | 0.021 ms | 0.186 ms | 0.440 ms |
| Gosper 5 | 0.009 ms | 0.025 ms | 0.481 ms | 0.776 ms |
| Metro 4 | 0.003 ms | 0.105 ms | 0.193 ms | 1.107 ms |
| Switchback 4 | 0.001 ms | 0.103 ms | 0.113 ms | 0.506 ms |
| Peano 4 | 0.005 ms | 0.024 ms | 0.347 ms | 0.634 ms |

Every case used one dense instanced line submission plus two ordered regular
geometry submissions, with no buffer overflow. The endpoint-upload column
covers the Mojo-to-native copy; CPU triangle generation is now in the line
vertex shader. CPU encode includes all Metal command encoding, while
synchronized frame time also includes completion wait. Values are
machine/load dependent.

## Optimization log

- The retained runtime uses an open-addressed `(id, kind)` index so a rebuild
  does not scan every old node for every new node.
- Virtualized lists release stale slots before allocating new ones, which
  turns scrolling into bounded reuse instead of unbounded view growth.
- The Metal backend batches geometry, fast-path glyphs, and tessellated paths
  into reusable per-frame buffers and ordered submissions. Unicode text is
  rasterized through CoreText on a bounded cache miss, then reused from a
  bounded text-texture cache; the benchmark reports texture submissions,
  cache hits, and rasterizations separately so text quality and CPU cost are
  not hidden behind a batching claim. Registered image textures are flushed as
  ordered image draws, and the vertex buffer grows geometrically when a bounded
  frame exceeds the initial capacity.
- Metal blending, rounded geometry, interpolated gradients, nested scissor
  clips, and Mojo-side transform/layer state keep the GPU path aligned with the
  software scene semantics for supported commands.
- Dense component-owned canvases can embed a `CAMetalLayer` in the regular
  AppKit host through `MacOSMetalCanvasPainter`; native controls,
  accessibility, and input remain owned by the host view. The fractal now
  accumulates leaves in a fixed RGBA raster and uploads it through reusable
  textures in the three-slot frame ring. The endpoint-to-quad path remains
  available for other dense line workloads.
- Compound subpaths, holes, and self-intersections use a bounded even-odd
  scanline tessellator after the fast simple-polygon path. The renderer reports
  synchronized CPU encode time, CPU wait time, total frame time, and Metal
  command-buffer GPU timestamps when the driver exposes them.
- Dense line plots can opt into extrema-preserving pixel-level reduction with
  `Plot.set_line_point_limit()`; the large benchmark keeps the 10,000-point
  source data but bounds emitted line geometry to 2,048 points.
- Dense scatter plots can opt into deterministic representative sampling with
  `Plot.set_scatter_point_limit()`; the source table and stable row keys remain
  intact for hit testing and accessibility. `pixi run plot-stress-benchmark`
  exercises one million source rows and emits at most 50,000 legacy glyphs;
  the packet path further reduces them to occupied viewport cells.
- Dense plot marks can use `PlotRenderPacket`: lines, markers, bars, and
  rectangles travel as flat contiguous records; software renders the same
  packet for parity and Metal expands it with instanced line/quad shaders.
  `pixi run plot-metal-benchmark` reports packet bytes, ordered batches,
  submissions, vertices, GPU time, and complete-frame checksum.
- Packet capacity hints are mark-aware, so a million-row scatter reserves for
  its configured viewport budget instead of allocating worst-case line and
  instance storage. The stress benchmark reports the resulting source versus
  emitted counts and packet bytes.
- Interactive PlotView runtimes retain a fixed 32-pixel screen-space index for
  hover, rectangular brush, and lasso candidate queries. The index is rebuilt
  only after a `Plot` revision or viewport change; ordinary pointer moves query
  nearby buckets instead of scanning every source row. `PlotSelection` keeps
  deterministic key order while using an internal open-addressed membership
  table, and packet mark geometry is cached separately from transient
  selection/hover overlays.
- `pixi run plot-interaction-benchmark` separates cold index construction from
  hot pointer queries and reports candidate counts, packet-cache reuse, and
  brush commit work. Its in-process timings exclude compiler startup; use the
  benchmark harness for repeated process-level measurements.

When changing a hot path, add or update a deterministic counter, run the same
scenario before and after, and record the reason for the change in the commit
message. Do not optimize the plot or demo by changing its data shape: the
shared scenario is also a component and documentation contract.

See [benchmarking.md](benchmarking.md) for the profile/report contract and
the expected output locations.

## Current limits

The GPU slice renders basic geometry (including rounded rectangles and linear
gradients), printable ASCII glyphs, CoreText Unicode text textures,
registered file-backed images, quadratic/cubic Bezier paths, elliptical arcs,
concave polygons, compound paths with holes, and self-intersecting fills.
Compound fills currently use an explicit even-odd rule and bounded scanline
tessellation; extremely large or malformed paths are rejected rather than
silently expanding memory. Portable text shaping and generic GPU-side
text/image/path tessellation remain follow-up work. Dense line batches support GPU-side endpoint-to-quad expansion; the fractal
uses streamed CPU rasterization and bitmap uploads. Both use asynchronous
visible frame pacing; the bounded three-slot ring can wait when the GPU falls behind.
The text texture count is a quality/performance signal: it identifies where a frame
used a CoreText texture instead of the allocation-free ASCII geometry path;
the cache-hit and rasterization counters distinguish reuse from new text
uploads. Visible canvas frames are asynchronous; the offscreen benchmark
remains synchronized and can wait when it needs a complete checksum.
The 1M scatter benchmark measures CPU scene generation and is not a GPU
frame-time claim. The interaction benchmark's first query includes index
construction, while subsequent queries exercise the retained grid; pan still
invalidates screen-space geometry because packets currently store pixel
coordinates. The Metal plot packet currently uses independent segment
expansion; continuous line joins/caps, filled-area tessellation, GPU text, and
text-heavy plot labels remain separate work. The benchmark policy currently has
one reviewed macOS arm64 host; Linux and Windows entries are intentionally
planned until their compiler/runtime baselines can be collected and reviewed.
The iOS and Android hosts now contain SDK-facing lifecycle,
input, and accessibility source slices, and the Web Canvas demo runs in a
real browser; these are host validation artifacts rather than Mojo package
targets. The source-built browser demos run real Mojo in Wasm. Their app-specific measurements are separate from the release benchmark baselines. See
[ARCHITECTURE.md](../ARCHITECTURE.md) and
[the planning branch execution plan](https://github.com/davidmashburn/moxi/blob/project-planning/PROJECT-PLANNING.md)
for the staged roadmap. Historical implementation and validation policies are
retained in [implementation records](implementation-records.md).
