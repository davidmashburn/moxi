# Vector workspace baseline

This is the earlier synchronous comparison. See [current measurements and limits](performance.md) for incremental erasing, curve storage and snap budgets. The current benchmark reports pointer delivery and time through commit separately.

Measured 2026-12-27, beginning 08:27 UTC, on an arm64 Mac16,13 with 32 GiB RAM, macOS 27.2.1, Apple clang 21. The reusable host is [vector_workspace_bench.m](../../tests/vector_workspace_bench.m). The input stream here is synthetic. Native journal readback and storage measurements are separate.

The shared-visibility candidate is a strong improvement for large miss queries and cold topmost selection. It preserves every tested erased-slot set and paint image. It does not make dense erasing, large transparency groups or long sweeps frame bounded. Cold-load scheduling is a larger problem than model replay CPU alone suggests.

## Paint and replay

All rows use separate, independently allocated marks spread over a 1024×640 page in a 1024×768 view. Times are milliseconds; the number after `/` is the number of app frame calls. Cache hits are the median of five; full redraws are the median of three. Other entries are one measured operation.

| Marks / vertices / backing scale | Replay CPU / frames | First opaque fill CPU / frames | Cached frame | Full redraw |
|---|---:|---:|---:|---:|
| 10k / 2 vertices / 1× | 4.0 / 5 | 50.2 / 7 | 0.66 | 42.4 |
| 100k / 2 / 1× | 39.2 / 49 | 514.6 / 66 | 0.66 | 533.7 |
| 100k / 8 / 2× | 145.2 / 49 | 4609.6 / 261 | 2.88 | 2735.0 |
| 1m / 2 / 1× baseline | 427.3 / 491 | 4995.4 / 652 | 0.42 | 4468.7 |
| 1m / 2 / 1× candidate | 414.7 / 490 | 5126.2 / 652 | 0.39 | 4888.2 |

These are tight-loop CPU measurements, without display pacing. The million-mark history replay takes about 490 frame calls before ink publication; opaque cache fill takes another 652. At one call per 60 Hz display tick that is roughly 19 seconds, even though replay itself costs about 0.4 seconds of CPU. At 120 Hz the corresponding tick floor is about 9.5 seconds. These are scheduling estimates, not measured device startup latencies.

The fixed 3072-point paint quota is not a time guarantee. The first 384-mark chunk of the 100k/8-vertex/2× case takes 20.0 ms. Long individual marks and transparency groups remain atomic. A CPU-only presenter that counts the same real Mojo geometry calls, while skipping Quartz, redraws one million 2-vertex marks in 26.7 ms; the matching Quartz baseline takes 4469 ms. On this fixture native rasterization dominates geometry traversal.

At 2× camera zoom the candidate paints 289,543 paths rather than 464,547. Progressive camera fill falls from 303 to 189 frame calls and from 2422 to 1837 ms including its first chunk. A single direct full redraw is noisy: 1720 → 1868 ms despite fewer candidates, so there is no established direct-redraw wall-clock gain. With Quartz disabled the equivalent camera traversal improves 17.76 → 12.14 ms. Offscreen candidates are often cheap for Quartz to clip; candidate counts alone do not predict pixel work.

A base/checkpoint stream of 256-mark records cuts near-million 2-vertex replay from about 490 to 170 frames: 318–354 ms CPU, 88.0 MB payload versus 64.0 MB individual history payload. The byte cap still applies. The base format loses old undo history by design and adds per-mark placement bytes. Raising the record cap or using a time-aware quantum is a separate comparison below; no production scheduler was changed here.

## Actual input and editing

Each query fixture appends 100 strokes through the real `moxi_app_ink_input` entry point, reaching exactly one million marks for the large rows. Inputs use pressures .2/.9/.8 and produce 3-point strokes with widths 1.68–5.46. Times below are baseline → shared-visibility candidate. Cold node tests hit the last/topmost authored stroke. Warm eraser queries are the median of five at (200,200); corner/dense fixtures make those true misses, while spread fixtures may hit. Sweeps run from (200,200) to (900,600), so fast pen motion cannot be treated as an endpoint-only test.

