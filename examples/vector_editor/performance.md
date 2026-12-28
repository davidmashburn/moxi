# What fits in a drawing

A million two-point marks, a million Bézier curves and a million live brush samples exercise different limits. The prototype holds editable author data in memory. Its view cache, spatial bounds and derived curve samples can be rebuilt. Its local recovery journal is append-only. It does not page arbitrary documents in from disk.

## Measured behavior

These are development measurements from an Apple silicon Mac with 32 GiB of RAM, using Mojo 1.1.0 and synthetic documents on December 27, 2026. The rows use different fixtures. CPU time excludes time waiting between callbacks. RSS includes the process. Neither value predicts iPad frame cadence. Repeat the commands below on the same build before comparing changes.

| Operation | Observation | Scope |
| --- | --- | --- |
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

## Drawing over a large scene

The editor leaves up to eight short, unfilled brush strokes on the active layer outside the cached background once there are at least 1,024 marks beneath them. Each can contain at most 16 samples, with 64 total. Undo and Redo can then redraw just those strokes. Crossing the cached boundary, changing other objects or losing the bitmap can still require a full repaint. This reuses the existing images. The cost is a small amount of extra drawing on warm frames.

On a 999,900-mark opaque background in a 1024 × 768 Quartz viewport at 2×, the earlier single-stroke Undo repainted the scene in 261 callbacks and about 4.1 seconds of work. Keeping the recent strokes separate took one callback. In the integrated four-stroke check, Undo took 0.56–0.95 ms and Redo took 0.55–0.68 ms. Every step matched the cached image hash for that state. A cold comparison can differ by up to 4/255 in an antialiased channel in the tested cases. On a 50% layer, one 2× Undo still took about 22 ms. These are host timings, excluding display scheduling and physical input latency.

For cold images the 60 Hz host usually allows 10 ms of geometry work at rest, with a 32,768-point ceiling. During contact it targets 1.5 ms and 3,072 points. The renderer checks the clock between batches and keeps opacity groups intact. Initial zero-delta callbacks use the smaller point limit. In a matched million-mark test the 2× fill fell from 651 callbacks to 335–388 with the same final pixels. One integrated 999,900-mark run used 312 callbacks and 3.55 seconds of paint work. At 60 callbacks per second that still takes at least 5.2 seconds, plus document replay. A single translucent 65,536-point mark took over a second to paint at rest. These time budgets are targets, not deadlines Quartz can enforce.

## Very long strokes

A single tangled path can stall Quartz even on a one-object canvas. On a 30,000-sample synthetic loop with variable pressure, painting one opaque mark at 1× took a median 5,913 ms in the isolated Mac renderer. Breaking it into blocks of at most 256 connecting strips and their matching discs took 69.8 ms. At 2× the same comparison was 6,847 to 68.7 ms. These numbers measure a full redraw. During drawing the viewport cache holds the settled prefix of the mark. At least the last 136 samples and all predictions stay outside it, so late estimates can still change the end of the stroke. Cancellation invalidates the prefix. No extra image is allocated for it.

In the workspace benchmark with 1,000 background marks, a repeated 30,000-sample frame drew 304 live discs. One measured frame at 1× took 0.86 ms on an opaque layer and 3.20 ms on a 50% layer. At 2× the times were 1.61 ms and 9.78 ms. Repeated frames at larger resolutions can cost much more. A separate 939-frame simulation at 2× and half opacity reached about 419 MiB process RSS even with 72 MiB of explicit image reservations.

On lift, the renderer finishes the stroke inside the original cached image. It verifies the revision, layer, image epoch and prior count before keeping those pixels. The journal always receives the whole editable stroke. With 1,000 background marks, a 30,001-point stroke previously repainted 32,001 discs on lift. Reusing the prefix drew 305. At 2× the first post-lift frame fell from 74.8 to 2.3 ms for opaque layers and from 84.5 to 11.3 ms at half opacity in a representative Mac run. Cache eviction still requires repainting.

