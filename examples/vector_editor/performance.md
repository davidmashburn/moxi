# What fits in a drawing

A million two-point marks, a million Bézier curves and a million live brush samples exercise different limits. The prototype holds editable author data in memory. Its view cache, spatial bounds and derived curve samples can be rebuilt. Its local recovery journal is append-only. It does not page arbitrary documents in from disk.

## Measured behavior

These are development measurements from an Apple silicon Mac with 32 GiB of RAM, using Mojo 1.1.0 and synthetic documents on December 27, 2026. The rows use different fixtures. CPU time excludes time waiting between callbacks. RSS includes the process. Neither value predicts iPad frame cadence. Repeat the commands below on the same build before comparing changes.

| Operation | Observation | Scope |
| --- | --- | --- |
| Copy a shaded style through a million unrelated marks | Original scan measured 117 µs probing in 123 slices, about 1 µs fitting and 1–2 µs encoding and applying, 90 journal bytes | Three native eyedropper_check runs with sparse marks in front of a translated, locked reference. Excludes rendering, scheduling and storage. |
| Bend a saved compound path and ink line over 16,384 input positions | 0.127 ms, 516 knots and 129 ink points, 14,081 journal bytes | One Mac run of `ribbon_check.mojo`. Timed after sampling, excluding rendering and encoding. Straight trails with linear pressure use two frames. |
| Record a 16,384-point trail, separately stage 64 copies of a path and pressure stroke | 0.29 ms and 0.12 ms | One Mac run of `stamps_check.mojo`. Excludes host input, paint, encoding and journal writes. A two-point guide and dense collinear version produced identical bytes. |
| Capture and open a 256-object stamp, then stage a rotated copy | 60,427 bytes, 0.40 ms to capture and open, 0.04 ms to stage | One Mac run of `stamps_check.mojo`. No host preference I/O, journal writes or paint. Only the open slot is decoded. The four optional values each have a 64 KiB limit. |
| Replay 999,900 two-point marks, add 100 | 391 ms CPU over 134 callbacks, about 209 MiB peak process RSS | Portable editor with synthetic input and no pixel drawing or journal I/O |
| Select every blue mark in 999,900 alternating two-point marks | 499,950 selected in 7.6 ms CPU over eight callbacks, slowest 1.08 ms. Delete took 4.7 ms and Undo 2.0 ms | Count mode. Exact membership, cancellation, deletion and restoration checked. These timings exclude screen redraw and disk writes |
| Tap eraser on that scene | 388 hits, 12.6 ms over four callbacks, longest 4.12 ms | From pointer release to journal submission in the test host |
| Sweep (200,200) to (900,600) | 20,716 hits, 60 ms over 15 callbacks, longest 4.01 ms | Same hit counts, sums and XOR as the synchronous version. The old sweep update took 37 ms in one call |
| 100,000 editable circles in a grid | 400,000 knots, 53.4 MiB peak RSS | 7,064,672 derived query points avoided. In a separate matched comparison, retaining points took 361 MiB versus 54.5 MiB on demand |
| Erase over 99,999 coincident circles and one miss | 191 callbacks, slowest 10.9 ms in one run | Includes hiding the entire result. A single exact curve predicate, a growing array and final application can overrun the 4 ms search target |
| Search one million ordered sparse objects for a snap | 196 µs CPU indexed versus 17,536 µs full scan | Independent geometry oracle matched. Interleaving raised indexed cost to 5.2 ms. Dense overlap took 28.4 ms versus 18.7 ms full scan |
| Recover one million 64-byte commands | 490 to 124 native publications, about 484 to 200 ms CPU | Isolated host reader comparison. The app must also decode and paint. First publication grew from 0.62 to 0.90 ms |
| Draw 10,000 dense eight-point marks on a half-opacity active layer at 1× | Warm frame about 448 to 7.3 ms. Drawing a live stroke about 476 to 8.5 ms | Offscreen Quartz host. The first paint took 27 callbacks, about 600 ms total. Partial views trade completion time for earlier feedback |
| Edit an opaque layer under 80,000 of 100,000 two-point marks at 1× | Median warm 0.70 ms and live 0.63 ms versus 296 ms direct redraw. Two caches reserved 12 MiB | 1024 × 768 offscreen. First frame 11 ms plus 319 ms for 26 more frames. Cancel, undo and redo reproduced prior cache pixels. Worst difference from direct compositing was 5/255 in a channel. |
| Repeat with the active layer at 50% | Warm 362 ms → 4.55 ms, live 4.55 ms. Bitmap reservations rose from 12 to 18 MiB | 1024 × 768 at 1×. First frame 29 ms plus 559 ms for 26 more frames. Cancel restored identical cached pixels. Largest channel difference from direct rendering was 5/255. After a simulated warning, the warm median rose to 322 ms |

On an 11-inch iPad Pro simulator, I opened the generated 88,096,767-byte file, drew two gold strokes and selected all 499,950 blue marks by their source RGB. Deleting them grew the file by 1,999,825 bytes. After a fresh launch only the red and gold marks were visible. Undo appended 25 bytes and restored blue. The selection count returned to 499,950. A full repaint still took seconds. This checks the interaction and recovery path, with no claim about physical Pencil latency.

The [workspace measurements](workspace.md) document the earlier cache, culling and synchronous query comparisons. Their total times should be compared with like-for-like work. A fast pointer callback alone can mean that work was deferred.

### Transform up to 65,536 objects

A selection of dots can cost more to transform than a drawing with the same
number of samples in long strokes. Each mark has its own geometry, position
in the layer and entry in the visibility cache. Ink now refreshes the
combined bounds of a 32-mark block once per consecutive run of edits in that
block. It can also skip a directory lookup when a mark's slot number matches
its position in the layer.

Each case below rotates 65,536 pressure samples by 37° and scales them to
125%. Times are median milliseconds on an Apple M4. The two numbers in
each timing column are before and after the cache changes.

| Selection | Pivot | Apply (ms) | Replay (ms) | History bytes | Command bytes | Pivot array bytes |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 4,096 strokes of 16 samples | Shared | 2.39 → 2.35 | 2.41 → 2.63 | 1,933,568 | 16,423 | 0 |
| 4,096 strokes of 16 samples | Per object | 3.03 → 2.69 | 2.57 → 2.68 | 1,933,568 | 81,968 | 65,536 |
| 32,768 lines | Shared | 11.66 → 9.03 | 11.94 → 9.05 | 4,456,704 | 131,111 | 0 |
| 32,768 lines | Per object | 11.84 → 9.82 | 12.32 → 9.62 | 4,456,704 | 655,408 | 524,288 |
| 65,536 dots | Shared | 23.98 → 17.22 | 22.72 → 17.05 | 7,340,288 | 262,183 | 0 |
| 65,536 dots | Per object | 24.50 → 19.82 | 25.00 → 19.82 | 7,340,288 | 1,310,768 | 1,048,576 |

The biggest gains were on the lines and dots. Both stroke replays were
slower in this run. These are local measurements under shared load.
Even the faster dot edits can take longer than a 60 Hz frame. Physical
iPad latency remains unmeasured.

History includes retained geometry and bookkeeping. The pivot array is
temporary. Command sizes exclude framing. Ink records the resolved pivots
so a later change to stroke bounds cannot move old edits on reload.

Run `mojo run -j 2 -D ASSERT=all -I src -I examples/mobile/vector-editor tests/vector_editor/transform_check.mojo --bench`
and compare the `BATCH` lines. The baseline was `b087f988`. We ran the
baseline, the new build twice, then the baseline again. Each run warms up
both pivots before nine pairs in alternating order, for 18 measured trials
per build, selection and pivot. Apply starts with the selection and matrix
ready and includes finding individual centers, staging geometry, encoding
the command and exchanging geometry. Replay starts with the command in
memory. Each trial checks the geometry after replay and both undos outside
the timer. Timings exclude opening the panel, drawing the frame and writing
to storage.

### Eyedropper and Behind on a sparse layer

A cached group of 32 marks can often be ruled out with one bounds test.
Counting all 32 against a limit of 8,192 positions spread a short search
across many updates. Eyedropper and Behind now have a separate allowance
of 32,768 rejected blocks per update, shared across layers and the wrap
back to the front. They keep the existing limits on individual positions
and samples. The scan reuses the visibility cache.

| Search through a million unrelated dots | Position budget | With block allowance |
| --- | ---: | ---: |
| Eyedropper, front dot hidden | 123 calls, 220 µs | 1 call, 146 µs |
| Behind, front dot selected | 123 calls, 238 µs | 1 call, 144 µs |

Both modes found the same back dot. On an Apple M4, each of ten processes
averaged 50 complete queries per mode. The table reports the median of
those averages, rounded to microseconds. These are native elapsed times
without waits between calls. The editor advances each pending search once
per update. The test excludes display scheduling, drawing and pen latency.
The translated gradient in the earlier style test is a different fixture.

Dense overlap can still require many updates. With 16,386 misses on
alternating sides of a tap, the block bounds span the tap and both modes
need three calls. Dropping the cache also restores individual checks.

To repeat, build [hit_frame_check.mojo](../../tests/vector_editor/hit_frame_check.mojo)
with `mojo build -j 2 -O3 -D ASSERT=all -I src`. Run ten times with
`--million`, adding `--reverse` on alternate runs to swap the order of the
two modes. The program reports nanoseconds per query.

### Skipping pages in a million-object drawing

Ink combines 128 consecutive blocks into one bounding box for each full
page of 4,096 marks. A miss skips the whole page in either direction.
A move expands the box if necessary. Moving the mark back can leave a
larger box and cause extra checks. This keeps a single drag from having to
rescan 4,096 marks. In the million-box test the index grew from 33,167,360
to 33,175,552 bytes, an extra 8 KiB inside the same 32 MiB budget. When
that budget runs out, Ink still checks every uncached position.

| Median elapsed time per search on Apple M4 | Blocks only | Blocks and pages |
| --- | ---: | ---: |
| 16 visible boxes, spatial order, forward | 40.56 µs | 0.63 µs |
| Same, reverse | 36.06 µs | 0.63 µs |
| 16 visible boxes, scattered order, forward | 655 µs | 661 µs |
| Same, reverse | 934 µs | 946 µs |
| Eyedropper, one million unrelated dots, frame allowance | 99.51 µs | 1.47 µs |
| Behind, same stack, frame allowance | 137.18 µs | 1.49 µs |

Scattering nearby marks through the display list defeats most page skips.
The small slowdowns here were within the spread of the runs. These native
searches exclude drawing and input delivery. The dot tests still took one
call with the frame allowance and 123 with the position budget. With the
position budget, Eyedropper went from 143 to 16 µs and Behind from 141
to 16 µs. The earlier table shows a separate run before page skipping.

Compare `b6fdbb3d` and `2282a7b1` with Mojo 1.1.0 and the build flags above.
For [visibility_pages_bench.mojo](../../tests/vector_editor/visibility_pages_bench.mojo),
run the two builds in A-B-B-A order three times. Each process measures
12 views per layout after two warmups, alternating the first direction.
Take the median of 72 averages of 16 searches per layout and direction.
Each search checks order, overlap and count. Each batch checks the sum
of the recovered ordinals. For the dot tests, use the hit probe recipe
above with five A-B-B-A cycles, alternating mode order within each build.

### Moving objects one step in the stack

For **Raise** or **Lower**, only the adjacent visible neighbor of each
selected run can trade places with that run. Ink keeps these positions
and the selection in paint order. The temporary lists for two distant
marks now need at most four positions, two selection ranks and four
destinations, regardless of the gap. Undo keeps the same permutation
cycles. When there are fewer moved marks than blocks in the span, Ink
rebuilds only the affected visibility blocks.

| Median time for Raise and Undo on Apple M4 | Full range | Neighbors |
| --- | ---: | ---: |
| First and penultimate dots of 65,536 | 1.52 ms | 1.47 µs |
| Every other dot of 65,536 | 10.50 ms | 9.23 ms |

The dense timings overlap considerably. These are model operations on
a busy Mac, including selection reset and excluding rendering, file I/O
and input. Compare `a8daf9a6` with `b8ea9d4d` using
[stack_steps_bench.mojo](../../tests/vector_editor/stack_steps_bench.mojo)
built with `-O3 -D ASSERT=all -I src`. Run the two binaries in A-B-B-A
order twice. Each process discards one warmup and reports 12 batch
averages per case, 32 repetitions for the pair and four for the dense
selection. The table uses the median of 48 batch averages per cell.

With the updated benchmark, pass `--million` to the executable to place
the pair at opposite ends of one million dots. In one separate run the
median of 12 averages of 1,024 steps with undo was 1.00 µs. The process
peaked at 126 MiB resident including creation of the whole drawing,
measured with `/usr/bin/time -l`. The old code refused this step.

## Drawing over a large scene

The editor leaves up to eight small objects, including filled shapes and editable paths on the active layer outside the cached background once there are at least 1,024 marks beneath them. Each can contain at most 16 brush samples or path anchors, with 64 total. The display emits native cubic commands directly. Undo and Redo can then redraw just those strokes. Crossing the cached boundary, changing other objects or losing the bitmap can still require a full repaint. This reuses the existing images. The cost is a small amount of extra drawing on warm frames.

Pencil’s optional Shapes pass runs once at lift and looks only at the live stroke. It makes a fixed number of linear passes over up to 4,096 positions. It stores at most four polygon candidates and uses area moments for ovals. A miss continues to normal Pencil fitting. In one local Mac run of `sketch_shape_check.mojo`, recognizing a 4,096-position oval took 82 µs. Adding the path to an empty drawing and encoding its 459-byte command took another 21 µs. These figures exclude input delivery, painting, journal admission and disk writes.

For open strokes that miss the straight-line test, Ink fits a circular arc through the first and last samples. It weights the fit by distance traveled and checks each sample and the intervening chords. Straight runs count as a single gap even when input events subdivide them. The fit uses constant scratch space and produces at most seven cubic segments. In one local Mac run of `sketch_arc_check.mojo`, recognizing a 203° arc from 4,096 positions took 35 µs, excluding drawing and storage.

In a Chrome test with 4,608 small background paths, undoing one short Pencil path and redoing it each went from 4,608 offscreen background fills to zero. The test counts Canvas calls, excluding compositor and input time. A Pencil stroke may change along its entire length when fitted, so it remains outside the backing image until lift or until it exceeds 4,096 positions.

On a 999,900-mark opaque background in a 1024 × 768 Quartz viewport at 2×, the earlier single-stroke Undo repainted the scene in 261 callbacks and about 4.1 seconds of work. Keeping the recent strokes separate took one callback. In the integrated four-stroke check, Undo took 0.56–0.95 ms and Redo took 0.55–0.68 ms. Every step matched the cached image hash for that state. A cold comparison can differ by up to 4/255 in an antialiased channel in the tested cases. On a 50% layer, one 2× Undo still took about 22 ms. These are host timings, excluding display scheduling and physical input latency.

For cold images the 60 Hz host usually allows 10 ms of geometry work at rest, with a 32,768-point ceiling. During contact it targets 1.5 ms and 3,072 points. The renderer checks the clock between batches and keeps opacity groups intact. Initial zero-delta callbacks use the smaller point limit. In a matched million-mark test the 2× fill fell from 651 callbacks to 335–388 with the same final pixels. One integrated 999,900-mark run used 312 callbacks and 3.55 seconds of paint work. At 60 callbacks per second that still takes at least 5.2 seconds, plus document replay. A single translucent 65,536-point mark took over a second to paint at rest. These time budgets are targets, not deadlines Quartz can enforce.

## Very long strokes

A single tangled path can stall Quartz even on a one-object canvas. On a 30,000-sample synthetic loop with variable pressure, painting one opaque mark at 1× took a median 5,913 ms in the isolated Mac renderer. Breaking it into blocks of at most 256 connecting strips and their matching discs took 69.8 ms. At 2× the same comparison was 6,847 to 68.7 ms. These numbers measure a full redraw. During drawing the viewport cache holds the settled prefix of the mark. At least the last 136 samples and all predictions stay outside it, so late estimates can still change the end of the stroke. Cancellation invalidates the prefix. No extra image is allocated for it.

In the workspace benchmark with 1,000 background marks, a repeated 30,000-sample frame drew 304 live discs. One measured frame at 1× took 0.86 ms on an opaque layer and 3.20 ms on a 50% layer. At 2× the times were 1.61 ms and 9.78 ms. Repeated frames at larger resolutions can cost much more. A separate 939-frame simulation at 2× and half opacity reached about 419 MiB process RSS even with 72 MiB of explicit image reservations.

On lift, the renderer finishes the stroke inside the original cached image. It verifies the revision, layer, image epoch and prior count before keeping those pixels. The journal always receives the whole editable stroke. With 1,000 background marks, a 30,001-point stroke previously repainted 32,001 discs on lift. Reusing the prefix drew 305. At 2× the first post-lift frame fell from 74.8 to 2.3 ms for opaque layers and from 84.5 to 11.3 ms at half opacity in a representative Mac run. Cache eviction still requires repainting.

Only the on-screen renderer splits strokes. It retains the old path for 392 or fewer points, fills and partially transparent marks. Layer opacity is applied to the group after drawing. On the synthetic opaque loop, the two silhouettes agreed to within one device pixel. Antialias coverage changed by up to 207/255 in an edge channel. Neither saved geometry nor PNG uses these display batches. Raster export of pathological strokes can still take seconds.

New strokes pause at 600,000 samples so a single stroke still fits the editable SVG limit. Cancel or lift to finish. A count-only test cancelled one oversized stroke, committed another, then added a two-point line. Peak RSS was about 221 MiB. Older journals can contain larger marks. Their original samples are preserved, though a very large mark may prevent editing through SVG or saving a copy. The journal and available disk must still have room.