| Final mark count / layout | Cold node hit | Cold eraser hit | Warm eraser query | Sweep update |
|---|---:|---:|---:|---:|
| 10,100 spread, 2 vertices | 1.064 → 0.001 | 0.153 → 0.025 | 0.001 → 0.016 | 0.586 → 0.465 |
| 100,100 spread, 2 vertices | 2.129 → 0.000 | 3.404 → 0.395 | 2.202 → 0.139 | 9.681 → 4.350 |
| 1,000,000 spread, 2 vertices | 1.766 → 0.001 | 86.955 → 3.988 | 87.393 → 1.682 | 121.302 → 55.205 |
| 1,000,000 dense, 2 vertices | 1.752 → 0.001 | 18.941 → 28.694 | 70.598 → 0.042 | 29.259 → 28.272 |
| 1,000,000 edges, 2 vertices | 1.386 → 0.001 | 101.996 → 1.395 | 98.402 → 1.426 | 93.090 → 1.356 |
| 1,000,000 edgegroups, 2 vertices | 1.138 → 0.000 | 61.345 → 0.038 | 54.574 → 0.034 | 62.451 → 0.035 |
| 1,000,000 spread, 8 vertices | 4.535 → 0.001 | 417.280 → 5.442 | 423.325 → 1.616 | 489.480 → 278.936 |
| 100,100 dense, 32 vertices | 8.785 → 0.001 | 14.858 → 12.402 | 56.187 → 0.005 | 10.398 → 10.341 |

The small spread case can favor the existing grid: its warmed eraser query is about .001 ms versus .033 ms in the candidate. Dense all-hit queries still inspect large amounts of real geometry and can regress. A long sweep across one million 8-vertex marks remains over 200 ms in the candidate. These measurements support shared conservative bounds and reverse topmost traversal; they do not establish a hard interaction deadline.

For all 11 fixture pairs, tap and sweep erasure bitmaps were compared byte for byte (22 comparisons, 125,000 bytes per bitmap). Duplicate emitted slots are rejected. All comparisons pass, including >700k true misses, dense hits, base-stream input and undo/redo. Node edits assert the exact last-painted slot and a valid vertex. This is an A/B behavioral check, not an independent mathematical proof of hit geometry. The fixtures do not exhaust curves, fills, multiple layers, transformed marks or every tombstone history.

Append timing drives a burst of 100 real strokes and synchronously appends/fsyncs their 100 records to a private journal, then removes it. Typical totals are 4–6 ms for 8,800 payload bytes on this APFS volume; almost all of that is fsync. This deliberately measures a serial producer/worker cost, not UIKit responsiveness, queue backpressure or physical power-loss durability. Full-session journal CRC scanning and disk I/O are excluded from replay: recovery bytes are generated one bounded record at a time, and generator CPU is reported separately.

Undo and redo model operations are checked against expected mark counts. An undo invalidates the committed bitmap, so painting its result can cost another complete cache fill. Compare `undo_input`, `undo_first_frame` and `undo_remaining`, rather than treating cheap input dispatch as complete undo latency. Eraser commit/undo timings are retained separately in the current CSVs.

## Memory and a transparency cliff

The native committed-layer cache reserves 6 MiB at 1× and 24 MiB at 2× for pixels plus a conservative equal-size image reserve. The destination bitmap, document model and CoreGraphics metadata are additional. The million-mark 2-vertex full presenter reports about 200 MiB physical footprint in the baseline and 208 MiB in the candidate. The near-million 8-vertex base-stream model alone reaches roughly 336/343 MiB. Independent per-mark allocations matter; no shared-path shortcut is used.

At small counts, avoiding the separate pick grid saves approximately 8 MiB after the first node query. At one million marks the larger shared visibility prefix raises footprint by roughly 8 MiB instead. The new budget is not a total document-memory limit. Some runs show resident memory falling while physical footprint stays stable because the host compresses pages. The machine reports normal memory pressure but already has substantial swap use, so treat absolute timing comparisons as noisy. No artificial memory-pressure injection was performed.