Only the on-screen renderer splits strokes. It retains the old path for 392 or fewer points, fills and partially transparent marks. Layer opacity is applied to the group after drawing. On the synthetic opaque loop, the two silhouettes agreed to within one device pixel. Antialias coverage changed by up to 207/255 in an edge channel. Neither saved geometry nor PNG uses these display batches. Raster export of pathological strokes can still take seconds.

New strokes pause at 600,000 samples so a single stroke still fits the editable SVG limit. Cancel or lift to finish. A count-only test cancelled one oversized stroke, committed another, then added a two-point line. Peak RSS was about 221 MiB. Older journals can contain larger marks. Their original samples are preserved, though a very large mark may prevent editing through SVG or saving a copy. The journal and available disk must still have room.

## Large selections

Same RGB scans at most 131,072 layer entries and 131,072 freehand vertices per callback. A single long mark can span callbacks. The result keeps slot indices and aggregate bounds, leaving original curves and pressure samples in place. It reserves eight bytes per potential match on a 64-bit build, even if few match. While scanning, the old selection can still occupy another eight bytes per slot. Editing waits for completion or cancellation.

In five runs of the isolated scan over one million matching two-point marks, the median synchronous scan took 8.27 ms. The incremental scan took 10.35 ms of work over 16 calls. Its slowest call took 1.87 ms. The display adds time between calls. Move, recolor, delete and history commands have separate costs. Copy and Transform are limited to 4,096 marks.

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

After those edits, Files reported 42 MiB of journal capacity left. **Save a copy without history** opened an 88,097,471-byte drawing with 43.9 MiB left and no available Undo or Redo. The 999,902 marks and the visible page pixels matched. The 90,097,421-byte original remained on disk. This recovered space inside the journal at the cost of a second file.

A history-free copy of the original stress drawing reloaded and encoded again with all 88,096,767 bytes identical. The copy writer checks up to 2,048 slots at a time before writing the page. A legacy freehand mark above 699,048 points cannot fit the 16 MiB copy record with placement data. This check avoids allocating the record or producing a partial copy.

## Pen copy

Pen copy keeps the pressure stroke and fits a second, constant-width line. It preserves the chosen sample as a node and requires a continuous centerline error bound of 0.5 display points at the fitting zoom. It can change tangents, close crossings and fine detail. Five synthetic comparisons against Inkscape at 1× matched a sharp corner and a cusp exactly. The other three fixtures needed up to two pixels of antialias allowance. Keep the original when the distinction matters.

In the [fitting checks](smooth_check.mojo), two 600,000-point lines became 294 and 573 anchors. The second took about 75 ms of CPU in 512-unit steps and used about 859 KiB of temporary cursor storage in addition to the original. The editor checks elapsed time after 1,024 units and targets 1.5 ms per callback. Publishing and journaling the final path are separate costs. The fitter rejects inputs above 600,000 points, 4,096 output knots or 32 million work units. Cancellation and rejection leave the drawing unchanged.

## Limits and fallback behavior