### Stroke buffer capacity

Canceling in `Studio` releases the sample, vertex and quad lists. The lower-level `LiveInk.cancel()` keeps reservations by default for clients that reuse a buffer. In a 600,000-sample test, those three lists together reserved 160 MiB while drawing. After cancellation they reserved zero, and the next dot took one 24-byte vertex. The mobile app previously did its own cleanup after cancel. Prediction buffers still hold space for up to 16 estimates.

On lift, `Studio` drops the samples and quads first. It moves the vertices directly unless at least eight slots and a quarter of the allocation are unused. In that case it copies the authored vertices into an exact-size list. The staged original for a mirror operation already required a copy and now also uses the exact count.

Eight alternating pairs of release builds on an M4 measured the following medians for `Studio.commit()` alone, excluding rendering and journal writes. Each row used a fresh document. Capacity counts vertex slots only, independent of allocator overhead or resident memory.

| Samples per mark | Marks | Vertex bytes per mark before → after | Commit time per mark before → after |
| ---: | ---: | ---: | ---: |
| 129 | 1,550 | 6,144 → 3,096 | 1.09 → 1.56 µs |
| 8,193 | 24 | 393,216 → 196,632 | 58.6 → 63.1 µs |
| 30,000 | 6 | 786,432 → 786,432 | 206 → 218 µs |
| 600,000 | 1 | 25,165,824 → 14,400,000 | 4.46 → 5.07 ms |

## Recovery space for freehand strokes

Ink chooses a precision for each column of a completed stroke. Every x must survive conversion to Float32 and back bit for bit before Ink uses four bytes for x. The same test applies separately to y and width. Tiny nonzero values below the normal Float32 range stay at eight bytes. A constant width, including its zero sign, appears only once. Each stroke has an 11-byte header. The host adds its own framing.

| Single stroke on layer 1 | Previous payload | Current payload |
| --- | ---: | ---: |
| One point, simple coordinates and width | 40 B | 23 B |
| Two points, flat six-point brush | 64 B | 31 B |
| Three pressure samples through the editor | 88 B | 59 B |
| 32-point fill, simple coordinates and flat width | 784 B | 271 B |
| 32 points, all values need Float64 and width varies | 784 B | 779 B |
| 600,000 pressure samples through the editor | 14,400,016 B | 9,600,011 B |

In the Mac workspace benchmark, adding 100 three-point strokes to 999,900 marks wrote 5,900 payload bytes. Including the native 24-byte envelope per record, the burst used 8,300 bytes instead of 11,200. The stroke-limit check cancelled one oversized gesture, kept exactly 600,000 actual points from the next and accepted another stroke. Peak process RSS was about 225 MiB. The editor retains the same Float64 vertices in memory. A smaller file can now hold more of them.

Run `ink_wire_check.mojo --million` with assertions enabled to repeat a two-point record a million times without retaining a scene. One Mac run averaged 54 ns to measure and encode versus 62 ns before, and 65 ns to decode versus 132 ns. For 600,000 samples with all three columns exactly representable in Float32, five passes averaged 4.4 ms to encode and 4.9 ms to decode. Those payloads used 7,200,011 bytes. These timings exclude drawing, history, host queues and disk access.

For a 32-point filled outline with constant width, 10,000 repetitions averaged 770 ns to encode and 616 ns to decode, compared with 764 ns and 2,164 ns for the old format in the same run. The compact writer tests precision and checks the fill area. It can cost more CPU even when the result is smaller.

History-free copies use separate blocks. A two-point stroke costs 88 bytes in the original block including 24 bytes for the layer and translation. That extra placement alone can exceed the payload of a compact tap. The compact block format below applies to copies and editable imports independently of ongoing drawing.

The editor checks the actual size before committing a single stroke. Optional taper points still use the conservative legacy estimate. Mirrored and behind gestures, Pen paths, archive interchange and editable SVG keep their existing formats. Old journals open without conversion. Earlier builds may stop reading at the first new stroke. Export editable SVG before switching to one.

## Large selections

**Select same** and **Select all** visit up to 131,072 layer entries and 131,072 freehand vertices per callback. A single uncached long mark can span callbacks. Fill color and combined paint read gradient stops and use smaller limits of 16,384 entries and 16,384 vertices. Editing waits for completion or cancellation. The previous selection remains usable on cancellation.

The result holds ordered slot indices and aggregate bounds. Original curves and pressure samples stay in place. Indices grow on demand until 4,096 matches. The next match reserves enough space for every remaining candidate, subject to the result limit. At most 4,096 existing indices move in a growth step. When capacity exceeds twice the final count, the scan copies into an exact-size list before handing it to the editor. Each copied index costs one unit of the entry budget.

### Combining selection properties

**Combine** uses one scan, one reference object and one result list. On
each candidate, an exact **Fill & stroke** match covers the other paint
checks. **Object kind** still matters because a filled mark and an editable
path can have the same paint. **Fill color** already checks primary RGB.

| Selection | First combined scan | After inlining and skipping redundant checks | Result indices |
| --- | ---: | ---: | ---: |
| 1,000,000 dots, RGB alone | 24.15 ms | 16.21 ms | 8,000,000 bytes |
| Same dots, RGB, stroke, opacity and kind, tolerance 4 | 34.57 ms | 26.97 ms | 8,000,000 bytes |
| 65,536 bordered gradients, all seven properties, tolerance 16 | 12.74 ms | 7.94 ms | 524,288 bytes |

These are local M4 Mac timings against `c8206c73`, with `-O3 -D ASSERT=all`.
Each of six alternating pairs ran eight scans per case on the same scene.
The table gives the median of the six run medians after discarding the
first scan in each run. Times include result allocation and publication
and exclude scene creation and rendering. The dots took eight callbacks
and the gradients took four. The `--million` check below runs one scan
per case and reports the largest callback and index capacity.

### Selecting long strokes

After matching the paint, Ink can reuse a mark’s exact drawing bounds.
They already include any translation. This needs no second bounds table.
A missing or invalidated entry still takes the incremental route through
the original vertices.

The table shows median times over 12 alternating pairs on an M4 Mac.
Both builds ran the same `same_paint_check.mojo --million` fixtures with
`-O3 -D ASSERT=all`. The baseline used the scan from `5a9d9e07`. Each
stroke has 256 pressure samples. Each dot has one. Timings include result
allocation and publication and exclude scene setup, redraw and storage.

| Selection | Before | With reuse | Callbacks before → after |
| --- | ---: | ---: | ---: |
| Same RGB, 8,192 strokes | 14.40 ms | 0.16 ms | 16 → 1 |
| All 8,192 strokes | 14.78 ms | 0.10 ms | 16 → 1 |
| All 8,192 strokes after releasing the cache | 15.25 ms | 15.79 ms | 16 → 16 |
| Same RGB, one million dots | 29.42 ms | 21.11 ms | 8 → 8 |
| All one million dots | 24.68 ms | 15.70 ms | 8 → 8 |

The published results still reserve 65,536 bytes for the strokes and
8,000,000 bytes for the dots on this 64-bit host. The largest observed
callback for Select All on a million dots took 3.42 ms with reuse.
These measurements do not include physical iPad input or frame timing.

### Inverting a selection

Invert walks the current layer and the sorted selection together. It skips
selected marks before reading their geometry. Each remaining selected slot
reduces the maximum possible result by one. This keeps a small result at
the front of the layer from reserving space for every object behind it.
The original selection stays available until publication or cancellation.

The million-dot fixture in `same_paint_check.mojo --million` excludes a
contiguous tail. These are medians of 12 runs on an M4 Mac with
`-O3 -D ASSERT=all`. Each case took eight callbacks. The byte counts cover
the new slot list only, sampled after each callback. They exclude the
existing selection, the document and allocator overhead.

| Selected before | Selected after | New slot bytes | Median scan |
| ---: | ---: | ---: | ---: |
| 1,000,000 | 0 | 0 | 11.88 ms |
| 995,903 | 4,097 | 32,776 | 11.90 ms |
| 500,000 | 500,000 | 4,000,000 | 17.01 ms |
| 1 | 999,999 | 7,999,992 | 19.65 ms |

The longest individual callback took 13.67 ms. These timings exclude
redraw and do not establish an iPad frame rate.

### Memory and time on a million-object layer

The older scan reserved 8,000,000 bytes for indices even for a single match. The table compares that scan with the new one on the same M4 Mac in nine alternating pairs on December 29. Build `examples/vector_editor/same_paint_check.mojo` with `-O3 -D ASSERT=all -I src` and run with `--million`. The first ten cases share a layer of one million single-sample marks. The last uses 65,536 bordered three-stop gradients. Times cover allocation through publication, excluding scene setup, display scheduling and rendering. The slowest column gives the largest individual callback observed across the nine runs. Slot bytes are reserved capacity after publication on a 64-bit host.

| Matches | Median ms, old → new | Slowest ms, old → new | Calls, old → new | New slot bytes |
| --- | ---: | ---: | ---: | ---: |
| First mark only | 10.47 → 9.13 | 2.52 → 2.38 | 8 → 8 | 8 |
| First 4,096 | 9.34 → 10.06 | 2.54 → 2.50 | 8 → 8 | 32,768 |
| First 4,097 | 10.35 → 10.20 | 2.55 → 2.21 | 8 → 8 | 32,776 |
| Last 4,097 | 9.20 → 9.83 | 2.36 → 2.26 | 8 → 8 | 32,776 |
| Every tenth | 19.52 → 15.78 | 3.77 → 4.07 | 8 → 9 | 800,000 |
| First quarter | 15.46 → 14.40 | 7.01 → 5.02 | 8 → 10 | 2,000,000 |
| First half | 18.63 → 17.23 | 5.33 → 4.20 | 8 → 8 | 8,000,000 |
| All by RGB | 31.66 → 30.39 | 6.56 → 13.52 | 8 → 8 | 8,000,000 |
| All by stroke color | 28.39 → 24.82 | 5.70 → 10.74 | 8 → 8 | 8,000,000 |
| Whole layer | 25.09 → 24.30 | 4.64 → 4.55 | 8 → 8 | 8,000,000 |
| All gradients by combined paint | 17.40 → 16.63 | 5.47 → 5.40 | 4 → 4 | 524,288 |

**Temporary costs.** The first-quarter case held 10,000,000 bytes of indices while copying and needed two extra callbacks. The first 4,097 hits briefly needed 8,032,776 bytes across both lists. That copy fits inside one callback, so the benchmark’s `sampled` count at callback boundaries misses the overlap. The last 4,097 hits avoided the large reservation entirely. A previous selection can still hold another 8,000,000 bytes. Across each full benchmark process, median peak RSS from `/usr/bin/time -l` rose from 147,374,080 to 150,011,904 bytes.

The dense RGB run’s median worst callback was 4.86 ms before and 4.75 ms after, despite the larger single maximum. These measurements show substantial timing variation. They establish neither a general speedup nor a frame deadline on an iPad. Move, recolor, delete and history commands have separate costs. Copy and Transform are limited to 4,096 marks.

## Simulator stress document

Running `pixi run bash scripts/bench_vector_editor.sh 999900 spread 2 base 1 count fixture` generates a fresh private directory under `output/ink-fixture-*`. The 88,096,767-byte journal contains 3,908 frames. Use only a fresh test app container with a separate bundle identifier on a disposable simulator. Before first launch, copy the file to `Library/Application Support/<test bundle id>/Working Drawing.journal` inside that container. Never replace an existing journal.

On an 11-inch iPad Pro simulator, the original full-page view took roughly 20 seconds to finish drawing from launch. Two new strokes survived a relaunch. Undo removed just the second stroke and Redo restored it. In the initial implementation each history change triggered another full-page repaint. Repeating this check after adding the small stroke cache kept the entire background visible during Undo and Redo. The process reached roughly 502 MiB RSS in one observation. This includes the host and graphics resources and is not a physical iPad measurement.

## Exporting large drawings