The active 50%-opacity layer is deliberately outside the committed cache, preserving the required single group for committed and live marks. At 100k 2-vertex marks, ordinary frames take 479/558/548 ms and reserve no ink cache. Adding a new empty active layer makes that translucent layer cacheable: its first whole-group frame is 465 ms, followed by a .68 ms hit. The point quota cannot split this transparency group without changing compositing. Any claim that cache warming always bounds frames must exclude this case.

## Reproduction and limits

This is a historical comparison of intermediate builds. Run the current source from the project root on Apple silicon with Xcode installed. The script builds the app and the native benchmark in a private temporary folder and removes that folder on exit. No frozen binaries are needed.

```sh
pixi run bash scripts/bench_vector_editor.sh 999900 spread 2 history 1 count queries
pixi run bash scripts/bench_vector_editor.sh 1000000 spread 2 history 1 pixels
pixi run bash scripts/bench_vector_editor.sh 100000 spread 2 history 1 pixels opacity
pixi run bash scripts/bench_vector_editor.sh 10000 dense 8 history 1 pixels translucent
pixi run bash scripts/bench_vector_editor.sh 1000 spread 2 history 2 pixels translucent-soak
```

The optional final argument is `queries` (skip all ink publication) or `opacity` (active/committed translucent-layer comparison). Other layouts are `dense`, `edges` (alternating corners, union blocks overlap the viewport), and `edgegroups` (256-mark corner groups let block rejection succeed). `base` replaces independent history records with a base manifest and bounded mark blocks. Vertex counts are 2–32; backing scale is 1 or 2. Erasure bitmap files include the executable basename so two variants can be compared exactly; remove only those owned outputs after comparison.

Optimized native builds pass `-Wall -Wextra -Werror`. ASan/UBSan checks pass for the C/ObjC host, cache and journal on empty rendering and 10k dense 32-vertex editing. The supplied Mojo object is not sanitizer-instrumented; leak checking is disabled for process-wide framework caches. Cached and direct paper rendering have normal premultiplied-color rounding differences: maximum channel differences 3–7/255, with reported mean errors. Baseline and candidate produce identical full and cached image hashes at one million marks. Count-only runs produce no useful image-parity evidence.

No iPad, simulator, UIKit view, real display pacing, Pencil hardware, full async recovery/append queue, import, export, file-picker or system-pressure behavior was exercised. The 8-vertex near-million synthetic stream exceeds the current 128 MiB journal budget and is a model/geometry stress case; a checkpoint/storage policy is needed to create that document through the real persistent path. No production source was edited by this benchmark. Confidence is high in the deterministic fixture outcomes, moderate in the measured relative speeds; device traces and repeated controlled runs could change the timing recommendation.

## Separate committed cache inside the active opacity group

An isolated 08:50 source snapshot under `output/vector/pencil-workspace/translucent/` compares the unchanged application with a second transparent committed-prefix cache. The first cache contains earlier layers. While drawing the active translucent layer, the application begins its usual single opacity group, blits or extends only that layer's committed prefix, draws actual and predicted live ink, then ends the group. Group opacity is applied exactly once. Caching the already-faded active layer and drawing preview after the group would change overlap and is not equivalent.

The prototype adds these host hooks without reentering Mojo:

```c
int64_t moxi_host_begin_active_ink_layer(uint64_t epoch, uint64_t count);
int32_t moxi_host_end_active_ink_layer(uint64_t completed);
```

`begin` is called inside the active layer's opacity group. A negative return requests direct drawing and has no matching application-level `end`; otherwise it returns the cached ordinal to skip and pushes the native cache context when additional geometry is needed. Draw whole marks through `completed`, call `end` to restore the enclosing group context and publish the prefix, then draw preview. Native code still pairs every successful `moxi_ink_cache_begin` with `end_prefix`, including BYPASS internally. Never draw background, UI, live or predicted samples into this cache.