- A document has at most 64 layers, 1,048,576 mark slots and 1,048,576 author knots. Four knots per ellipse exhaust the knot budget at 262,144 ellipses even with no other curves. Undoable deletions still occupy storage. Each authored path is limited to 4,096 knots and 32,768 derived samples.
- A curve stores knots, width, a conservative bound and a sample count. Exact fill and sweep tests flatten candidates on demand. The [visibility index](visibility.md) can skip groups of 32 rows. On a memory warning, the app drops up to 32 MiB of bounds once any current erase or selection scan finishes or is cancelled. Marks, knots and undo remain. A layer with unindexed rows stays on the slower fallback for those rows until replay rebuilds its index. The caller must cancel cursors before starting a conflicting preview or replacing a document.
- Large erasures queue up to 2,048 segments, use one bit per mark for deduplication, and keep distinct hit slots until commit. One step targets 128 ordinals or 8,192 samples. Input overflow, cancellation or an invalidated snapshot discards all tentative hits. The UI may show the cursor before the deletion appears. An erase is a single undo step.
- Snapping runs only when enabled. It searches visible layers, including locked guides, for nearby centers and anchors. It checks a 0.75 ms deadline between bursts of 512 units and skips an incomplete query. A dense drawing may therefore snap less often. Snapping never changes freehand pressure samples.
- A window reserves at most 96 MiB for image caches including published snapshots. Each of the first two images is capped at 48 MiB. A third is eligible only when all three are at most 32 MiB each. A change in viewport size or scale releases the old images first. This allowance excludes the display framebuffer, compositing, export buffers and the document. Large viewports can fall through to direct rendering. A warm cache hit says little about panning or first paint.
- An opaque active layer shares its bitmap with the lower stack. Above the live stroke, the second bitmap can hold upper layers in paint order, including their own opacity groups. A probe runs once per view or content change and looks for 1,000 potentially visible, unerased upper marks within 32,768 paint positions. Smaller stacks paint directly. At 2× on the desktop, caching 100 cheap two-point marks took 1.82 ms versus 1.77 ms direct. At 1,000 the comparison was 2.11 versus 6.07 ms. Very sparse or expensive paths can defeat the heuristic. At reduced active opacity the second bitmap is needed inside that layer's transparency group. The upper stack can then use a third image, subject to the same visibility probe and the total memory limit. On a memory warning the host drops all three caches and disables the third for the lifetime of the window. In either fallback the upper artwork draws directly. For example, 834 × 1210 points at 2× needs 92.39 MiB for three images. At 1032 × 1376 and 2× only two fit. Transparency groups still have to complete as a unit, which can make a cold frame slow.
- A failed bitmap allocation or snapshot falls back to a full draw and stays there for the same epoch and viewport. Restarting a partial fill after displaying the full image would make finished strokes disappear. The cache retries on a content or viewport change or explicit purge.
- Local recovery allows 128 MiB per journal, 16 MiB per record and 24 MiB of pending payloads or 8,192 pending commands, whichever fills first. The 72-byte counter tracks each frame until its write and sync complete. The editor checks a command and any initial page header together before changing undo history. A banner appears at 8 MiB of journal space remaining. This measures space inside the journal limit, independent of free space on the device. A read publication holds up to 8,192 records and 512 KiB of payload, or one larger record. A long history can fill the journal before reaching the object limit. A copy with no history can be smaller after many edits. A pristine file can grow, and the old file remains. Keep the original until the copy has reopened successfully. The filesystem can still reject a queued save after the edit appears on canvas. Follow any recovery warning and export until storage is available.

Normal completion and cancellation release staged SVG and PNG exports when the picker finishes. If the process is killed mid-export, the temporary file may survive until the OS reclaims it. The app does not try to delete arbitrary temporary folders on launch.

## Reproduce

Run from the repository root with the Pixi environment and Apple toolchain available. The commands with `pixels` draw real pixels offscreen. The count mode uses the same app entry points but omits rasterization.

```sh
pixi run bash scripts/test_vector_editor.sh
pixi run mojo run -I src examples/vector_editor/curve_storage_check.mojo --large
pixi run mojo run -I src examples/vector_editor/snap_check.mojo --large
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

Before setting a device limit, repeat on a physical baseline iPad and a high-refresh iPad. Test cold open, a 10-minute drawing, sustained zoom and rotation of the device, lower-layer editing under translucent artwork, undo, a low-space save and recovery after termination. Record the model, OS, scale, refresh rate, thermal state, available storage, file size, peak footprint, worst input delay and missed displays. Check every edited file after a fresh launch and compare exports separately. Simulated input cannot establish Pencil latency, hover quality, palm rejection or iPad memory headroom.