The display used to advance one slice per callback, even if the work took only a fraction of the frame. A Mac harness compared that behavior with the [current writer](drawing_svg.md#how-the-app-keeps-large-saves-bounded) on the same two-point marks with integer coordinates. The following counts exclude picker interaction. Elapsed time on a device also depends on the display rate, I/O and the host queue.

| Export | File size | Earlier callbacks | Current callbacks | At 60 callbacks/s |
| --- | ---: | ---: | ---: | ---: |
| Plain, 1,000,000 marks | 127,566,223 bytes | 7,813 | 247 | about 4.1 s |
| Editable, 800,000 marks | 223,047,383 bytes | 18,751 | 2,304 | about 38.4 s |

Four streamed comparisons matched byte for byte. The editable case includes a counting pass and used 3.94 seconds of producer work compared with 2.50 seconds before. The longest callback in that run took 2.68 ms. Separate asynchronous writer checks included cancellation while blocked and peaked at 1,064,960 queued bytes under a 2 MiB cap. The timing budget is soft.

The spread-out 999,900-mark stress drawing above has longer coordinates. Its editable projection plus model would need 642,875,312 bytes. The counting pass rejects it without submitting any bytes to the writer. In the simulator, after two additional strokes and a delete/undo cycle, the journal stayed at 90,097,421 bytes across the failed save. Plain SVG reached the picker with 999,902 paths in 229,224,611 bytes. Cancelling removed the staged file. That SVG exceeds the ordinary import limit. Preserve the native drawing for editing.

In the original simulator test, Files reported 42 MiB of journal capacity left. **Save a copy without history** opened an 88,097,471-byte drawing with 43.9 MiB left and no available Undo or Redo. The 999,902 marks and the visible page pixels matched. The 90,097,421-byte original remained on disk. This recovered space inside the journal at the cost of a second file.

### Writing the editable model

The writer now takes 57 bytes of drawing data at a time and converts
them to one 76-character base64 line. It reuses the input and output
buffers across calls. Text and encoded lines both use bounded span copies
into the stream. The checksum still covers the original bytes and the
last line includes only the required padding.

Seven alternating pairs on an M4 Mac compared this writer with
`15d1e9e4`. Both examples triggered the counting pass. Median producer
times include counting, writing the editable model and projecting the
visible artwork. A turn allows up to 32 slices and yields after a slice
if 2 ms have elapsed.

| Drawing | SVG bytes | Median producer time | Median turns |
| --- | ---: | ---: | ---: |
| One 600,000-point stroke | 22,987,220 | 1,071 → 322 ms | 581 → 246 |
| 800,000 two-point strokes | 224,611,523 | 8,213 → 2,172 ms | 3,921 → 1,425 |

The second example still took 37,502 slices. Its total time ranged
from 7.43 to 8.50 seconds before and 2.06 to 2.35 seconds after.
These are back-to-back calls into a counting sink. They exclude
document construction, frame waits, file I/O and host backpressure.
Run `tests/vector_editor/drawing_svg_check.mojo` with `--save` in an
optimized build to repeat the two workloads. The measuring and model
columns overlap because model encoding also runs during measurement.

### Opening the editable model

Ink decodes a complete 76-character line when all 57 model bytes fit
the declared length and the line is already in the read buffer. A split
line, header or short tail still decodes four characters at a time. The
reader checks the checksum as it consumes each byte. It compares the
regenerated SVG with the visible artwork in contiguous spans before it
releases the document.

Seven alternating pairs of optimized builds on an M4 Mac compared
`ad6ca169` with this reader on the two files above. Median time includes
opening the file, reading it, reconstructing the drawing and verifying
the visible artwork. It excludes rendering and host handoff. No caches
were cleared between runs.

| Drawing | Read calls in both builds | Median open time | Of which, projection-only calls |
| --- | ---: | ---: | ---: |
| One 600,000-point stroke | 2,808 | 511 → 232 ms | 114 → 90 ms |
| 800,000 two-point strokes | 27,420 | 3,982 → 1,654 ms | 1,457 → 768 ms |

In an empty scratch directory with space for both files (248 MB), run
the optimized `drawing_svg_check` with `--open-fixtures` once and then
`--open-bench` for each measurement. Columns give marks, points per mark,
read calls, projection-only microseconds and total microseconds. Each
call to the decoder allows 4,096 points and 4,096 marks, as in the
editor. The call that crosses from model to projection counts only
toward the total.

### Compact history-free copies

The same 999,900-mark fixture now saves in **60,099,567 bytes**, down 31.8% from 88,096,767 bytes. That leaves 70.7 MiB under the 128 MiB journal limit. Each two-point mark needs all three Float64 columns. Its 60 bytes include one placement flag and an 11-byte header. Two translation doubles follow the flag only when needed, including for negative zero. The original drawing stays on disk. Allow enough free space for both files. Older versions can stop at the first compact block.

An independent reader unpacked each mark, reconstructed the original frames and checked them byte for byte, including layer, color, placement and sample bits. Reopening the compact file and saving a second copy reproduced the entire file exactly. A block holds up to 256 marks and targets 256 KiB. The reader validates all members before moving their geometry into the drawing. Pen records still stand alone. Erased marks are omitted, while hidden and locked layers survive.

Five paired Mac runs alternated the old and new executables. Each process opened the file, replayed the marks and wrote another file through the native journal. Median replay after opening fell from 559 ms to 260 ms. Median copy time rose from 552 ms to 755 ms, with a file sync for every record in both cases. Median user CPU for the whole process fell from 740 to 450 ms and median system CPU rose from 320 to 530 ms. Peak resident memory ranged from 166 to 168 MiB for both formats. These are fresh processes with no filesystem cache eviction, UI, rendering or device measurements.

The writer checks up to 2,048 slots at a time before writing the page. It keeps the original ceiling of 699,048 points for a single mark, so even a fully translated Float64 stroke fits the 16 MiB record limit. It rejects larger legacy strokes before allocating a record or starting a partial copy. A single mark can exceed the usual block target.

### Saving a private drawing

The Apple and Android hosts write copies and imports to a private file. The native journal syncs its new header, accepts bounded records and syncs the finished file before the host can publish it. A failed staged append, mixed write modes or a failed final sync disqualifies the copy. Closing the file alone never publishes it. An interrupted operation can leave a private file behind. File sync alone cannot guarantee that a directory rename survives power loss. Live edits still sync on each append.

With the same compact fixture, five more paired Mac runs measured median copy time of **198 ms** with staging versus **623 ms** with immediate sync. Both writers reproduced all 60,099,567 bytes. A separate native counter check showed two syncs instead of 3,909 for 3,908 records. Median process CPU across open, replay and copy was 420 ms user and 100 ms system with staging, compared with 420 ms user and 420 ms system before. Peak resident memory stayed between 166 and 168 MiB. These fresh processes alternated order without cache eviction. They exclude host scheduling, publication and reopening. Each record still takes a separate editor call. Android also performs the final copy sync on the UI thread.

### Scheduling a copy

Android and the browser now group up to 32 editor calls in a turn. They check elapsed time after every call, including steps that validate artwork without writing it. After 2 ms they yield until the next display frame. A single large record, a slow write or the final Android sync can still exceed that target. Apple's background writer continues to accept one record at a time.

With 2,048 Pen paths imported from SVG, Chrome 159 and WebKit 27.2 needed 65 turns to produce 2,050 records in one instrumented run, down from 2,050 turns. From the first call through IndexedDB commit, Chrome took 1.10 s and WebKit took 1.15 s, down from 34.19 s and 34.21 s respectively. Producing the records took about 1.06 s of that time, including waits for display frames. These local browser timings exclude reopening and rendering. They do not predict performance on a tablet. The browser still holds all staged records in memory and submits the entire transaction in one turn.

Run `tests/vector_copy.py --engine chrome` or `--engine webkit` with Python and Playwright after building the hosted editor. The test checks for a frame between turns, injects both a synchronous request failure and an asynchronous duplicate key, then retries, reopens and checks the exported paths.

## Pen copy

Pen copy keeps the pressure stroke and fits a second, constant-width line. It preserves the chosen sample as a node and requires a continuous centerline error bound of 0.5 display points at the fitting zoom. It can change tangents, close crossings and fine detail. Five synthetic comparisons against Inkscape at 1× matched a sharp corner and a cusp exactly. The other three fixtures needed up to two pixels of antialias allowance. Keep the original when the distinction matters.

In the [fitting checks](../../tests/vector_editor/smooth_check.mojo), two 600,000-point lines became 294 and 573 anchors. The second took about 75 ms of CPU in 512-unit steps and used about 859 KiB of temporary cursor storage in addition to the original. The editor checks elapsed time after 1,024 units and targets 1.5 ms per callback. Publishing and journaling the final path are separate costs. The fitter rejects inputs above 600,000 points, 4,096 output knots or 32 million work units. Cancellation and rejection leave the drawing unchanged.

## Limits and fallback behavior

- A document has at most 64 layers, 1,048,576 mark slots and 1,048,576 author knots. Four knots per ellipse exhaust the knot budget at 262,144 ellipses even with no other curves. Undoable deletions still occupy storage. Each authored path is limited to 4,096 knots and 32,768 derived samples.
- A curve stores knots, width, a conservative bound and a sample count. Exact fill and sweep tests flatten candidates on demand. The [visibility index](visibility.md) can skip groups of 32 rows. On a memory warning, the app drops up to 32 MiB of bounds once any current erase or selection scan finishes or is cancelled. Marks, knots and undo remain. A layer with unindexed rows stays on the slower fallback for those rows until replay rebuilds its index. The caller must cancel cursors before starting a conflicting preview or replacing a document.
- **Cut ink** shares that visibility query. It advances through at most 128 ordinals or 512 pressure segments per chunk, resuming inside a stroke. The input trail is bounded at 2,048 positions. The journal takes a three-byte header plus 20 bytes per merged interval, up to 512 intervals. Publication stages up to 65,536 source samples and merges the fragments in one pass over a span of up to 65,536 positions. Undo compacts in the opposite direction. The temporary run list scales with the number of splits. Geometry history shares the 16 MiB limit. In a single local Mac run of `cut_check.mojo --large`, a tap through the last of a million spaced vertical lines took 362 μs for setup and search (7,813 chunks, one segment tested), 15 μs for publication and 23 bytes in the journal before framing. This favorable sparse case excludes painting, host input, persistence and undo. A second million-line run with 512 precomputed cuts took 0.641 ms to publish over 2,048 positions and 1.934 ms over 65,536 positions. Undo and redo of the larger span took 1.053 ms and 1.003 ms. These figures exclude dense hit testing and do not predict iPad frame time.
- Large erasures queue up to 2,048 segments, use one bit per mark for deduplication, and keep distinct hit slots until commit. One step targets 128 ordinals or 8,192 samples. Input overflow, cancellation or an invalidated snapshot discards all tentative hits. The UI may show the cursor before the deletion appears. An erase is a single undo step.
- Snapping runs only when enabled. It searches visible layers, including locked guides, for nearby centers and anchors. It checks a 0.75 ms deadline between bursts of 512 units and skips an incomplete query. A dense drawing may therefore snap less often. Snapping never changes freehand pressure samples.
- The Apple host reserves at most 96 MiB per window for image caches. Each writable bitmap can use up to 24 MiB and has an equal reserve for its published snapshot. Under that ceiling the host keeps up to four snapshots. To make room it can release idle bitmaps, preferring to keep the primary writable. Three ranges need space for at least four pixel buffers and four ranges need five. A snapshot alone can serve hits. Appending needs a fresh bitmap and a pixel copy if that range lost its writable storage. A change in viewport size or scale releases the old images first. This allowance excludes the display framebuffer, compositing, export buffers and the document. Large viewports can fall through to direct rendering. A warm cache hit says little about panning or first paint.
- An opaque active layer shares its bitmap with the lower stack. Above the live stroke, the second bitmap can hold upper layers in paint order, including their own opacity groups. A probe runs once per view or content change and looks for 1,000 potentially visible, unerased upper marks within 32,768 paint positions. Smaller stacks paint directly. At 2× on the desktop, caching 100 cheap two-point marks took 1.82 ms versus 1.77 ms direct. At 1,000 the comparison was 2.11 versus 6.07 ms. Very sparse or expensive paths can defeat the heuristic. At reduced active opacity the second bitmap is needed inside that layer's transparency group. The upper stack can then use a third image, subject to the same visibility probe and the total memory limit. On a memory warning the host drops all cached images and disables the third and fourth for the lifetime of the window. In either fallback the upper artwork draws directly. On Apple hosts at 2×, four snapshots and two writable bitmaps fit at 834 × 1210 points (92.39 MiB). At 1032 × 1376 only three snapshots and one writable bitmap fit (86.67 MiB). Transparency groups still have to complete as a unit, which can make a cold frame slow.
- A failed bitmap allocation or snapshot falls back to a full draw and stays there for the same epoch and viewport. Restarting a partial fill after displaying the full image would make finished strokes disappear. The cache retries on a content or viewport change or explicit purge.
- Local recovery allows 128 MiB per journal, 16 MiB per record and 24 MiB of pending payloads or 8,192 pending commands, whichever fills first. The 72-byte counter tracks each frame until its write and sync complete. The editor checks a command and any initial page header together before changing undo history. A banner appears at 8 MiB of journal space remaining. This measures space inside the journal limit, independent of free space on the device. A read publication holds up to 8,192 records and 512 KiB of payload, or one larger record. A long history can fill the journal before reaching the object limit. A copy with no history can be smaller after many edits. A pristine file can grow, and the old file remains. Keep the original until the copy has reopened successfully. The filesystem can still reject a queued save after the edit appears on canvas. Follow any recovery warning and export until storage is available.

Normal completion and cancellation release staged SVG and PNG exports when the picker finishes. If the process is killed mid-export, the temporary file may survive until the OS reclaims it. The app does not try to delete arbitrary temporary folders on launch.

## Reproduce

Run from the repository root with the Pixi environment and Apple toolchain available. The commands with `pixels` draw real pixels offscreen. The count mode uses the same app entry points but omits rasterization.

```sh
pixi run bash scripts/test_vector_editor.sh
pixi run mojo run -I src examples/vector_editor/curve_storage_check.mojo --large
pixi run mojo run -I src tests/vector_editor/snap_check.mojo --large
pixi run mojo run -I src -I examples/mobile/vector-editor examples/vector_editor/erase_scan_check.mojo --large
pixi run bash scripts/bench_vector_editor.sh 999900 spread 2 history 1 count queries
pixi run bash scripts/bench_vector_editor.sh 999900 spread 2 base 1 count match
pixi run bash scripts/bench_vector_editor.sh 999900 spread 2 base 2 pixels recent
pixi run bash scripts/bench_vector_editor.sh 10000 dense 8 history 1 pixels translucent
pixi run bash scripts/bench_vector_editor.sh 100000 spread 2 base 1 pixels upper
pixi run bash scripts/bench_vector_editor.sh 1000 spread 2 base 1 pixels long
pixi run bash scripts/bench_vector_editor.sh 1000 spread 2 base 2 pixels long-opacity
pixi run bash scripts/bench_vector_editor.sh 1 spread 2 base 1 count stroke-limit
```

### Snapping through a million overlapping marks

Run `mojo run -j 2 -O3 -D ASSERT=all -I src tests/vector_editor/snap_check.mojo --bench-snap`.
The table gives median search times in milliseconds across ten paired Apple M4
runs, alternating build order. Both builds ran the same harness against a
million single-point marks. Each result matched an independent scan in
ascending paint order. Timing excludes setup, that scan, drawing and input.

| Query | Before (35c63d7b) | After | Anchors tested after |
| --- | ---: | ---: | ---: |
| Exact hit near the front | 40.615 | 0.011 | 196 |
| Closest point at the back, others mostly outside the new radius | 39.469 | 0.217 | 2 |
| Same nearby query without an index | 44.927 | 44.991 | 1,000,000 |
| Overlapping bounds, no exact hit | 39.352 | 41.569 | 1,000,000 |

An exact hit settles ties because the search starts at the front. A closer
point can also shrink the search box for whole blocks and individual marks.
The nearby case still spent 31,323 work units checking the index. Fully
overlapping bounds defeated that shortcut and the median rose by 2.2 ms
(range 35.1–53.0 ms before, 38.5–45.1 ms after). These searches ran to
completion in bursts of 512 work units. The interactive tool skips unfinished
queries at its deadline, so a long scan here can mean no snap on the canvas.

A follow-up run compared the narrower search above (feb2a413) with processing
a cached mark’s anchors together when they fit in the remaining burst. The
overlapping case fell from 41.845 to 32.449 ms at the median and was faster
in all ten pairs. Both versions used 7,874 bursts and 4,031,253 units of work.
The indexed nearby median stayed at 0.217 ms. Without the index it was 44.887
and 45.092 ms respectively. Batching saves repeated lookups and transitions
but still scans every overlapping mark.

The cursor now spends one unit to test a complete page of 4,096 marks.
A miss skips 128 blocks. A hit resumes at the first block in reverse paint
order, even if the cursor yielded just after checking the page. The table
compares work counts against `267e9bb6` with the same 32 MiB index and
512-unit bursts. Use the snap command above with `--large` in place of
`--bench-snap`. Each of these million-dot results matched the full scan.

| Layout | Work before | Work with pages | Bursts before | Bursts with pages |
| --- | ---: | ---: | ---: | ---: |
| Sparse, in row order | 31,320 | 460 | 62 | 1 |
| Sparse, interleaved | 1,031,256 | 1,031,500 | 2,015 | 2,015 |
| Dense, overlapping | 4,031,253 | 4,031,497 | 7,874 | 7,875 |

Only the ordered query skipped whole pages. It checked 244 pages, 146
blocks and 64 individual boxes. Each of the other searches paid for 244
extra page tests. Bursts are calls to the search cursor. The tool can
issue several in one input event before reaching its time limit.

### Swapping colors across a large selection

Run `mojo run -j 2 -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/color_check.mojo --million`. In an early local Mac run, grouping a contiguous million-mark selection into two colors took 62 slices, with a slowest slice of 722 µs. The synchronous swap took 14.04 ms. The history charge was 4,000,080 bytes and the journal entry was 26 bytes. That size depends on contiguous slots and a small palette. A sparse selection can require four bytes per selected slot just for the indices. This measures the core edit and excludes rendering, input, file I/O and total memory footprint. The swap alone exceeded one 120 Hz frame on this machine.

The same test reports **Harmony** for a linked HSL adjustment. In three local Mac runs with a million contiguous marks and two colors, building and scanning the row map took 7.96–8.49 ms total. Computing the two replacement colors averaged 14–15 ns per turn in a 10,000-step loop with a checksum. Applying them took 4.11–4.54 ms, with a 26-byte journal command. The loop measures only the color arithmetic and row updates. It excludes hit testing, control handling and painting the million marks.

**All paints** gathers the extra colors during the same scan. The benchmark selects 999,999 single-point marks and one bordered path with six gradient stops, then replaces four occurrences on that path. In six local Mac runs with assertions, constructing and scanning the map took 12.91–15.89 ms total. Switching between three main and five combined colors averaged 9–10 ns over 10,000 switches. Validating the million slots and applying the changes took 1.98 ms at the median (previously 2.29 ms). History charged 112 bytes, down from 120. The contiguous journal entry used 44 bytes and the slot map itself used a million bytes. This was before packing the main-color history described below.

The dense check selects 65,536 bordered paths with six gradient stops each. It changes all 458,752 paint occurrences. The history entry now packs all changes for one path into two words and applies its gradient once per direction. History dropped from 1,835,096 to 524,376 bytes. The three-color journal command still uses 32 bytes for one contiguous range.

For these comparisons, build the same three checks with assertions on both revisions, time undo around the dense check’s undo call, and repeat old / new / new / old three times. Against `1882d286`, the median dense edit fell from 12.31 to 6.94 ms and undo from 7.34 to 2.59 ms. Scanning took 7.75 ms at the median over 28 slices. These are local model timings. A synchronous edit alone still uses most of a 120 Hz frame on this Mac. Painting, device memory pressure and iPad latency need separate measurements.

**Limit** precomputes the color choices after the palette scan. The largest table has 32 × 32 one-byte entries, plus the colors, and construction uses a temporary 32 × 32 distance matrix. For a million contiguous marks in 32 shades, preparing the table took 21–22 µs across three runs. Switching counts averaged 53 ns per update over 10,000 changes. Applying the two-color result originally took 4.49–4.51 ms, with 3,750,320 bytes charged to history and a 206-byte journal record. With packed rows the charge fell to 666,992 bytes for the same record. These Mac measurements exclude rendering and disk I/O.

On drawings of at least 1,000 marks, Palette can isolate a span of up to 16 positions on the active layer. Marks between the first and last selected objects draw again in their original order. The layer ranges outside that span can stay cached. Dispersed selections still use sliced redraws. For a transparency group, Ink can retain four busy ranges as described below.

#### More color experiments in the same undo budget

For the main colors of a continuous selection, the slot after the first is implicit. The edit keeps each source row index in one to five bits and starts a new word before an index would straddle two words. That gives 32, 16, 10, 8 or 6 slots per word. The last word can be partial. If writing a word for each changed slot would cost the same or less, or if the selection skips a slot, Ink keeps that list instead. All paints uses its own format above.

When fewer than half the slots change, Ink prefers the changed-slot list unless only the packed entry fits the remaining budget. This caps the usual undo walk at two visits per changed mark. With 31,252 adjacent edits in a million two-color marks, always taking the smallest representation saved just four bytes but increased mean undo time from 88 µs to 2,064 µs over ten cycles in a local test. At 500,000 adjacent edits, packing saved 1,874,996 bytes and undo took 2,136 µs versus 1,453 µs. The cutoff trades some speed for memory on these larger edits.

On an Apple silicon Mac, six runs per version of `history_trial(1000000)` in [color_check.mojo](color_check.mojo) gave these medians. Build that function with its fixture and assertions enabled against `da241004` and the new core. Run old, new, new, old three times. The first four rows change every primary color. The last changes every third mark to one color.

| Source colors | History bytes before → after | Apply ms | Undo ms | Journal bytes |
| --- | ---: | ---: | ---: | ---: |
| 2 | 4,000,080 → 125,084 | 4.80 → 3.61 | 2.12 → 1.52 | 26 |
| 4 | 4,000,096 → 250,100 | 4.70 → 3.59 | 2.12 → 1.53 | 38 |
| 16 | 4,000,192 → 500,196 | 4.75 → 3.62 | 2.12 → 1.57 | 110 |
| 32 | 4,000,320 → 666,992 | 4.72 → 3.67 | 2.10 → 1.57 | 206 |
| 1, sparse | 1,333,408 → 1,333,408 | 3.66 → 3.49 | 2.57 → 2.65 | 1,333,348 |

Sixteen two-color swaps, followed by sixteen undos and redos, charged 2,001,344 bytes together. Previously the ninth swap exceeded the 32 MiB color budget. The journal format is unchanged, though older builds can still run out of undo space when replaying longer histories. The scan still keeps one byte per slot through the last selected index. The edit allocates the final word buffer directly and counts uses with at most 32 integers. The figures are accounting charges and core operation timings. They exclude the initial scan, rendering, I/O, allocator overhead and device input. The sparse case took the same code path for applying changes and its undo and redo times varied between runs.

### Repeating a small gesture over existing artwork

Run `python tests/vector_cache.py --engine chrome` or substitute `webkit`. The test counts clears and fills of the offscreen canvas and compares the visible canvas pixels before and after Undo and Redo. With 4,608 background paths, undoing a four-way Pencil gesture used to refill all 4,608 paths. Redo repeated that work. In both engines the short group now stays together in the recent artwork cache, with zero background clears or fills on either action in this fixture. These are drawing operation counts. They exclude compositing time and do not predict display latency.

Before setting a device limit, repeat on a physical baseline iPad and a high-refresh iPad. Test cold open, a 10-minute drawing, sustained zoom and rotation of the device, lower-layer editing under translucent artwork, undo, a low-space save and recovery after termination. Record the model, OS, scale, refresh rate, thermal state, available storage, file size, peak footprint, worst input delay and missed displays. Check every edited file after a fresh launch and compare exports separately. Simulated input cannot establish Pencil latency, hover quality, palm rejection or iPad memory headroom.

### Brush response and local depth edits

With assertions enabled on the development Mac, one native run accepted 100,000 timed samples in 20.69 ms with 599,995 point and quad updates. Trimming a 32,768-sample line including two projections took 1.075 ms and charged 786,944 bytes to geometry history. Inserting four marks behind 65,536 took 2.14 ms. Both insertion and undo rotate the affected positions in place. These numbers exclude painting, storage and input dispatch.

In the Chrome and WebKit Canvas checks, a 16,551-sample opaque mirrored gesture under existing paint populated the lower-layer image. The next event required zero additional offscreen fills. On lift the original stayed underneath without the oversized reflections. Recovery and undo retained that order. This checks reuse and ordering, not latency on a physical tablet.

### Steady brush response

The optional Steady filter considers at most four samples either side of a point. It reuses the actual input samples and output arrays. It leaves the endpoint under the pen and limits a correction to three screen points. The live image keeps a margin beyond the late input window. A revision of the oldest allowed sample can still reshape its earlier neighbors without changing a cached point.

In [the response check](response_check.mojo), alternating offsets of ±1 screen point at one-point intervals fell to ±0.028 or less in the interior at 0.5×, 1× and 10×, with Steady and maximum smoothing. A corrected tilt sample and its neighboring widths and quads matched in-order playback. One preallocated 100,000-event run on the development Mac took 9.8 ms with Steady, using 1,199,974 vertex and strip updates. This measures input math on synthetic samples, excluding drawing, dispatch and storage.

### Pressure smoothing

Smooth pressure averages three clamped readings with weights ¼, ½ and ¼. It uses the existing samples and recomputes the preceding width when a new reading arrives. Alternating full and zero pressure becomes half pressure in the interior. A single full-pressure accent surrounded by zeros drops to half height and spreads a quarter to each neighbor. A linear ramp, a constant hold and both endpoints are unchanged. Leave it off for sharp accents.

In nine optimized runs of [the response check](response_check.mojo) on an M4 Mac, appending 100,000 alternating samples to a warmed, preallocated round stroke took a median 4.157 ms (4.140–5.145) with the filter off and 9.806 ms (9.757–10.663) with it on. The difference is about 56 ns per sample. This includes local vertex and strip updates and excludes event dispatch, painting, pen lift and storage. It does not measure tablet latency.

### Taper on lift

Ink applies the two width factors to the finished pressure samples. It scans for total distance and visits the line again to place at most two full-width shoulders. If both ramps reach the midpoint, they share one shoulder. With a full buffer Ink still adjusts the existing widths. A sparse stroke can then miss the wide part of a ramp. With room for one new point, the first missing shoulder along the stroke takes it.

In nine optimized M4 runs of [the response check](response_check.mojo), tapering 65,536 samples to 70% and 30% tip widths took a median 0.620 ms (0.548–1.299) with a full buffer and 0.823 ms (0.763–0.939) with room for both shoulders. The latter shifted the remaining samples twice. Both cases used preallocated buffers. These measurements exclude fitting, painting, storage and device input latency.

A favorite with either tip changed takes 50 bytes, even before setting the lengths. Version 9 stores the two tip percentages and a byte for Steady and pressure smoothing. Default tips continue to use versions 1–8. Drawing files carry the resulting geometry.

### Moving a selection between layers

`transfer_check.mojo --many` builds a million single-sample marks. On this machine one local run with assertions enabled took 14 µs to move two widely separated marks into a new layer and 8.005 ms to move 48,576, filling all remaining slots. These measurements include model publication and exclude rendering and file writes. Array growth and cache availability affect timings. The transfer swaps ownership of vertex storage and carries existing curve, placement and paint references. A missing cache entry travels as an uncullable bound. Each source leaves an empty hidden mark, tracked with the same history indices as deletion. The recovery record takes six bytes plus four per selected mark.

### Layer boundaries

**Inside** copies up to 1,024 page-space knots once. Creating and releasing a clip add five and two journal payload bytes respectively. Undo and redo swap the boundary into the layer or its history entry. The document admits 65,536 knots across these snapshots, including released boundaries retained for undo. An edit after undo discards the abandoned future. No stroke arrays are trimmed or copied. The editable SVG stream handles one bounded frame at a time, counting each 64-byte slice as a point of work. Building and checking that frame is synchronous. A visible clipped layer adds one path to each paint pass over its range. The color sampler checks that path once per visited layer.

### Repeated SVG shapes and local path edits

With assertions enabled, one run of `ordinary_check.mojo --clones` imported 100,000 independent triangles from a 1,600,119-byte SVG in 414 ms. The process peaked at 57,360,384 bytes on the development Mac. Only the source attributes are shared during import. Each instance uses the same mark, curve and layer storage as a hand-drawn path. Import is synchronous.

In `warp_check.mojo`, a brush centered between distant endpoints introduced 21 nodes on a 10,000-unit edge. The largest error measured against the intended displacement at 32 points per result segment was 0.067 screen points. This is a sample, not a global error bound. On the same edge, the largest sampled inverse discrepancies for Twirl and the radial brushes were 0.22 and 0.031 screen points respectively. Local 3,500-anchor Push runs took 142–176 µs for geometry alone. Warp visits each segment on the selected path, rejecting distant control boxes before subdivision. Paint, bounds, storage and screen refresh cost extra.

In `edge_check.mojo`, adding one smooth Roughen cycle to each segment of a 1,366-node open line produced exactly 4,096 nodes. One local Mac run measured 196 µs for construction and 1,418 µs for curve validation. The output array is allocated once at its final size. A larger input would exceed the node limit even at one cycle and is declined before allocation. Validation cost depends on the artwork. These measurements exclude painting and journal writes.

Four-corner Distort maps straight perspective spans by their endpoints. For curves it bounds the residual of a cubic fit using Bernstein coefficients and a lower bound on the projection denominator. The fit target is 0.04 page units. In `distort_check.mojo` the largest sampled deviation on the 300-unit S-curve was 0.021 units or less across both modes, including the translated case. The 150:1 perspective trapezoid used 26 nodes. The fitter rejects a preview beyond 18 levels of subdivision, 16,384 visits or 4,096 nodes. On one local Mac run a path of 4,096 straight anchors took 180 µs to project and 145 µs to validate, excluding painting and persistence. This does not establish a device frame rate.

On drawings with 1,000 marks or more, Redraw, Warp, Edges, Distort, Simplify, Knife, Width, Corners, Offset and Dash keep the objects before and after the selected path in separate images while the tool is open. A binary search identifies the path's position in its layer. Its preview occupies the same position under the same clip, independently of the camera and the number of marks behind it. For a translucent layer the images and preview share one opacity group. An edit in a middle translucent layer uses the same three-image policy as Bucket below. Opening or closing the tool still requires a cache rebuild. A host can discard these images under pressure.

A blended upper layer needs the live artwork as its backdrop. Ink caches either a run of ordinary upper layers or the source of a single blended layer, choosing by object count. It composites the remaining layers in order on every frame. Several large blended layers can therefore cost more than a single one. The web host reuses up to two screen-sized transparency buffers during activity and releases those references after 1.5 seconds idle, on resize or when hidden. These are separate from the three artwork caches. In Chrome and WebKit a mode change above 4,608 grid paths and a subsequent stroke below the blend required no further grid path fills after warmup.

In the 4,608-path grid check with the edited shape halfway up the stack and another shape covering it, one four-step Warp drag took 18,440 offscreen fills in Chrome and 4,610 in WebKit before isolation. With warm images, both reported zero on opaque artwork. At 50% layer opacity they recorded four and one respectively, including the edited shape inside the group. Counts depend on frame scheduling. This measures Canvas calls, excluding presentation and the cost to composite each image. The C ABI test also exercises a rejected publication, memory pressure and uncached fallback with 500 objects on each side.

Selective Simplify tests each swept pen segment against at most 4,094 removable anchors. Each mask uses one Boolean per input node. The draft has a committed region and an in-progress gesture, and the fitter has source and destination masks. Each frame draws at most 512 selection dots. A local 4,096-anchor example took 0.70 ms total to select the interior anchors in 256 sweeps. That figure excludes fitting, screen updates and pointer delivery.

Pressure Warp tests each input span for contact with the brush circle and subdivides only there. At most 32,768 samples survive, with fewer than twice that many interval visits. The 2× sparse-stroke check evaluated 16,385 positions per brush and found a largest sampled error of 0.100 screen points. A 32,768-sample Push took 0.43 ms for geometry and publication in one run, with 786,944 bytes charged to undo. This excludes painting and the resolved journal record (9 bytes plus 24 per resulting sample).

Pressure Simplify tests progressively longer chords in each half of a stroke. Doubling limits segment checks to fewer than four visits per source sample in aggregate. Each accepted replacement respects projected travel order and a combined centerline and radius tolerance. The test reserves part of the tolerance for the difference between straight tapered strips and a continuous sweep of discs. It also limits diameter error to 10% at each removed sample. Tiny features and close crossings can still change.

One 32,768-sample line reduced to three samples in 0.31 ms including the mask, journal encoding and publication. An alternating zigzag retained all samples and took 0.21 ms to plan. The payload takes nine bytes plus one bit per original sample, rounded to full bytes (4,105 bytes at the limit). The new line uses an exact-size sample array. Undo keeps the original buffer alive and the old records stay on disk. Smaller current geometry benefits painting and fresh saves. These are local CPU timings, excluding I/O and rendering.

Brush selection on a pressure stroke uses two temporary Boolean arrays with up to 32,768 entries each. One run of 256 sweeps over a full stroke and the final fit mask took 5.77 ms total (19,703 selected), excluding drawing. The same 512-dot display limit applies. Unselected samples act as fixed endpoints.

The Local width handles rebuild a profile from the unmodified stroke on each change of the integer percentage. In one CPU run 32 changes over 32,768 samples took 4.86 ms total, excluding painting. In two browser engines, four grip updates over 4,608 background shapes repainted zero green grid paths. The translucent layer still drew its 129-sample stroke in an offscreen image, using 130 fills per rendered update. This checks paint isolation. It does not predict a frame rate on a tablet.

### Knife and Bucket near the top of a dense layer

Run the assertion-enabled `knife_check.mojo --million` with the vector-editor imports. One local run after creating a million earlier dots measured 34 µs to cut the four-cubic disk with a four-point blade and 26 µs to publish the pieces. The encoded Knife command was 466 bytes. Building the square Bucket fixture and coloring its center took 20 µs and publishing took 2 µs. These are single model timings excluding drawing, disk, and history replay. Insertion cost depends on how many objects must move above the edit. Both operations cap that work at 65,536 positions. The browser cache test checks for extra background painting while comparing a cut or changing a fill.

### Sweeping across a grid

Build `examples/vector_editor/bucket_check.mojo` with `mojo build -j 2 -O3 -D ASSERT=all -I src -I examples/mobile/vector-editor` and run with `--million`. Eighteen pressure strokes form an eight-by-eight grid above a million one-point marks on one layer. The test starts outside the frame, jumps across eight cells, retraces the same row 100 times, lifts, installs eight independent paths, then checks undo and redo.

| Operation | Median µs | Range µs |
| --- | ---: | ---: |
| Build the 64-cell graph from the selection | 247 | 214–367 |
| Find the crossed cells only | 9.03 | 7.78–14.01 |
| First movement including hit testing and eight preview paths | 34 | 29–65 |
| Retrace, including hit testing | 10.33 | 7.87–12.83 |
| Lift at the same point | 1 | 0–2 |
| Install the group under the 18 strokes | 21 | 12–34 |

These are nine local Apple M4 runs with browser tests active. The clock resolves one microsecond, so a zero for lift means it fell within one tick. Each query and retrace entry uses the average of 100 crossings per run. Hit testing searches the selected edges and loops, with at most 64 areas. Ink keeps the earlier preview until lift so it can restore all the colors on cancellation. Retracing an already painted row rebuilds no paths. The journal payload was 1,090 bytes. The timings exclude creating the earlier marks, selecting, rendering, encoding and disk I/O. They do not measure tablet input latency.

In a second set of nine runs, each process alternated between two colors 100 times with **Same** enabled. A tap inside one pane replaced all eight pending fills in a median 17.01 µs per tap across the nine averages (12.13–19.76 µs). This includes choosing the color and handling press and release. Matching compares only the preview's 64 color slots. The final journal payload matched the original byte for byte. In the middle-layer browser test, saving, recalling and clearing a swatch and replacing the matching color twice submitted zero grid paths after warmup.

The full-grid check sweeps all eight rows with two samples per row. Each successive preview rebuilds eight more paths, for 288 paths across the eight updates. **Same** then changes all 64 fills on every tap. On the same Mac with a million earlier marks, nine optimized processes gave these results.

| Operation | Median µs | Range µs |
| --- | ---: | ---: |
| Sweep all eight rows including preview construction | 643 | 456–1,046 |
| Replace all 64 colors, average of 100 taps per process | 115.67 | 81.47–2,220.26 |
| Encode one 8,650-byte insertion | 99 | 59–550 |
| Install 64 fills below the grid | 21 | 12–49 |
| Undo the group | 12 | 10–14 |

These are elapsed times for the portable model. They exclude rendering and writing the journal. The slowest process averaged over two milliseconds for a replacement, with no attribution for the outlier. Earlier versions accepted at most eight interior fills or sixteen bottom insertions per journal command. The payload still uses the same count and placement fields. The new limits change the in-memory undo tags, which stay out of the file.

### Replacing colors without rebuilding paths

Changing only the colors now keeps the preview paths. A sweep saves the starting colors once. It saves the old geometry only when the first empty pane is filled or a fill is removed. Cancel restores both, including any colors changed earlier in the sweep.

On the same million-mark fixture, five rounds in old, new, new, old order gave ten processes per build on a local Apple M4. Each process averaged 100 taps with **Same**. The times include choosing the color, locating the pane and updating the preview. The new full-grid test also checks that the marks keep their storage. These model timings exclude display, storage and tablet input.

| Filled panes | Rebuild median µs (range) | Recolor median µs (range) |
| --- | ---: | ---: |
| 8 | 10.615 (9.28–11.14) | 0.980 (0.83–1.09) |
| 64 | 66.210 (58.82–71.45) | 1.135 (0.95–1.27) |

### Previewing an insertion in a middle layer

Bucket, brush replacement, single-path edits and short Palette previews keep the drawing order under layer opacity and blending. Four ranges surround the edit. Two sit above and below the active layer. Within that layer one precedes the edit and the other follows it. If the shortest range has at most 16 positions, the renderer draws it directly. Otherwise Ink asks the host for a fourth image. Without it the renderer progressively rebuilds the edited layer when the proposal changes. The outer images stay reusable. Switching between a whole layer and a suffix discards any partial count for the old range.

In Chrome and WebKit, with 4,608 paths in each range around a half-opacity layer, four corner adjustments went from 9,216 grid paths per change to zero after warmup. Refusing the fourth image cost 9,216 paths per adjustment. Restoring it partway through a rebuild drew the first slice plus the 4,608 paths after the edit. A separate clipped Palette test changed two paths on either side of an unselected bar. After warmup, changing hue, toggling the preview, switching between one and all colors and resetting submitted zero grid paths. The bar kept its original position in the stack and the layer stayed clipped.

In the four-range Bucket test, Chrome and WebKit each drew 18,432 grid paths once and zero during two sweeps. Refusing the fourth image forced a repaint of 9,216 paths. Restoring it required 4,608. The fill and outline stayed at the correct opacity in both transitions. A large viewport or memory pressure can still force this slower route.

Run `pixi run bash scripts/bench_vector_editor.sh 18437 spread 2 base 2 pixels bucket` on an Apple silicon Mac. The editor loads four ranges of 4,608 strokes and five dividers on a half-opacity middle layer. The harness selects the dividers, sweeps across both cells twice, simulates a memory warning, recolors and cancels. It checks the cell colors and compares the completed frames with direct drawing. For smaller or larger fixtures use 4N + 5 marks, from 1,000 to 16,000 per range.

At 834 × 1210 points and 2× on an M4 Mac, nine fresh processes produced these offscreen frame times. Each warm sweep submitted just the two fills. The timer includes drawing and flushing the frame, excluding input dispatch, display and stylus latency. These are tablet dimensions on a Mac. Physical iPad performance remains unmeasured.

| Frame | Samples | Median | Range |
| --- | ---: | ---: | ---: |
| Red sweep | 9 | 9.70 ms | 8.75–10.29 ms |
| Gold sweep | 9 | 9.62 ms | 8.74–15.97 ms |
| Same gold preview, direct | 9 | 63.90 ms | 55.70–82.92 ms |
| After pressure, warm | 27 | 22.12 ms | 20.76–30.01 ms |

The cache reserved 92.39 MiB on the first sweep. Median resident size was 175.13 MiB and median physical footprint was 104.44 MiB. After pressure the two remaining images reserved 61.59 MiB, with 4,608 upper paths drawn directly each frame. The first frame after pressure took a median 33.75 ms, followed by a median 169.72 ms of progressive work. In the separate nine-sample Quartz cache test at this size, restoring a snapshot and appending a stroke took 9.80 ms at the median versus 3.30 ms with the bitmap still writable. Both include publication and compositing. Resumed transparent layers matched a fresh transparent render byte for byte.

Cached groups composited over paper can round differently from direct drawing. The largest channel difference in the 18,437-mark run was 3 out of 255. A separate dense experiment stacked 64,000 strokes in 3,840 positions. It reached 17, above the harness tolerance of 16. Retaining all four writable bitmaps in a comparison build produced the same cached pixels. The spread fixture limits overlap to four strokes per position, so it does not cover this dense case.

In a 1,024 × 768 browser test a guide below 4,608 paths with another 4,608 on either side of its layer needed zero grid path redraws across two reversals after warmup. With 4,608 on each side of the guide as well, each reversal went from 9,216 grid paths to zero in Chrome and WebKit. With the extra image refused, each reversal still cost 9,216. Restoring it cost 4,608. These counts measure path submissions, excluding composition costs and any device timing.

## Shape Builder over existing artwork

One Mac run of `curve_mix_check.mojo --million` placed two four-cubic circles above 1,000,000 one-point marks. Building the region map took 0.231 ms. Sweeping across all three regions and joining them took 0.050 ms. Replacing the top path and hiding the other took 0.018 ms. The surviving outline had eight cubic anchors. These single observations exclude selection, rendering, journal I/O and scene construction. They measure two simple foreground shapes. A close crossing can need more subdivision or be refused.

For a ring, the same test places one four-cubic circle inside another with the centers 20 units apart. In three Mac runs over the million marks, constructing the regions took 133–215 µs, picking the band and restoring both outlines took 44–76 µs and installing the result took 15–26 µs. The count of selectable regions excludes hole boundaries. A tap uses the winding of the outer boundary and each hole. A swipe also checks for crossings between samples.

## Offset geometry

[The Offset check](parallel_check.mojo) tests both windings of a four-cubic circle, an ellipse and a rounded rectangle. The largest sampled distance from the intended normal offset to a polyline flattened at 0.001 page units was below 0.002. On one Mac run the six forward-winding previews took 18–79 µs each, excluding painting and journaling. Curvature, spacing and the number of contours matter. The fitter stops at depth 12 and shares a limit of 1,048,576 curve-pair comparisons across refinement of all rings. A rejected preview leaves the original unchanged.

## Repeated SVG strokes

Run [ordinary_check.mojo](ordinary_check.mojo) with `--strokes` to import 100,000 references to one straight line. The 1,600,142-byte SVG inherits paint from a group. Each instance becomes a separate editable four-knot outline. For a single straight butt or square stroke, Ink can compute the four corners directly and skip fitting and comparing the two sides.

On one Mac with assertions enabled, three runs took 428–436 ms before this change and 295–311 ms after it. Peak process RSS after the change was about 55 MiB. The outlines alone use 400,000 knot slots at 56 bytes each. These numbers include building the staged drawing and exclude history, rendering and export. They give no timing guarantee for a tablet or for curved strokes. The separate SVG reference budget still applies to repeated markup.

## Arrowheads above a large drawing

Run [markers_check.mojo](markers_check.mojo) with `--million` for a curved callout with a diamond and arrow over 1,000,000 one-point marks. Across three Mac processes with assertions enabled, building the selected outline took 31–34 µs. Encoding its 565-byte expansion record took 2 µs and applying the record took 7 µs. Peak process RSS, including the drawing, was about 168 MiB. Marker settings live only in the preview. There is no marker table per object.

These are observations for a known selection and a single gentle cubic. They exclude drawing construction, picking, rendering and storage I/O. A tighter curve may require more work or a smaller arrow.

## Continuing long paths

The [Redraw contract](redraw_check.mojo) extends a 4,095-node line by one segment. The journal adds 71 bytes for the operation, slot, frame and two plain anchors. Storing the whole replacement would take 69,669 bytes. Curved extensions also include their handles. Preview and undo still need space for a full path, bounded by the 4,096-knot limit and contour history budget.

## Painting over the last fill

[Blob Merge](blob_check.mojo) checks one layer slot, its paint and its curve before feeding two paths to the bounded overlay. On a Mac with assertions enabled, a tapered elliptical stroke across a translated rectangle over one million single-point marks took 22–23 µs for the union across three processes. The separate target lookup was below the timer's resolution. Encoding the 303-byte contour replacement took 1–2 µs and recovery took 10–14 µs. Peak process RSS including the drawing was about 167–168 MiB. These timings exclude collecting and outlining the stroke, painting and disk I/O.

One 256-sample rectangular loop over the same million older marks took 517–522 µs to trace into a ring, 64–81 µs to merge with the adjacent rectangle and 10–34 µs to install in three native trials. Both boundaries share the 1,536-fragment limit and the 65,536-step separation budget. This fixture has long straight runs. A dense curve or narrow gap can cost more or be rejected.

While Merge is on, a suitable last shape on a large active layer draws after its cached neighbors, even when the shape grows past the usual small-mark limit. The cache test draws six crossing strokes on a half-opacity clipped layer over 4,608 paths. It checks that the result is one fill with four holes and that adding the crossbars requires no background paints or clears.

## Cutting away a strip of a fill

[Erase fill](erase_fill_check.mojo) cuts across a translated, outlined ellipse with a gradient and one million older marks. Three Mac runs with assertions enabled took 157–161 µs to build the two-island path, 2 µs to encode its 561-byte journal entry and 15–18 µs to replay it. Peak process RSS was about 168 MiB including the drawing. This is a two-point blade on an already selected curve. It excludes picking, rendering and storage I/O. Freehand sweeps may require more time or exceed the overlay budget.

In three more runs on the same drawing, punching a second hole after the first took 185–193 µs to resolve, 1–2 µs to encode and 15–20 µs to replay. The recorded fill keeps its local origin and the two holes share the original gradient and outline. The command carries the resolved curve, so recovery skips the intersection solver.

### Repeated cuts in a panel

Boolean operations and Divide limit the two complete inputs to 256 nodes, including proxy samples, and their split graph to 512 vertices. The work compares edges within this pair. It never tests the panel against every object in the layer. Divide also checks the nesting of the result loops to assign holes to their painted islands.

In three native runs of `boolean_check --million` on this Mac, cutting a second rectangular window above a million dot strokes took 11–14 µs. This includes decoding the 10-byte edit, resolving the outlines, updating the drawing and recording undo. It excludes selecting the pair, host I/O and painting. The inputs were an eight-node panel and a translated four-node rectangle. This does not predict the cost of a dense intersection.

In six native runs of `curve_mix_check --million`, the Curves preview took 60–64 µs to cut a vertical strip through a panel with two arched windows. Installing the result and recording Undo took another 8–9 µs. These timings include working on a drawing with a million earlier dot strokes on the same Mac. They exclude selection, encoding, storage and rendering. All loops share the input and intersection limits. Nested loops do not each get a fresh work budget.

### Selecting and moving points

`points_check --million` edits a 4,096-anchor zigzag above a million dot strokes on this Mac. Three native trials with assertions enabled took 16 µs to initialize the draft and averaged 2.67 µs per update of two selected points over 100 drag samples. A 256-vertex lasso surrounding the whole path took 1.85–1.87 ms on release. Applying a two-point edit from its 45-byte record took 74 µs before the sparse undo optimization. Measurements exclude rendering, storage I/O and host input latency. They do not predict device frame times.

The active draft keeps a copy of one path, a selection mask and the positions at the start of the current gesture. The saved command uses nine header bytes and eighteen per changed point. Reconstruction shifts both handles relative to the saved anchor, including after multiple moves. No selection mask or temporary gestures are saved.

When no knots are inserted and at most half change, undo keeps only the changed knots and their 16-bit indices, plus the previous curve summary. It exchanges those values exactly on Undo and Redo. Denser warps and edits to the contour structure keep a complete alternative. Both use the same bounded history. For two of 4,096 nodes the history charge fell from 4,104 to 11 knot units, including an eight-unit entry allowance. This is accounting for the retained edit, not a reduction in the whole process’s memory. Three subsequent million-mark trials took 95–102 µs to apply that edit and 431–436 µs to distribute all 4,096 points vertically in a draft.

In the same million-mark fixture, Sculpt computed the distances and weights of the entire 4,096-point zigzag in 46–48 µs at contact. Pressure-sensitive motion averaged 20.6–21.0 µs per sample over 100 samples. Finishing the pull took 92–95 µs. The three trials use straight segments. Cubic segments require eight chord lengths apiece on contact.

Turning all 4,096 anchors in this fixture took 10 µs to enter Transform, 80–81 µs per preview including validation across 100 rotation changes, and 11 µs for Set in three Mac runs. The nested preview keeps the knots at entry. After Set the draft keeps a new reference for subsequent movements. A changed knot whose handles cannot be reconstructed by translation adds 32 bytes to the journal entry. Turning one point’s handles in place costs 59 bytes in total, excluding framing.

On the same zigzag, smoothing one interior point changed two knot records because its preceding line became a cubic. The draft took 100 µs, encoding took 9 µs and replay took 89–90 µs across three trials. Each edit cost 77 bytes before framing and 11 history units. Converting every edge to a cubic took 172 µs to preview, 99–108 µs to encode and 320–327 µs to replay, with 204,809 bytes and 4,104 history units. These timings cover the model on this Mac. The preview validates the whole path even for one selected point.

After converting those lines to cubics, dragging both handles across the selection took 24–26 µs to capture the initial geometry and averaged 10.27–16.26 µs per model update over 100 samples in each of three runs. Validation and finalizing the draft took 631–678 µs. Moving a single grip used a 59-byte record, compared with 204,809 bytes for the full selection. Its 100 updates together took only 1–3 µs, too short to estimate individual sample latency reliably. Single-grip finalization still checks the whole path and ranged from 165 to 789 µs. The canvas draws at most 128 grips. These numbers exclude hit testing, drawing the guides, rendering the curve and writing to disk.

Inserting a midpoint on every segment of a closed 2,048-point line path over a million marks took 122–245 µs for the draft, 122–151 µs to encode and 251–304 µs to install it in three runs. Inserting points changes the indexing. Ink saves the resulting path, here 69,669 bytes before framing, and keeps the prior geometry for Undo. Cubics have more control data. Exceeding 4,096 anchors aborts a further insertion without losing the draft.

### Undoing a merged brush stroke

With Merge on, Ink draws the eligible top fill separately on a large layer. Undo and Redo can exchange that fill without clearing the image beneath it. Ink checks both versions of the path and the command being replayed. A second affected object, a changed layer or a different cached boundary rules out this shortcut. The check uses the existing history entry and the slot saved at paint time.

In `tests/vector_cache.py`, a half-opacity clipped layer contains 4,608 green paths and a silhouette painted in six passes. Before the change, undoing or redoing the last crossbar cleared one background and drew all 4,608 green paths again in Chrome and WebKit. With the check, two Undos and two Redos together caused zero clears and zero green path paints in both browsers. An ordinary layer also retained its background when drawing a replacement after Undo. The test samples the painted bars and the gaps on the visible canvas. These counts measure Canvas work, not Pencil latency or device frame rate.

### Several eraser cuts on one fill

Each **Next cut** moves the current contour into a stack of at most 15 saved contours. The current gesture can still be redrawn. Only the final replacement reaches the journal. For compound fills the overlay starts with a coarser estimate of each arc, refines uncertain contacts under the same pair and subdivision limits, then recovers the actual cubics. This keeps distant holes from consuming all the available subdivisions. A complex boundary can still reach the geometry limit before cut 16.

Three local native runs of `erase_fill_check.mojo --million` with assertions enabled punched a four-by-four grid of 24-unit holes in a 240-unit square above 1,000,001 marks. Sampling, computing and keeping the 16 proposals took 2.21–2.28 ms in total. Knot buffers held 45,248 bytes by capacity, excluding list headers, samples and temporary overlay memory. The final record was 3,241 bytes. Those timings exclude replay, painting and disk I/O. In the clipped-layer browser test the second cut and its local undo caused no grid repaints or background clears in Chrome or WebKit.

For an angled 35° nib at 25% roundness, three local assert-enabled native runs measured 112–113 µs to subtract one tapered two-point sweep from a curved fill with two holes over a million earlier marks. The resulting knot buffer occupied 1,792 bytes by capacity. The timing includes reduction, outline construction and subtraction. It excludes hit testing, drawing and history. The journal contains only the replacement contour.

### Mirrored radial strokes

Each sector adds a rotation and optionally a reflection. Both use the same authored pressure samples. The high bit of the radial count enables the second set without growing the journal. The total pressure sample budget stays at 65,536. A 4,096-point stroke therefore fits at all counts. Eight paired sectors create sixteen editable marks. The per-image matrix also transforms the nib and handles.

In a local Apple M4 run of `symmetry_check.mojo` with assertions enabled, the 4,096-point source used 98,339 journal bytes for either eight rotations or eight pairs. After one warmup, ten decodes and publications averaged 0.30 ms for eight rotations and 0.46 ms for eight pairs. Each trial started with the previous group undone. The timer excludes Undo, file I/O, rendering and input delivery. Device latency needs separate measurement.

### Sparse pressure arcs

Rings adds detail after pressure and velocity shaping. A five-contact browser test at a radius of 140 screen points produced 33 vertices. The largest measured inward error at the midpoint of a segment was 0.169 points, compared with 10.7 points for an unsubdivided 45° chord. The test also checks that a sparse turn looks the same in a cached prefix, after lift, after Redo and on reopening.

The quarter-point target is approximate. Ink caps each edge at 16 segments and each stroke at 2,048 extra vertices. Very large or sparse arcs can still show corners. When an original sample needs that space, Ink discards the added detail and invalidates the cached prefix. A dense 4,096-point stroke needed no extra vertices. In one local optimized run of `ruler_check.mojo` with assertions enabled, 10,000 refreshes of its trailing samples took 16.1 ms total. This measures the geometry calculation only. It excludes rendering, input delivery and device latency.

### Artwork table growth

Ink keeps the editable marks and their redo stack in pages of 4,096 rows. The first page grows with the drawing. After that, adding a page moves at most a directory of small list descriptors. A full page can move directly into a group at a page boundary. A shifted group moves row by row. Geometry history still uses a flat list and charges its reserved rows before publication.

Run `mojo run -j 2 -O3 -D ASSERT=all -I src examples/vector_editor/mark_storage_check.mojo --million` to check the page boundaries and measure a local build. The report uses nanoseconds. The table below gives medians in milliseconds across 12 interleaved runs on an Apple M4. Each slowest batch is the maximum time for 256 consecutive appends in one build. The indexed case adds a one-vertex stroke, visibility bounds, layer membership and history for each mark.

| Rows | Work | Flat list | Paged |
| ---: | --- | ---: | ---: |
| 524,544 | Table only, slowest batch | 3.558 | 0.021 |
| 524,544 | Indexed, slowest batch | 2.982 | 0.931 |
| 524,544 | Indexed, total build | 41.488 | 44.185 |
| 1,000,000 | Table only, slowest batch | 1.347 | 0.029 |
| 1,000,000 | Indexed, slowest batch | 3.244 | 0.791 |
| 1,000,000 | Indexed, total build | 80.703 | 80.279 |
| 1,000,000 | Sequential color changes | 3.969 | 4.426 |
| 1,000,000 | Random color reads with replacement | 7.982 | 16.240 |

At 524,544 rows, capacity fell from 48 MiB to 24.19 MiB. At one million it fell from 48 MiB to 45.94 MiB. At 25 marks it rose from 1,536 to 1,560 bytes. These figures include the directory and unused mark slots. They exclude point buffers, allocator overhead, layers and undo records. The main gain is smaller growth spikes. Random access costs more. These runs predate the change to layer storage below. Command arrays can still relocate. Pages of 1,024 and 16,384 rows also reduced spikes. The middle size kept the indexed slowest batch below 1 ms at both large counts in this comparison.

A separate replay and copy test used 999,900 marks including 1,000 two-anchor paths among pressure strokes. All seven pairs produced the same 36,191,505 journal bytes. Median peak resident memory was 148,062,208 bytes for both layouts. Replay times overlapped substantially. Plain and editable SVG bytes also matched for 8,199 marks with a move across a page boundary. These tests do not measure iPad frame times or stylus latency.

### Spiral construction and preview

On an Apple M4, `mojo run -j 2 -O3 -D ASSERT=all -I src examples/vector_editor/spiral_check.mojo` timed 101 batches of 128 paths at unit zoom with radii from 600 to 605 points. The even spiral had a 90% center opening. The coil kept 95% of its radius on each inward turn.

| Turns | Knots per path | Even median / p95 (µs per batch) | Coil median / p95 (µs per batch) |
| ---: | ---: | ---: | ---: |
| 3 | 49 | 163 / 445 | 160 / 317 |
| 12 | 193 | 550 / 1,121 | 540 / 914 |

With `MOXI_BENCH_SPIRAL=1`, the native app ABI test sends 4,096 drag updates for a twelve-turn coil, varying the radius from 140 to 155 points and requesting a frame after every update. Across nine runs, median process CPU time for the full loop was 19.0 ms (range 16.0–20.8 ms). The test counts emitted cubics and checks that the preview stays out of history. It skips host rasterization, storage and display. Neither measurement captures iPad input latency.

### Layer membership on large canvases

A layer keeps global mark numbers in ascending order. To get the mark at a given paint position, Ink indexes a directory of 1,024-entry blocks. Initially a block stores its first mark and the step to the next one. This also works for alternating layers. At the first different step, Ink expands just that block into an array of 32-bit mark numbers. Partial undo keeps an expanded block ready for redo. Removing its last entry releases that array. Reverse lookup searches the directory, then uses arithmetic or a binary search inside one block.

On a 64-bit Mac the reserved payload is 32 bytes per directory slot plus four bytes per reserved explicit mark number. A full irregular block costs 4,096 bytes beyond its directory entry. A partial block rounds up to a power of two, and the directory retains spare capacity after undo. Counts exclude the fixed fields on the layer and allocator overhead. This changes neither the drawing limit of 1,048,576 marks nor the journal format.

Run `mojo run -j 2 -O3 -D ASSERT=all -I src examples/vector_editor/layer_slots_check.mojo --million`. These are medians of nine local Apple M4 runs. Each cell compares the flat integer list with the blocks. Times are milliseconds. The batch column gives the slowest 256 appends in each run. Scans visit every position, shuffled reads use the same number of requests, and reverse lookup makes 65,536 queries.

| Layer entries | Reserved KiB | Build | Slowest batch | Scan | Shuffled | Reverse |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 524,289 consecutive | 8,192 → 32 | 1.15 → 1.00 | 0.325 → 0.007 | 0.48 → 0.48 | 1.14 → 1.20 | 7.01 → 2.10 |
| 1,000,000 consecutive | 8,192 → 32 | 0.97 → 1.90 | 0.090 → 0.007 | 0.91 → 0.91 | 2.40 → 2.28 | 7.44 → 2.42 |
| 524,288 every second mark | 4,096 → 16 | 0.38 → 0.99 | 0.050 → 0.001 | 0.48 → 0.48 | 1.21 → 1.20 | 7.16 → 1.99 |
| 524,288 alternating gaps of three and one | 4,096 → 2,064 | 0.51 → 1.84 | 0.040 → 0.005 | 0.48 → 1.43 | 1.15 → 1.47 | 6.66 → 5.35 |

At 25 consecutive entries, reserved storage fell from 256 to 32 bytes. Individual timings were near the clock resolution. On large layers total append work often rose, and irregular scans took longer. The benefit was smaller growth spikes, faster reverse lookup and less memory.

A separate comparison alternated the two builds for nine pairs of runs. Each read the same 999,900-mark single-layer drawing, with 1,000 two-anchor Pen paths among two-sample strokes. Median peak resident memory fell from 148,062,208 to 140,165,120 bytes. Replay times overlapped (134–205 ms versus 145–189 ms), as did copy times. All copies matched the 36,191,505-byte source journal exactly. Both builds also wrote identical plain and editable SVG for 8,199 marks with a move spanning two mark pages. These tests exclude interactive painting and physical tablet latency.

### Reusable pressure profiles

Each of the four profile preferences uses 14–254 payload bytes, including the version and checksum. The library reads them when opened and checks a chosen slot again before use. Saving measures the current stroke and fits at most 62 pairs of 16-bit distances and widths. Ink checks the width at every original and stored knot. The difference is linear between those knots, so the maximum deviation across the complete saved envelope is at most 0.5% of peak width. The fitter can refuse a profile even if another choice of knots could fit.

Run `mojo run -j 2 -O3 -D ASSERT=all -I src -I examples/mobile/vector-editor examples/vector_editor/profile_check.mojo` for two 32,768-sample triangular waves. The 62-knot case filled 254 bytes and the 63-knot case was refused. In nine local Apple M4 runs the median times to fit and encode the normalized input or refuse it were 2.69 ms and 5.97 ms respectively.

A separate comparison alternated two fitters 11 times with browser tests running. Rescanning the whole stroke after each split took median times of 15.76 and 15.80 ms. Skipping completed intervals took 3.25 and 7.22 ms. The fitters also agreed on all knot values for 269 generated waves and refused the same 731 others. Those synthetic counts do not estimate acceptance for artists’ strokes. Timings exclude source capture, device storage, UI and rendering.

## Detail on a sparse stroke

Ordinary width transfer changes only widths. Detail walks the two ordered lists of distances in linear time and inserts missing profile points on the original segments. Both inputs and the output are capped at 32,768 samples. Recomputing from the original stroke keeps slider changes from accumulating samples.

With added points, a pressure stroke uses one geometry undo entry charged at 512 bytes plus 24 times the larger sample capacity. Recovery stores an 11-byte header, eight bytes per final width and ten per new point for its index and fractional distance along the old segment. For a two-point stroke expanded to 32,768 samples, that is 589,815 bytes before journal framing. With no additions, the ordinary width record and width undo budget still apply. Pen conversion continues to store the full converted stroke.

Build `examples/vector_editor/width_detail_check.mojo` with `mojo build -j 2 -O3 -D ASSERT=all -I src -I examples/mobile/vector-editor`. In nine local Apple M4 runs, merging an alternating 32,768-knot profile onto a two-point stroke and reconstructing its preview took a median 0.991 ms (range 0.752–2.585 ms). This includes allocating the new arrays and excludes profile capture, rendering, undo and storage. Physical tablet timings remain unmeasured.

## Width grips between samples

The initial contact searches the selected stroke once. Subsequent movements project onto the grip’s normal and rebuild the preview only when the displayed percentage changes. An adjustment between samples adds at most three points, with the same geometry undo and journal costs as Detail. Adjusting an existing sample uses the smaller width-only edit unless Detail adds a missing reach limit.

Build `examples/vector_editor/local_width_check.mojo` with the options above. In nine local Apple M4 runs with browser checks active, picking the middle of a segment among 32,765 samples took a median 0.223 ms (range 0.193–0.325 ms). Rebuilding widths and reconstructing all 32,768 preview samples took a median 0.636 ms (range 0.386–0.670 ms). These timings include array allocation and exclude drawing, host input handling, undo and storage. They do not measure latency on a tablet.

## Width on a short flick

With two samples, **Both tips** adds two more and stores 63 bytes in the journal. **Local → Detail** at one endpoint with 25% reach adds one and stores 45 bytes. These sizes count the width record before framing. With no added samples Ink uses the original width-only record.

The same test builds a preview on 32,766 samples with two missing shoulders. Across nine local Apple M4 runs the Detail toggle took a median 0.449 ms (range 0.236–0.532 ms), including allocation and reconstruction. The resulting 32,768-sample record took 262,175 bytes. The timing excludes drawing, saving, undo and tablet input. When the stroke is already full, Detail still works if both positions exist. Otherwise the artist can turn it off and keep the original sampling.

## Sparse pixel storage

The portable `PixelPlane` stores 64 × 64 straight sRGB RGBA8 tiles. An untouched layer has no pixel buffers. An edit that changes one pixel needs at most one extra 16 KiB buffer per touched tile, including repeated visits. All-zero tiles disappear on commit. Erasing alpha preserves hidden RGB, so only clearing all four channels releases the current tile. Undo can still retain the previous version. The payload budget counts current, staged and historical tile bytes. It excludes index entries, allocator overhead, drawing caches and other layers. A gesture that exceeds the limit cancels without dropping redo. There is no disk paging in this store yet.

Build `examples/vector_editor/pixel_check.mojo` with
`mojo build -j 2 -O3 -D ASSERT=all -I src` and run the result with
`--measure`. The fixture touches 256 widely separated tiles of a
1,048,576 × 1,048,576 plane, then repaints one sample per tile. The
two edits now retain 4 MiB of current pixels and 1,792 bytes of Undo
data, down from 8 MiB total. The second edit still needs a 4 MiB
working copy until commit.

### Long thin strokes

After the first edit on a layer, a stroke that changes 65 to 256 tiles
can store differences for up to 256 changed pixels per occupied tile.
A tile with more changes normally keeps its previous version. The
cap limits how many tiles Undo and Redo reconstruct from sparse data.
[Reversible RGB edits](#inverting-a-4k-image) have a separate format.

Build `tests/vector_editor/pixel_stroke_history_check.mojo` with the
same flags and `-I examples/mobile/vector-editor`. Run it with
`--measure` to paint over a solid 16,384 × 64 strip. The table gives
medians of 12 paired Apple M4 runs against `e88562cc`, alternating
which build ran first. Each process timed one commit per case and
averaged 16 warm Undo and Redo pairs. The last row uses the widely
spaced fixture above, which includes painting in the commit column
and averages 100 pairs.

| Change in each of 256 tiles | Added history bytes, before → after | Commit µs | Undo + Redo µs |
| --- | ---: | ---: | ---: |
| Top left pixel | 4,194,304 → 1,792 | 31 → 110 | 15 → 219 |
| Full row halfway down | 4,194,304 → 1,792 | 3,230 → 3,176 | 13 → 227 |
| Four columns | 4,194,304 → 114,688 | 27 → 551 | 13 → 479 |
| Full tile | 4,194,304 → 4,194,304 | 28 → 59 | 13 → 14 |
| Widely spaced repaint | 4,194,304 → 1,792 | 524 → 541 | 14 → 223 |

Keeping whole tiles lets Undo swap pointers. Rebuilding the four
columns took the most time per pair, with a maximum process mean
of 751 µs. All four strip cases still produced 3,591-byte recovery payloads
before record framing. These tests exclude file I/O and rendering.
They do not measure resident memory or iPad latency.

### Checking written rows at commit

A line halfway down a tile used to make Ink compare the entire top
half before finding a change. Ink now compares only rows that the
stroke touched, 16 bytes at a time. If those rows are all zero, it
still checks the other rows of an existing tile before releasing it.
Even one color byte under zero alpha keeps the tile alive.

In a second set of 12 paired M4 runs against `a2009eee`, the full
row halfway down the strip took 120 µs to commit, down from 3,970 µs.
The top left pixel took 139 µs versus 136 µs, and a full tile took
66 µs versus 64 µs. History and recovery payload sizes stayed the same
in all four strip cases.

For the sparse cases below, build `tests/vector_editor/pixel_commit_check.mojo`
with the same optimization and assertions and run with `--measure`.
Each case writes one pixel in the last column of each of 256 blank
tiles, temporarily clears it and restores it within one gesture, then
clears it permanently. Only the three commits are timed. The table
shows median µs before and after the change, alternating build order
as above.

| Row | Add pixel | Restore original | Clear last pixel |
| --- | ---: | ---: | ---: |
| First | 60 → 31 | 3,461 → 48 | 1,608 → 142 |
| Middle | 793 → 28 | 3,452 → 38 | 3,317 → 131 |
| Last | 1,503 → 25 | 3,443 → 21 | 4,951 → 114 |

### Undoing narrow spans

When adjacent pixels have the same color difference, Undo and Redo
now apply it only across the changed span of the copied row. Gaps
still use a bitmap. In 12 paired runs of the long stroke fixture
against `c634329c`, the median time for an Undo and Redo pair across
four columns per tile fell from 583 to 396 µs. A full row took
289 µs versus 284 µs. The tile copy and history sizes are unchanged.
These are M4 timings with the same build flags and alternating order.

### Placing a detailed 4K layer

A 3,840 × 2,160 opaque gradient that used to exceed the 16 MiB limit for
**+ Image** now fits in a single undoable placement. Its tile stream drops
from 25,543,440 to 7,857,900 bytes. The placement header adds 15 bytes.
The layer itself still uses 2,040 tiles, including a partial bottom row,
or 31.875 MiB of the shared 64 MiB pixel budget.

On each full opaque tile, Ink can store changes from the row above.
It packs groups of 16 pixels, choosing whether to subtract the green
difference from red and blue. The first row starts from black. This is
lossless, and the writer keeps ordinary spans on ties. When enough
horizontal color transitions prove the spans would be larger, Ink skips
building them. A tile with any transparency or a clipped edge always
uses spans. Neither brush patches nor editable SVG use prediction.

| Synthetic layer | Span bytes | Chosen bytes | Encode ms, spans → choice | Decode ms, spans → choice |
| --- | ---: | ---: | ---: | ---: |
| Gradient | 25,543,440 | 7,857,900 | 42.45 → 35.83 | 130.56 → 107.33 |
| Noise | 25,543,440 | 25,543,440 | 44.31 → 76.73 | 123.46 → 126.31 |

Noise costs more time to encode because Ink tries prediction and still
needs the original spans. The benchmark allows oversized streams to make
the comparison possible. Neither noise stream fits one placement record.

Run `mojo run -j 2 -D ASSERT=all -I src tests/vector_editor/pixel_prediction_bench.mojo`.
These are medians of six paired trials after a warm-up pair on an Apple
M4 Mac under shared load. Each pair alternates which encoder runs first.
Timing covers tile stream construction and eight-tile batch decoding
into a fresh plane. The benchmark compares all restored rows outside
the timer. It excludes PNG decoding, storage I/O, drawing and host
transfers. The results do not measure iPad latency.

### Saving large RGB adjustments

A detailed 4K inversion changes every opaque pixel. Saving each new
color can exceed the 16 MiB limit for one recovery record. Ink can
instead save the exact output byte for each of the 256 possible inputs.
Replaying an exposure or gamma edit then needs no floating-point math.
Fully transparent samples keep their hidden RGB. Alpha stays unchanged,
so this works with alpha lock enabled.

| Whole-layer adjustment | Tables | Record size | Minimum changed tiles |
| --- | --- | ---: | ---: |
| Brightness, Contrast, Invert RGB, Exposure, Posterize | One shared | 260 bytes | 19 |
| Levels, Curves, Kelvin, Equalize | Blue, green, red | 772 bytes | 55 |

The sizes include a four-byte header. A pixel patch needs at least
seven bytes plus 14 per changed tile. Ink chooses the tables only when
they beat that lower bound. A selection always uses the patch because
its coverage can vary across the layer.

Recovery works through eight stored tiles at a time. It checks the
table count and length before applying any values, stages the changes
privately and publishes one undo step. Compact records save journal
space. The pixel budget still has to cover the before and after tiles.

Whole-layer previews and recovery can apply these tables directly to
the stored RGBA bytes of each tile. Ink uses the same calculation as
layer effects. It skips hidden RGB and leaves alpha alone. One 16 KiB
scratch tile becomes the working tile if any sample changed. An unchanged
tile fits even when the pixel budget is full. Selections and histogram
collection still use the row path.

On the [4K gradient benchmark](#inverting-a-4k-image), median preview
time over 12 paired Apple M4 runs fell from 236.6 to 6.6 ms for
**Invert RGB** and from 226.7 to 13.1 ms for **Brightness** at +10.
Build order alternated against `a2fdacc5`. These timings cover setup
and all eight-tile batches through preview completion. They exclude
publication, rendering, scheduling between batches and file I/O.

**Colorize** uses a seven-byte command for the entire layer. Three
bytes identify the operation, pixel format and layer. Four more store
hue, saturation and lightness. Ink builds a 256-color ramp using integer
math and looks up each pixel by its rounded Rec. 709 luma. A selection
still requires a pixel patch. Both paths preserve alpha, including
hidden RGB in transparent pixels, and need space for undo.

Whole-layer **Grayscale** and **Threshold** also take seven bytes each.
Grayscale stores the method and amount. The default Luma still uses the
original record. Luminance shares the Channel Mixer’s sRGB conversion
table across all active stages in a stack. The other four methods need
no conversion table. Threshold stores both inclusive endpoints
and the channel to test. The default is luma with an upper endpoint
of 255. A selection still needs a pixel patch, even if it reaches
every tile.

Whole-layer **Blur** and **Sharpen** use seven bytes per edit too. The
record identifies the layer, format, filter, settings and alpha lock.
Box sharpening keeps the original command at its default 2 px radius.
A separate mode stores other radii alongside strength. Gaussian sharpening
always stores both values, including at 2 px. Readers reject modes they
don’t recognize. Gaussian weights are fixed integers
for each radius from 1 to 16.
On reopening, each batch samples the original pixels, even where a
neighboring tile already has a new version. The editor swaps in the
result only after every batch succeeds. The smaller journal trades
recalculation at load time for space on disk. Undo still needs the changed
tiles in memory.

For **Gradient Map** across 73 or more changed tiles without a selection,
Ink stores a 1,027-byte command. Three bytes identify the operation,
pixel format and layer. Each of the 256 brightness values then gets one
four-byte color. That preserves stop opacity and avoids repeating gradient
interpolation on another device. Smaller edits and selections use pixel
patches. Both paths keep the original pixel alpha.

### Previewing an adjustment while zoomed in

The adjustment scheduler moves pending tiles that intersect the view to
the front of its work queue. Panning reprioritizes the remaining tiles.
Equalize still measures the whole histogram before writing any pixels.
Once the visible tiles are finished, direct lookup filters can process
up to 384 offscreen tiles per callback. Other work keeps the 48-tile
limit. Both loops check the 1.5 ms deadline after each two-tile batch.

Run `mojo run -j 2 -I src -I tests/vector_editor -I examples/mobile/vector-editor tests/vector_editor/adjustment_view_bench.mojo`
from the repository root. The M4 run used 12 alternating pairs per
filter on a 3840 × 2160 RGB gradient with a centered 16 × 12 view.
The median callback that changed the center pixel went from 21 to 1
for all three filters. All pairs had 2,040 pending tiles and matching
center and corner samples at completion.

| Adjustment | Median callbacks, previous → current | Median work time, previous → current |
| --- | ---: | ---: |
| Invert | 43 → 6 | 5.66 → 6.23 ms |
| Brightness | 43 → 13.5 | 21.50 → 19.65 ms |
| Colorize | 43 → 12 | 17.16 → 16.83 ms |

Work time sums the calls to the scheduler and excludes drawing, time
between frames and publishing the result. The earlier visible change
can cost some CPU time, as it did for Invert.

Blur also prioritizes empty tiles next to stored pixels. Sharpen only
visits stored tiles. After a pan, queued blur tiles in the new view get
priority even if their source tile has already been visited.

For these filters the benchmark centers the view on a channel transition
at (1932, 1081). Blurring a linear ramp can leave its center unchanged.
These are medians of 12 alternating pairs on the M4, with and without
view priority. All pairs matched at the center and corner and wrote
2,040 tiles. The view updated earlier, with slightly higher total work
time in these runs.

| Filter | First callback to change the sample, ordinary → prioritized | Total work, ordinary → prioritized |
| --- | ---: | ---: |
| Box blur, 4 px | 147.5 → 1 | 525.58 → 546.57 ms |
| Gaussian blur, 4 px | 222 → 1 | 909.23 → 919.47 ms |
| Sharpen, 100% | 148.5 → 1 | 570.41 → 578.92 ms |

### Reading and writing filter rows

Ink converts four RGBA pixels at a time between tile bytes and numeric
colors. Runs can start anywhere in a row. The last one to three pixels
use scalar conversion. Undo, cancellation and alpha checks still use the
same tile history.

Build `tests/vector_editor/pixel_filter_bench.mojo` with
`mojo build -j 2 -O3 -I src`. Each run filters two 3840 × 2160 gradients
in two-tile batches. One gradient is opaque. The other cycles through
all 256 alpha values. Timing includes the preview through completion
and excludes creating the source, computing the checksum and drawing.

These are median milliseconds for six alternating pairs on an M4 Mac.
Each pair matched on all eight output checksums and changed tile counts.
The four-pixel version was faster in all 48 comparisons. For opaque box
blur the ranges were 582–662 ms before and 309–416 ms after.

| Filter | Opaque, `6bf4a31f` → four pixels | Varying alpha, `6bf4a31f` → four pixels |
| --- | ---: | ---: |
| Box blur, 4 px | 631 → 348 | 641 → 326 |
| Sharpen, 100% | 702 → 401 | 684 → 384 |
| Gaussian blur, 4 px | 1,065 → 749 | 1,146 → 778 |
| Gaussian blur, 16 px | 2,972 → 2,572 | 3,005 → 2,597 |

### Pairing Gaussian samples

Opposite pixels have the same Gaussian weight. Each pass now adds them
before multiplying. The vertical pass widens the pair to 64 bits before
multiplication, with no intermediate rounding. Each radius therefore
uses the same integer weights and normalization as existing saved edits.

A second set of six alternating pairs used the same 4K benchmark on the
M4 Mac, starting with the four-pixel row conversion in `871a029e`.
All 48 output checksums and changed tile counts matched. Gaussian blur
finished sooner in all 24 comparisons. The table gives median milliseconds.

| Radius | Opaque, before → paired | Varying alpha, before → paired |
| --- | ---: | ---: |
| 4 px | 911 → 484 | 947 → 458 |
| 16 px | 3,146 → 923 | 3,163 → 900 |

The other two filters do not use this kernel. Their medians ranged from
7% faster to 11% slower in this run. Compare times within each set of
pairs because machine load varied between measurements.

### Recoloring a 4K image

**Gradient Map** and **Colorize** look up colors four pixels at a time
on unselected layers. Fully opaque ramp samples skip the blend. A
transparent source pixel keeps its hidden RGB. Selections still use the
row painter so partial coverage can attenuate the same ramp.

Build `tests/vector_editor/gradient_map_bench.mojo` with
`mojo build -j 2 -I src -I tests/vector_editor`. The benchmark uses the
same [4K image](#inverting-a-4k-image) as Invert. These are medians of
12 paired Apple M4 runs, alternating which binary ran first. They cover
setup and all eight-tile batches through preview completion. They exclude
frame scheduling, drawing, Apply and file I/O.

| Operation | Before (`cb079bf9`) | Tile lookup | Extra pixel bytes in both |
| --- | ---: | ---: | ---: |
| Gradient Map, opaque | 272.1 ms | 23.4 ms | 33,423,360 |
| Gradient Map, opacity from 0 to 100% | 351.7 ms | 42.5 ms | 33,423,360 |
| Colorize | 260.4 ms | 15.7 ms | 33,423,360 |

### Inverting a 4K image

For edits spanning more than 64 tiles, Ink checks whether the same RGB
bits flipped on every visible pixel of a tile. A four-byte difference
then works in both directions. The check includes every byte, so a
changed alpha or hidden color disqualifies that tile. The first edit
of a duplicated layer keeps its original shared buffers. This format
only affects memory. The recovery file still uses the same commands.

At 3840 × 2160, **Invert RGB** needs 2,040 working tiles in addition to
the image. After Apply, the 64 MiB pixel budget has room for another
full preview. Each inversion adds 8,160 bytes of history payload.
Undo and Redo rebuild one 16 KiB tile at a time. A typical brightness
change needs many different RGB differences and still keeps whole tiles.

Build `tests/vector_editor/pixel_invert_bench.mojo` with
`mojo build -j 2 -D ASSERT=all -I src`. These are medians of 12 paired
Apple M4 runs against `fb890fe9` with alternating build order. Each
process edits a fresh gradient per case and averages six Undo/Redo
pairs. Times exclude rendering and file I/O. Payload excludes history
metadata, tile indexes and allocator overhead.

| Change | Added history bytes | Publish ms | Undo + Redo ms |
| --- | ---: | ---: | ---: |
| Invert RGB | 33,423,360 → 8,160 | 1.14 → 4.34 | 0.24 → 5.64 |
| Brightness +10 | 33,423,360 → 33,423,360 | 0.85 → 0.87 | 0.24 → 0.25 |

### Removing a paper color from a 4K scan

A whole-layer **To alpha** edit stores an eight-byte recovery command.
It identifies the layer, RGB color and two thresholds. On reload Ink
repeats the calculation in batches of eight tiles and publishes the
result only when complete. A selection still needs a pixel patch. That
patch must fit the 16 MiB record limit. Both paths still need memory
for the before and after tiles. At 3840 × 2160, two dense copies use
63.75 MiB of the 64 MiB pixel budget.

With the default thresholds, fully covered rows can use a shorter
calculation for white and black. For example, removing white subtracts
the smallest channel from all three, then rescales the remaining range.
The scalar and row paths must agree down to the byte, including hidden
colors, so older commands replay identically.

| Synthetic scan | Scalar preview | Row preview | Forced pixel patch, bytes |
| --- | ---: | ---: | ---: |
| Grayscale gradient | 190.14 ms | 122.56 ms | 9,621,960 |
| RGB gradient | 189.53 ms | 126.27 ms | 32,760,690 |

Run `mojo run -j 2 -D ASSERT=all -I src tests/vector_editor/pixel_removal_bench.mojo`.
To compare with the scalar path, use the same probe with the sources
from `e5e2aef0`. Both runs remove white. The preview timer includes
preparing the edit and producing all pending tiles. The probe separately
forces the patch encoder without its seven-byte header or normal size
limit. The RGB patch would exceed that limit.

These are medians from four processes per version on an M4 Mac, six
trials after one warm-up per input per process. The order was scalar,
row, row, scalar, repeated twice. Shared load varied considerably.
Individual RGB previews ranged from 147 to 374 ms for scalar and 102 to
227 ms for rows. Timings exclude drawing, UI scheduling, storage I/O
and replay. iPad performance remains unmeasured.

### Previewing a bitmap gradient

On a blank 1024 × 1024 pixel layer, a horizontal gradient took
16.5 ms to preview on an Apple M4, down from 56.9 ms. A tile now
samples each covered column once for a horizontal linear or bilinear
gradient. Vertical gradients need only one sample per covered row.
The horizontal case keeps 64 colors (256 bytes) for reuse across the
tile. Both paths still check each pixel’s selection weight and alpha
lock. On an unlocked layer, fully opaque paint or a clear destination
also lets Ink skip the color blend.

| Gradient | Before (ms) | After (ms) |
| --- | ---: | ---: |
| Horizontal | 56.9 | 16.5 |
| Vertical | 56.1 | 14.8 |
| Horizontal, reflected HSV | 112.1 | 17.6 |
| Vertical, reflected HSV | 110.9 | 15.1 |
| Diagonal | 60.9 | 54.2 |
| Radial | 52.7 | 52.7 |

The table gives medians of ten paired launches with alternating order
against `6b8a4d81`. Each process warmed up once per case. The HSV cases
use four colors, a sine transition and a bilinear gradient. Diagonal
and radial gradients still sample individual pixels. Their timing
ranges overlapped across versions. All cases produced 256 pending
tiles and matching sampled colors.

Run `mojo run -D ASSERT=all -I src tests/vector_editor/pixel_gradient_bench.mojo`
to print the tile count, color checksum and nanoseconds per preview.
Timing includes preview allocation and painting in batches of 32
regions. It excludes display, history, recovery and the sample checks.
The tests in `pixel_gradient_check.mojo` separately compare every pixel
of small masked layers with individual paint calls, with and without
alpha lock. Device frame times remain unmeasured.

### Resizing a sparse layer

Exact dimensions can shrink a whole layer to a single pixel. For Smooth
reductions beyond 5:1 on either axis, Ink accumulates one output tile at
a time. Four 64-bit sums and one hidden color per pixel use 144 KiB per 64 × 64 tile,
plus the axis tables and row buffers. The sums preserve weighting across
tile boundaries. A white mask stores differences from white, so its
empty regions need no tiles.

For each output tile, the sampler checks the smaller of the stored key
list and the rectangle of source tiles it covers. A slice checks at most
128 addresses and reads at most four stored tiles. Only a finished tile
can enter the private preview. The mask and the color plane use the same
scratch in separate passes.

In the other direction, a single stored tile can expand to millions of
potential destinations. Ink generates up to 64 addresses at a time.
If either side exceeds 400%, the directory admits one distinct tile
address per 2,048 bytes of remaining pixel budget, clamped to 8,192–32,768
addresses. This is a limit on projected coverage, even if some samples
turn out transparent. The separate 64 MiB document budget still applies
to stored pixel data, masks and undo. A failed preview releases its private
result without appending a history record.

### Making a thumbnail

`pixel_thumbnail_bench.mojo` puts 1,024 color tiles in the upper left
2,048 × 2,048 pixels of two square layers. One is full. The other has
four times the area, with no extra stored pixels. Each call to
`PixelTransform.advance` gets two work units, as in an interactive preview.
The benchmark checks every output pixel against the known color bands.

| Source side | Output side | Filter | Calls before | Calls after |
| ---: | ---: | --- | ---: | ---: |
| 2,048 | 1 | Nearest | 512 | 1 |
| 2,048 | 128 | Nearest | 638 | 6 |
| 4,096 | 128 | Nearest | 650 | 10 |
| 2,048 | 1 | Smooth | 640 | 128 |
| 2,048 | 128 | Smooth | 638 | 132 |
| 4,096 | 128 | Smooth | 650 | 148 |

The counts held across 12 alternating pairs of runs on an M4 comparing
`6a64c03e` and `5d0b8a78`. Several calls can fit in a frame. Times varied
under competing load, so these counts measure scheduling work only.
They do not predict iPad latency.

The scheduler stops scanning a plane once every possible output tile
has been queued. Each sampler reads the complete source footprint, even
if the scan hasn't reached those source tiles. On partially filled layers
the scheduler checks up to 64 projected addresses per work unit, including
duplicates. Mask and color passes count destinations independently.

Nearest uses a bounded row buffer for nearby samples. When the gap from
first to last exceeds that buffer, Ink looks up each pixel center directly
in committed color or mask data. Direct lookup needs at most 4,096 samples
per output tile. Neither path allocates the Smooth tile accumulator.

### Dense color edits

For a dense edit on up to 64 occupied tiles, storing just the changed
channels trades CPU time for more undo history. In this test a two-channel
edit saves almost half a MiB. A three-channel RGB edit saves almost a
quarter MiB. The current layer, working tiles and recovery file have the
same sizes as before.

Build `tests/vector_editor/pixel_planes_check.mojo` with the flags above
and `-I examples/mobile/vector-editor`, then run it with `--measure`.
After a base paint, the test edits a 4,096 × 64 strip, skipping some rows
and individual pixels. It prints the RGBA bit mask (red is bit 3), tile
count, added history bytes, recovery patch bytes, commit time in ns and
mean time in ns for 20 warm undo/redo pairs. The timers exclude preparing
the stroke, encoding the patch, drawing the result and replaying the file.

Medians from ten paired Apple M4 runs follow. Each pair ran both builds
in separate processes, alternating which build went first. The baseline
is `3eed5607`. The one-channel and four-channel cases serve as controls.

| Varying channels | Added history bytes, before → after | Commit µs | Undo + redo µs |
| --- | ---: | ---: | ---: |
| Red | 262,208 → 262,208 | 238.5 → 252.0 | 159.5 → 165.9 |
| Red, green | 1,048,576 → 524,416 | 104.0 → 326.5 | 6.3 → 215.7 |
| RGB | 1,048,576 → 786,624 | 106.0 → 317.0 | 6.1 → 292.2 |
| RGBA | 1,048,576 → 1,048,576 | 111.0 → 119.5 | 6.2 → 6.3 |

Whole tiles swap by reference. Packed undo and redo reconstruct each
tile so a duplicate can still use the original bytes. The slowest mean
pair in the ten RGB runs was 396.4 µs. Tablet timings remain unmeasured.

### Reconstructing eight pixels at a time

With the same strip and build flags, processing eight pixels together
reduced median undo and redo time by 16–18% for packed color planes.
The fixed-difference mask still processes four pixels at a time. Neither
the history payload nor the recovery patch changed size in these tests.

| Varying channels | Commit µs, 4 → 8 pixels | Undo + redo µs, 4 → 8 pixels |
| --- | ---: | ---: |
| Red | 194.0 → 180.0 | 131.8 → 111.0 |
| Red, green | 211.0 → 200.0 | 164.7 → 135.0 |
| RGB | 231.5 → 211.5 | 205.3 → 172.1 |
| RGBA (whole tile control) | 75.5 → 75.5 | 5.1 → 5.2 |

These are Apple M4 medians from 30 runs per build. Each round ran the
four-pixel baseline (`e97cb8a5`), the eight-pixel version and a
sixteen-pixel trial in separate processes. To build the trial, change
only `4 if masked else 8` to `4 if masked else 16` in `_components`
in `src/moxi/pixel_tiles.mojo`. Rotate the starting build every two
rounds and reverse the order on alternate rounds. The larger
batch gave similar results (171.1 µs per RGB pair). Individual runs
overlap. The mean RGB pair time within a run ranged from 196.0 to
259.9 µs before and 161.2 to 218.8 µs after. Whole tiles still swap
much faster. This test measures CPU work on a Mac and excludes screen
updates and input latency.

## Sampled brush tips

Turning on **Stamp** prepares a one-channel summed-area table from the
captured image. A 256 × 256 sample uses 262,144 bytes of RGBA plus
264,196 bytes for the table, excluding headers and allocator overhead.
Rotated and mirrored copies share the same storage. The table stays at
the captured resolution when brush diameter, pressure or zoom changes.

**Color** replaces the single table with four planes. One sums alpha.
The other three sum each channel multiplied by alpha, so transparent
pixels cannot tint a reduced mark. The largest table uses 1,056,784
bytes, or 1,318,928 bytes including the captured RGBA. Painting in color
also uses 256 bytes of ink values reused across rows of a mark.
Erasing and mask painting skip that buffer. Check fractional sample
averages with `tests/vector_editor/stamp_color_check.mojo` and overlap,
spray and history with `tests/vector_editor/stamp_paint_check.mojo`.

Each destination pixel averages an area of the sample, including clear
space beyond its edges. The number of table lookups per pixel stays
bounded even when the brush shrinks to one pixel. At oblique angles
the filter uses a box of equal area aligned to the sample axes. This
approximates the rotated pixel footprint. Test coverage and the stroke
pipeline with `tests/vector_editor/pixel_stamp_check.mojo` and
`tests/vector_editor/stamp_stroke_check.mojo`.

Upright and quarter-turn marks share the two corner integrals along
each common pixel edge. For other angles the brush clips each row to
the rotated footprint before sampling. A 256 × 1 tip turned along
(0.6, 0.8) visits fewer than 1,536 candidate cells in a bounding box
of over 31,000. The work limit still charges for the entire box.
`tests/vector_editor/stamp_scanline_check.mojo` checks that bound and
compares rendered opacity against individual box queries.

To time a single mark, run
`mojo run -j 2 -O3 -D ASSERT=all -I src tests/vector_editor/stamp_bench.mojo`.
Each process warms up once, then visits 16 combinations of quarter-pixel
offsets on a blank layer. The timer includes filtering and writing the
preview. It excludes tip capture, commit, checksum and display.

Median µs per mark on an Apple M4 with Mojo 1.1.0, before (1a3dd037)
and after (d1e3cb69). Each cell covers six runs per version in
alternating order, 96 observations per version. All 1,152 pairs of
position-weighted alpha checksums matched.

| Diameter | Upright (0) | Quarter turn (1) | Direction (0.6, 0.8) (2) |
| ---: | ---: | ---: | ---: |
| 16 px | 17 → 15 | 16 → 15 | 23 → 24 |
| 64 px | 152 → 111 | 152 → 116 | 176 → 166.5 |
| 128 px | 572 → 409.5 | 575 → 418 | 645.5 → 603.5 |
| 256 px | 2,242 → 1,589.5 | 2,246.5 → 1,609 | 2,481.5 → 2,261 |

The small diagonal mark took an extra microsecond. The largest marks
took 28–29% less time on the axes and 9% less on the diagonal. A second
six-run comparison gave 34% and 17% reductions respectively at 256 px,
and the small diagonal median went from 31 to 29.5 µs. Machine load
affected absolute times. Tablet frame rates and pen latency need
separate measurements.

## Brush previews between vector layers

The same 24 px dab took 37.5 µs before and 25 µs after the brush began
visiting only covered cells in a tile row, on a sparse layer between a
million one-point marks. The dense masked case went from 65 to 49 µs.
These are median elapsed times from beginning an edit through handing a tile
to a test sink. They exclude drawing the vectors, GPU uploads, display
scheduling, device input and disk I/O. They cannot predict iPad pen latency.

| Pixel layer | Total marks | Before p50 / p95 / p99 (µs) | After p50 / p95 / p99 (µs) | Replay before / after (ms) | Peak RSS after (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Sparse | 256 | 37 / 39.5 / 51 | 23 / 24.5 / 34 | 7.960 / 7.746 | 26.6 |
| Sparse | 1,000,000 | 37.5 / 42.5 / 55.5 | 25 / 26 / 29 | 8.392 / 7.886 | 143.5 |
| Dense | 1,000,000 | 65 / 76 / 89.5 | 49 / 57.5 / 67.5 | 17.307 / 17.029 | 176.9 |

Measured on an Apple M4 with 32 GiB, macOS 27.3 and Mojo 1.1.0.
Each timing is the median across ten processes per revision, alternating
which binary ran first. Each process measures 512 dabs and reports
nearest-rank percentiles. RSS comes from one separate `/usr/bin/time -l`
run per case. It includes the test's seed layer, verification copies,
history, patch buffers and vector reconstruction.

Half of the marks sit below the pixel layer and half above it. The sparse
layer starts empty with 1,048,576 pixels per side. The dense layer starts
with a 3072 × 3072 opaque gradient, a mask with fractional coverage on a
quarter of its tiles, and live Negative and Exposure effects. Each dab
uses a new tile, a 32 px tip, 75% pressure and 75% hardness. The test
checks the damage rectangle and reads the center pixel. Preview, Undo and
Redo each deliver one 64 × 64 RGBA tile. Commit sends none. That amounts
to 24 MiB of tile data offered to the sink across each run.

The two revisions matched on these counts and the preview checksums.
Both sparse cases retained 8 MiB of pixel payload after the edits and
produced 339,456 bytes of recovery patches. The dense case grew from
40,994,048 to 42,036,520 bytes and produced 631,902 bytes of patches.
Replay includes copying and decoding the patches from memory into a
freshly seeded drawing. Rebuilding the vector layers and comparing every
stored pixel against the edited layer happen outside the replay timer.

To reproduce, build the baseline at `610d2d25` and the optimized version
at `4f9c8fc1` in their respective source trees, with separate output
paths. Then use the comparison script from a checkout containing it.

```sh
mojo build -j 2 -O3 -D ASSERT=all -I src -I examples/mobile/vector-editor \
  tests/vector_editor/mixed_pixels_check.mojo -o /tmp/mixed-before
# Run in the optimized tree
mojo build -j 2 -O3 -D ASSERT=all -I src -I examples/mobile/vector-editor \
  tests/vector_editor/mixed_pixels_check.mojo -o /tmp/mixed-after
python3 scripts/bench_mixed_pixels.py /tmp/mixed-after --before /tmp/mixed-before --runs 10
/usr/bin/time -l /tmp/mixed-after --million >/dev/null
```

Omit `--before` for a single build. The script also reports encoding,
commit, undo and redo percentiles and rejects mismatched sample counts,
sizes or checksums. For a quick correctness check, run the binary without
arguments.

## Repeated scanlines in embedded PNGs

A horizontal gray ramp in a 2048 × 512 pixel layer fell from 657,110 to
73,380 bytes. Each row repeats the same colors. The PNG writer can reuse
those bytes in the next row, even across compressed blocks. This applies
to the embedded images in a plain SVG and to OpenRaster layers and
previews. It leaves the recovery journal unchanged.

| Synthetic layer | Before (bytes) | After (bytes) | Before (ms) | After (ms) |
| --- | ---: | ---: | ---: | ---: |
| Solid | 41,882 | 38,314 | 25.6 | 25.8 |
| Gray ramp, eight pixels per shade | 657,110 | 73,380 | 28.6 | 25.6 |
| Random vertical stripes | 4,203,601 | 69,122 | 45.0 | 24.7 |
| Diagonal gray bands | 4,203,601 | 4,203,601 | 47.3 | 46.9 |
| Random RGBA noise | 4,203,601 | 4,203,601 | 44.6 | 44.1 |

Both versions took 513 calls per layer. Each call handles up to 8,192
uncompressed bytes. The writer samples a block for vertical matches
before searching it in detail. The extra history holds one RGBA row
plus its filter byte, up to 32,765 bytes. Wider images use a different
approach described below.

These are median elapsed times over ten processes per build, alternating
which binary ran first on an Apple M4 with macOS 27.3 and Mojo 1.1.0.
The test times construction and encoding through the last output block.
It excludes layer setup, packaging, disk I/O and presentation. Differences
under a millisecond were within run-to-run variation. The five synthetic
images give no estimate of typical photo compression or tablet latency.

Build `tests/vector_editor/png_lines_bench.mojo` twice with
`mojo build -j 2 -O3`, once with `-I` pointing to the `src` directory
at `74adea4b` and once with the updated sources. Each line reports the
case, PNG byte count, call count and elapsed nanoseconds. The separate
`png_lines_check.mojo` and `png_lines_validate.py` checks in
`scripts/test_vector_editor.sh` compare decoded pixels at 24 widths.

## Wide PNG rows in SVG and OpenRaster

A 16,384 × 64 layer of random vertical stripes took 103,851 bytes to
export, down from 4,203,153. Each row is too wide for a deflate
back-reference to the previous row. [PNG Up](https://www.w3.org/TR/png-3/) (section 9.2)
instead records how much each channel changes from the row above.
Identical rows give long runs of zeros. A diagonal gray ramp also
produces long runs because each channel changes by the same amount.

For widths from 8,192 through 32,768 pixels, the writer keeps one
unfiltered RGBA row, at most 128 KiB. It never holds both that row and
the narrow-image deflate history. At the start of a row the writer
compares adjacent values before and after filtering, using up to 128
pixels available in the current block. It switches to Up when the
number of extra equal pairs exceeds one sixteenth of the sample.
A prefix can misrepresent the rest of a row, so a mixed image can
grow. A single row or a width above 32,768 skips this buffer.

| Synthetic layer | Before (bytes) | After (bytes) | Before (ms) | After (ms) |
| --- | ---: | ---: | ---: | ---: |
| Solid | 38,903 | 38,903 | 42.3 | 48.5 |
| Gray ramp, eight pixels per shade | 656,207 | 48,427 | 48.8 | 49.7 |
| Random vertical stripes | 4,203,153 | 103,851 | 65.3 | 49.2 |
| Diagonal gray bands | 4,203,153 | 103,922 | 68.8 | 48.7 |
| Random RGBA noise | 4,203,153 | 4,203,153 | 65.0 | 68.2 |
| Alternating solid and noisy rows | 2,125,029 | 2,125,029 | 54.6 | 59.5 |

Both builds took 513 calls per layer. These are medians from ten
alternating pairs on an Apple M4 under concurrent load. Maintaining
the row adds work even when the output stays the same size. Wall
times varied considerably across runs. These measurements cover PNG
encoding only and do not predict iPad latency or archive size.

Use the benchmark above with `--wide`, building the same benchmark
against `src` at `6ae8f7c2` and the updated sources. The cropped
fixtures check all four channels across block boundaries, including
hidden RGB retained in editable layers and cleared in projections.

## Moving the adjustment divider

Once an adjustment is ready, dragging **Split** reuses the active layer
image. Ink resends the rows or columns crossed by the divider plus a margin
of two screen points at the old edge. The margin clears partially clipped
pixels when a tile boundary falls between device samples. Ink replaces
those tiles up to the new edge, including transparent
pixels. Ink keeps the previous divider position, orientation and side order.
Turning or swapping the split, switching back to the full preview or
changing the adjustment rebuilds the image. While
tiles are still being computed or the host cannot supply a surface, Ink
draws both visible regions directly.

On a 1,024 × 652 opaque layer at 100%, Chrome and WebKit each went from
187 tile uploads to 11 for a typical seven-pixel move. A step across or close to
a tile boundary needed 22. Repeating the same position needed zero.
The measurement counted canvas tile uploads while advancing the slider
from 50% through 62% in steps of 0.8 percentage points, twice. It excludes
compositing the cached image and gives no device frame-time estimate.

The adjustment workflow in `tests/vector_workflows.py` checks both directions,
a stationary divider, changes to the adjustment and clearing over artwork.

## Bitmap previews at low zoom

Ink reduces each visible 64 × 64 bitmap tile after applying its mask and
effects. The host receives the same destination edges at every resolution.
The source size changes in powers of two. Each preview sample averages
alpha over its square block and weights color by alpha. The host then samples
the preview. Filtering depends on the host and view transform. Aliasing
is still possible.

| Zoom | Source per tile | Bytes for 1,024 tile submissions |
| ---: | ---: | ---: |
| Above 25% | 64 × 64 | 16 MiB |
| 25% | 32 × 32 | 4 MiB |
| 12.5% | 16 × 16 | 1 MiB |
| 6.25% | 8 × 8 | 256 KiB |
| 3.125% | 4 × 4 | 64 KiB |
| 1.5625% | 2 × 2 | 16 KiB |
| 0.78125% and below | 1 × 1 | 4 KiB |

These are RGBA payload sizes before host clipping. The active bitmap layer
keeps up to 1 MiB of reduced RGBA or 4,096 tiles, whichever comes first.
The directory, allocator overhead and up to 4 KiB of reduction scratch
are extra. This cache holds one resolution and one committed layer.
Moving the layer or the viewport changes placement without changing its
pixels. A color edit, mask stroke, undo or redo evicts the changed tiles
on the next redraw, including any that have moved offscreen. Each view
can catch up independently. Changing effects, swapping the whole mask or
switching reduction levels rebuilds the full set. Live edits and previews
use the normal presenter. A cached host image can skip submission entirely.

Each layer that has supplied a cached preview can retain up to 256 changed
tile addresses (1 KiB plus bookkeeping). Ink allocates the address list on
the first small edit. Repeated changes to the same tile count separately.
If a view misses more than 256 changes, Ink rebuilds that view. Releasing
a view frees its previews but leaves the layer history available to other
views. A whole-layer invalidation drops the history.

A host memory warning releases the directory, reduced pixels and scratch.
The next redraw of the same view draws directly. Zooming lets Ink cache reduced
tiles again.

A miss examines one replacement candidate. Tiles drawn in the current
or preceding pass stay protected. This keeps part of an oversized view
available on repeat scans, but it can take several passes to admit new
tiles after a pan.

Run `mojo run -j 2 -D ASSERT=all -I src tests/vector_editor/pixel_overview_check.mojo`
to compare every output channel against an independent calculation and
time 1,024 reductions per level. The timing loop reuses one tile and
changes its alpha values. It excludes masks, effects, display, input and
storage. The native ABI check follows a translucent pixel from actual size
through all six reductions and back. The browser workflow checks stripes
over a vector background, brush edits and undo at 6.25%.

### Cost of rebuilding a bitmap view

Run `mojo run -j 2 -O3 -D ASSERT=all -I src tests/vector_editor/pixel_overview_bench.mojo`.
The fixture fills 36 × 32 tiles and displays 32 × 32. Each trial starts
with empty overview storage, repeats the view, then pans right four tile
columns. Both paths read every output byte for a checksum. The benchmark
checks tile counts, hits, payload bounds and matching checksums. It excludes
input, host upload, composition, display and file access.

Each pair gives the median time in milliseconds for direct reduction
followed by the median with reuse enabled. These are ten trials on one
Apple M4 Mac after a warm-up, alternating execution order under shared
load. The filtered layer has a striped mask and an RGB inversion.

| Layer | Zoom | First view | Repeat | Pan | Hits on repeat / pan |
| --- | ---: | ---: | ---: | ---: | ---: |
| Plain | 25% | 12.47 / 8.16 | 7.43 / 5.58 | 7.30 / 5.83 | 256 / 224 |
| Plain | 12.5% | 2.63 / 3.02 | 2.70 / 0.12 | 2.73 / 0.44 | 1,024 / 896 |
| Plain | 6.25% | 1.73 / 1.82 | 1.69 / 0.09 | 1.78 / 0.31 | 1,024 / 896 |
| Filtered | 25% | 17.73 / 19.53 | 19.52 / 16.02 | 21.35 / 13.88 | 256 / 224 |
| Filtered | 12.5% | 19.07 / 19.29 | 17.62 / 0.18 | 19.79 / 2.00 | 1,024 / 896 |
| Filtered | 6.25% | 15.99 / 17.27 | 15.70 / 0.12 | 15.44 / 2.10 | 1,024 / 896 |

Every first view does all the reductions and the cache adds storage work.
First-view times varied with machine load. The repeat and pan results
show why reuse helps most when the working set fits. At 25% even a repeat
has to project 768 tiles again. These measurements do not establish frame
rates or iPad performance.

### Reducing two rows at a time

Above 12.5% and through 25% zoom, Ink reduces four adjacent 2 × 2
blocks together. It sums integer alpha and alpha-weighted RGB, adds
half the divisor, then divides the lanes in Float32 and truncates.
The biased numerators fit in 18 bits. Nonintegral results are at
least 1/1,020 from the nearest integer, so rounding to Float32 cannot
change the output byte. Zero alpha gives transparent black.
The channel check covers every possible sum of four alpha bytes.

On the same M4, two runs per build of the dense fixture above, ordered
old, new, new, old, gave these median times in milliseconds with reuse
enabled at 25%. Each cell gives the old and new times for 20 trials.
All 360 records across the three zooms matched on checksum, cache hits
and payload size.

| Layer | First view | Repeat | Pan |
| --- | ---: | ---: | ---: |
| Plain | 6.71 / 3.80 | 5.45 / 2.85 | 5.42 / 2.98 |
| Filtered | 16.10 / 15.80 | 12.36 / 11.95 | 12.69 / 12.18 |

The plain layer improved in all three views. The filtered changes were
small under shared load. Masking and inversion still run on every miss.

### Applying layer masks during the tile copy

A screen tile keeps its straight RGB even where a mask hides the pixel.
Ink copies eight pixels at a time for binary and fractional tiles.
A binary row supplies eight alpha flags per group. Soft masks use
16-bit products and rounded division by 255. There is no second pass
over the copy. The mask check compares all 65,536 combinations of
source alpha and coverage against scalar division and tests both
orientations of every binary byte pattern.

With the striped mask and inversion above at 25% zoom, the median
first view with reuse enabled went from 15.20 to 13.27 ms, the repeat
from 11.71 to 9.88 ms and the pan from 12.23 to 10.43 ms. This was a
separate comparison against `4fd0aaad` with the same run order and
sample counts. At 6.25% the first view changed little (12.08 to
12.02 ms). A complete cache hit skips mask projection entirely.

### Projecting independent color channels

When a layer's effects compile to three lookup tables, Ink projects
four pixels together. If all 768 entries describe full inversion,
it flips the visible RGB bytes directly. The alpha bytes and fully
transparent colors stay intact. Effects that mix channels, such as
grayscale, still run in their original order per pixel.

These median times in milliseconds compare `df71fa90` with batched
projection on the M4. Both use the striped mask and overview cache.
The second comparison sets the benchmark's `PixelEffect(NEGATIVE,100)`
to `PixelEffect(NEGATIVE,65)` to exercise ordinary table lookup.
Each comparison used the run order and sample counts above. All 720
records matched on checksum, payload and hits across the two builds.

| Inversion | Zoom | First view | Repeat | Pan |
| ---: | ---: | ---: | ---: | ---: |
| 100% | 25% | 12.95 / 4.42 | 9.72 / 3.32 | 10.08 / 3.45 |
| 65% | 25% | 11.60 / 6.56 | 8.65 / 5.34 | 9.01 / 5.35 |
| 100% | 12.5% | 10.42 / 3.01 | 0.11 / 0.10 | 1.39 / 0.46 |
| 65% | 12.5% | 10.07 / 5.55 | 0.10 / 0.11 | 1.34 / 0.78 |

At 12.5% all 1,024 tiles fit, so repeated views skip the changed code.

### Cost of a redraw after editing

A small brush mark once forced the next full view to rebuild every preview.
For example, on an Apple M4 Mac at 12.5% zoom, a one-pixel edit on a masked,
inverted layer took 21.66 ms of tile processing on the next redraw. Reusing
1,023 previews brought the median to 0.35 ms. Another run with reuse
measured 0.28 ms. This measures a forced redraw, such as zooming within
one reduction level. A host that retains its image can update only the
damaged area instead.

| Tiles edited | Previews reused | Plain edit / undo (ms) | Filtered edit / undo (ms) |
| ---: | ---: | ---: | ---: |
| 1 | 1,023 | 0.16 / 0.19 | 0.35 / 0.36 |
| 16 | 1,008 | 0.30 / 0.31 | 0.52 / 0.55 |
| 256 | 768 | 1.17 / 1.32 | 5.49 / 5.83 |
| 257 | 0 | 4.52 / 4.78 | 19.05 / 21.41 |

These are medians with reuse enabled. At 257 tiles the edit exceeds the
history limit and loses the benefit. Timings vary with system load.

Run `mojo run -j 2 -O3 -D ASSERT=all -I src -I tests/vector_editor tests/vector_editor/pixel_overview_edits_bench.mojo`.
Use the same command at `21aefcfc` for the earlier behavior. The benchmark
uses the same 36 × 32 tile layer as above and warms a 32 × 32 tile view.
It changes one pixel per affected tile, redraws, undoes and redraws again.
Each case measures ten trials after two warm-ups. Direct and cached paths
alternate order. All 160 reported checksums matched both the direct path
and the earlier revision. The timer includes checksumming and excludes
editing, undo preparation, host uploads, composition, input and storage.