Use one 32 MiB cache for earlier layers and one 32 MiB cache for the active layer, each per window. Include active layer identity, document identity, camera/fit/page offset, viewport scale and edits to existing marks in the epoch. An append can preserve the prefix; undo, redo, reordering, node edits, opacity/style changes and active layer changes invalidate it. Report another required frame while either prefix is incomplete. A failed publish returns zero before any cached image is drawn; the app retries the whole committed active range directly in the same open opacity group. Disable that failed epoch until an invalidating edit so a complete fallback frame is not followed by an incomplete rebuild. Purge the two caches together under memory pressure, only outside an open pair.

The 18-case matrix covers empty input, 10k dense 8-vertex marks at 1×/2×, 100k spread and dense 2-vertex marks, near-one-million count-only scheduling, forced cache-budget bypass and a bounded soak. It checks 15 states each: idle, live pressure, prediction, prediction clearance, estimated correction, cancellation, append, undo, redo, purge, an earlier translucent layer, two translucent layers, layer changes and zoom. All 240 pixel comparisons and 30 additional count-only scene checks pass; the worst pixel difference is 1/255 in 11 channel bytes after zoom, and the other states are byte-identical. Full direct state hashes agree between the baseline and cache prototype for every corresponding state. The count-only case has no pixel evidence. See `checked-matrix.log`, `matrix-summary.txt`, `direct-state-parity.txt` and the `checked-*.csv/log` files.

Warm times below are medians of three flushed offscreen bitmap frames. Unlike the earlier broad benchmark, these frame timings explicitly flush the destination after app rendering. Host memory pressure varied between normal and warning during this matrix, so absolute times and small differences are not stable device estimates.

| Active layer fixture | Baseline live frame | Cached live frame | Baseline first frame | Cached first frame / calls to fill |
|---|---:|---:|---:|---:|
| 10k dense, 8 vertices, 1× | 475.6 ms | 8.5 ms | 504.4 ms | 28.0 ms / 27 |
| 10k dense, 8 vertices, 2× | 716.3 ms | 187.2 ms | 538.3 ms | 124.2 ms / 27 |
| 100k spread, 2 vertices, 1× | 2390.2 ms | 11.4 ms | 1657.0 ms | 26.4 ms / 66 |
| 100k dense, 2 vertices, 1× | 622.5 ms | 5.5 ms | 663.7 ms | 17.7 ms / 66 |
| 100k spread, 2 vertices, 2× | 836.8 ms | 53.3 ms | 1025.3 ms | 65.9 ms / 66 |

Appending one actual pressure stroke at 100k spread/1× takes 13.7 ms with one new path, versus 881.3 ms repainting all committed marks. The benefit starts after the prefix is ready. Cold fill and undo can take more total CPU because each partial frame blits a full viewport: the 100k spread/1× prefix takes 2052 ms over 66 calls, versus one 1657 ms baseline frame. A 3072-point quota is not a time guarantee. Earlier translucent layers still rebuild as whole groups; zoom can remain a long atomic frame. A second cache is also not profitable when the active layer contains one mark: the 100k dense/1× two-layer hit rises from 4.9 to 9.7 ms.

The accounted cache pair is 12 MiB at 1024×768 points/1× and 48 MiB at 2×, including equal-sized image reserves. A 1366×1024-point viewport at 2× requires 42.69 MiB per full-viewport cache, so two 32 MiB caps deliberately bypass; they do not accelerate every iPad size. Approximately 96 MiB combined caps, clipping allocation to actual page bounds or tiles would be separate policy/design choices. No such change was made here.

These limits do not cap total process memory. On the 2× soak, creating a fresh image snapshot for every cache hit reached the harness's 384 MiB resident-memory guard after 60 extra frames, despite a later physical footprint near 61 MiB and only 48 MiB accounted for the two cache instances. The 1× run plateaued around 110 MiB RSS with about 19 MiB footprint. Recreating the destination bitmap and using autorelease pools did not remove this effect. This is evidence of extra framework/virtual-memory cost, not proof of a permanent leak; a retained-image experiment is measured separately below. UIKit drawing, memory-pressure purging and a long device session remain necessary adoption checks.

### Retain the unchanged published image

`translucent/retained_cache.c` is an isolated copy of the native cache with one additional owned `CGImageRef`. It creates that image when a prefix is published, reuses it on HIT, and releases it **before** clearing/rebuilding or appending to the bitmap, and on purge/destruction. `retained-image.patch` contains the small change; no native source was edited. The public cache API and accounting are unchanged. Releasing before mutation matters because retaining an old snapshot while writing can force an additional copy.

In a matched 1000-mark spread/2× rerun, the current cache reached the RSS guard after 20 soak frames. The retained-image variant completed all 200 extra frames with RSS and physical footprint both flat at 204.6/188.7 MiB. Median warm live frames were 15.5 versus 11.4 ms; the steady two-translucent-layer frame was 14.7 versus 10.7 ms. These processes also perform 15 full-reference image comparisons and cache invalidations before the soak, so this is a deliberately harsh offscreen process measurement, not the steady cache pair's exclusive memory cost. The retained variant's physical footprint is higher than the compressed footprint observed in some original-cache runs. Cold fills still generate multiple image versions; the 10k dense/2× retained run peaked above 400 MiB RSS despite its unchanged 48 MiB cache accounting. Reusing image identity prevents warm growth in this test, but does not establish a whole-process bound or an iPad jetsam guarantee.

Both original and retained implementations pass the existing native cache checks, including exact transparent-pixel parity at 1×/2×, fractional viewports, append, undo, resize/scale, invalid completion, purge and per-window isolation. Six ASan/UBSan app-host scenarios pass: both variants with injected failed publication, forced budget bypass, and live/predicted edits plus append/undo during an unfinished prefix. Opacity changes 50→25→100→50 are covered in the latter. The failure injection deliberately supplies invalid completion to exercise the same app fallback path; it does not simulate a real CoreGraphics allocation failure. The C/ObjC host/cache/journal are instrumented, the Mojo object is not, and leak detection remains disabled for process-wide framework caches. See `cache-unit.log`, `failure-matrix.log`, `safety-*.csv/log` and `focused-*.csv/log`.

## Single Quartz round stroke is a visible geometry change

The standalone `geometry` mode transcribes `Page.draw` into CoreGraphics: a compound path of Float32-projected `ink_quad` strips, followed by individual discs. It compares this with one round-cap, round-join `CGContextStrokePath` on a transparent bitmap. No geometry decimation or shader is involved. One-point marks use the same disc on both sides. All-equal points expose the stroked-path empty-shape case. The pressure-varying app path remains unchanged in the isolated `round/` source copy; only positive uniform widths with opaque per-mark color and a nonzero coordinate span are eligible. Production code would additionally need to test nonzero span after screen projection, since distinct doubles can project to identical Float32 coordinates.

| Geometry fixture | Current / round at 1× | Current / round at 2× | Maximum channel difference, 1× / 2× |
|---|---:|---:|---:|
| Simple line, 4-point width | .038 / .026 ms | .084 / .078 ms | 30 / 50 |
| Sparse 1024 samples | 3.661 / .644 ms | 5.096 / 1.248 ms | 72 / 72 |
| Dense 1024 samples | 1642.8 / 122.0 ms | 2108.4 / 89.7 ms | 22 / 37 |
| Dense 4096 samples | 14341.2 / 369.8 ms | 22128.4 / 438.9 ms | 42 / 60 |

The dense cases use a single timing sample because the original path is very expensive; shorter cases use median-of-three. Native geometry RSS stayed under 34 MiB. These are deliberately adversarial self-crossing paths, not representative average strokes. Even the round-stroke alternative exceeds an interactive deadline at 4096 dense samples.

The speedup does not preserve the current renderer's pixels. A .8-point line differs by up to 85/255 at 1×. Repeated opaque endpoint discs accumulate antialiased edge coverage, while a single stroked path stamps its coverage once. A translucent retrace is more visibly different: repeated discs become opaque at contact while the single stroke remains translucent (maximum differences 219/212 at 1×/2×). Opaque retraces also differ substantially at their edges. Single-point fallback is byte-identical; the unguarded all-zero-length stroked path vanishes. The inspected `edge-corner-{1,2}.png` and `edge-alpha_retrace-{1,2}.png` show enlarged pixel crops plus maximum-channel difference, with white compositing only for display. `geometry-{1,2}.csv` contains raw parity statistics on transparent RGBA.

Actual app A/B results confirm this is not just an isolated-probe difference. For 10k spread uniform 8-vertex marks, median full redraw changes 221→111 ms at 1× and 292→160 ms at 2×, but cached output changes 450,552/838,731 channel bytes, with maximum differences 124/76. The 1000 dense 32-vertex case changes 166→78 ms, max difference 50. The variable-pressure fallback preserves both cached and direct image hashes across variants. All normal app undo/redo, node and eraser assertions still pass. `round.patch`, `uniform-*.csv/log`, `pressure-fallback-*.csv/log` and `remaining-parity.txt` retain the experiment. A single Quartz stroke could be a deliberate new brush/rendering policy; it is not a parity-preserving optimization for existing documents. The preview pressure geometry was not changed.

## Cooperative paint time and recovery record limits

The isolated `timed/` app replaces the 3072-point paint quantum with a 6 ms geometry deadline, checked before each visible opaque whole mark after at least one mark has been painted. It still leaves complete translucent groups atomic and never splits a mark. Both A/B hosts use the retained-image cache so this comparison does not confound per-hit image creation. The deadline excludes cache blit, background, UI, scheduling and native work already in flight; it is a cooperative work budget, not a frame-time guarantee.

| Fixture | Quota / deadline first frame | Maximum fill frame | Fill calls | Total fill CPU |
|---|---:|---:|---:|---:|
| 100k spread ×2 vertices, 1× | 10.0 / 10.1 ms | 15.9 / 10.1 ms | 66 / 85 | 628 / 615 ms |
| 10k dense ×32 vertices, 1× | 22.4 / 9.9 ms | 29.7 / 9.9 ms | 105 / 246 | 1938 / 1668 ms |
| 10k spread ×8 vertices, 2× | 14.0 / 10.9 ms | 14.0 / 11.9 ms | 27 / 61 | 312 / 568 ms |

The dense case reduces fill frames over 16 ms from 102 to zero; the 100k spread case reduces frames over 8 ms from 49 to four. At 2× the extra full-viewport blits nearly double total CPU and refresh count for a small maximum-frame improvement. At a real refresh cadence this also delays complete artwork availability. Cached and direct pixel hashes match across both variants in all three fixtures. `timed.patch` is the exact suggested scheduling change if lower peak frame work is the priority. It cannot bound a single pathological mark or an earlier opacity group, as the 4096-sample probe demonstrates.

The independent `replay8192/` copy changes only the record cap from 2048 to 8192; it retains the 3 ms clock budget and 512 KiB byte budget. For 999,900 independent 2-vertex marks, replay calls fall 490→124 and CPU time 252→231 ms. For 100k 8-vertex marks, calls fall 49→40 and CPU time 55.6→52.5 ms because the byte limit binds. In these tests the maximum observed replay call is 7.1/6.1 ms for the large case, so the 3 ms cooperative deadline is not a hard latency cap. Both tap and swept erasure slot sets remain byte-identical across variants; the same real app assertions cover topmost node edits and undo/redo. No real filesystem or background dispatch queue is involved in this replay test. A higher cap is a low-complexity way to avoid underusing the existing time/byte budgets on small records; keep all three limits. See `replay8192.patch`, `replay-*.csv/log` and `remaining-parity.txt`.

The extra modes `translucent-bypass`, `translucent-failure`, `translucent-cold`, and `translucent-fresh` exercise fallback, invalid publication, edits during a partial prefix and a renewed destination respectively. The C host reuses the shared ABI reference host, but redirects its unused new SVG-import test entrypoint to an aborting benchmark-only stub; these frozen drawing app objects do not implement that later import feature. None of these results verifies SVG import or UI integration.

Focused trials finished by 09:17 UTC. Cleanup removed about 126 MiB of task-owned raw images, compared slot sets and superseded executables, retaining small PNG crops, statistics, SHA-256 checks, source copies/patches and reusable frozen app objects. The retained output directory is about 12 MiB. Production sources and the parent's `visibility.o` were preserved.
