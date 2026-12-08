# What a table-row selection costs

Selecting one mounted row in the sorted data workbench builds 15 row views at
each fixture size. The original row provider copied every element of six column
lists twice during that dispatch. Borrowing the workbench state for the lifetime
of the virtual list removes those copies. Other parts of selection still visit
the entire dataset.

| Total rows | Row views built | Sorts | Provider elements copied, owned → borrowed | Median dispatch, owned → borrowed (µs) |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 15 | 0 | 1,200 → 0 | 41 → 42 |
| 1,000 | 15 | 0 | 12,000 → 0 | 129.5 → 114 |
| 10,000 | 15 | 0 | 120,000 → 0 | 953 → 1,000 |

The timing samples show no consistent improvement across sizes. The change
removes a measured source of allocation and copying. These measurements do
not establish a latency improvement.

## Where the remaining work goes

For N unfiltered fixture rows, the owned and borrowed providers did the following work per
selection. Counts were identical across all six activations at each size.

| Consumer | Observed work |
| --- | --- |
| Table | The fixed viewport and overscan produced 15 rows. Constructing the recycler initialized N positional keys. Its extent and offset arrays add further setup work outside the counters. |
| Selection status | Two requests for the hidden-selection count visited 2N visible rows in total. |
| Linked histogram | Finding the range visited N rows, then projecting the selected observation onto bins visited N more. |
| Linked plots | Applying the two selections examined N scatter points and 18 histogram points. |

## Histogram selection experiment

The workbench now indexes each visible observation with a valid Y value by
stable key when it refreshes the histogram. Selecting one row looks up its bin.
Filtering, changing fields and replacing the data rebuild the index. Sorting
only changes the traversal order used for multi-row and reverse selection.
The index holds one entry per visible valid observation. Building it adds a
pass over visible rows when the histogram has a valid range.

Each of six instrumented activations at each size went from two histogram
scans (2N row visits) to zero row visits and one lookup. Both builds applied
the linked selections to N + 18 marks and constructed 15 table rows.

| Rows | Project one row (µs) | Apply both linked selections (ms) | Mounted dispatch (ms) | Full plot-data refresh (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 4.03 → 0.38 | 0.021 → 0.021 | 0.086 → 0.081 | 0.125 → 0.140 |
| 1,000 | 45.36 → 0.36 | 0.286 → 0.215 | 0.233 → 0.254 | 1.171 → 1.029 |
| 10,000 | 494.28 → 0.38 | 4.118 → 3.496 | 2.626 → 2.195 | 10.744 → 12.886 |

Each pair shows the borrowed-provider baseline at `1e370ef` followed by the
indexed workbench. Each cell is the median of 20 samples per variant and size.
The measured projection cost stays below half a microsecond across this sweep.
Dispatch and refresh timings vary by size. At 10,000 rows refresh took about
2.14 ms longer. Applying linked selections still visits all 10,018 marks.
That makes the plot runtime's selection-to-mark lookup the next experiment.
Check the selected hit order and mark visibility against the existing scan
before adopting an index there.

Projection and application are timed in separate batches of 32, alternating
two preselected observations. Application uses precomputed bins. A refresh
sample rebuilds both plots from the same fixture with an empty model selection.
These are independent workloads with different starting states and cannot be
summed to obtain dispatch time. The dispatch sample uses the ordinary mounted
semantic press described below. Native presentation is outside these timings.
[Raw histogram timing samples](histogram-timings.json)

To reproduce the histogram experiment, run the following from the repository
root with the indexed implementation checked out. Use the uninstrumented
binaries for timing and the counting runner for work totals.

```sh
(
    set -e
    experiment=experiments/workbench-selection
    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    git archive 1e370ef src | tar -xf - -C "$tmpdir"
    python3 "$experiment/count.py" --source-root "$tmpdir"
    python3 "$experiment/count.py"
    pixi run mojo build -O3 -I "$tmpdir/src" "$experiment/benchmark.mojo" -o "$tmpdir/baseline"
    pixi run mojo build -O3 -I src "$experiment/benchmark.mojo" -o "$tmpdir/indexed"
    for variant in baseline indexed indexed baseline baseline indexed indexed baseline; do
        "$tmpdir/$variant"
    done
)
```

## Applying linked selections to plot marks

The runtime used to copy each interactive point and materialize a list of its
selection keys while scanning. It now borrows the point and reads its primary
key or contributor keys in place. Clearing a selection returns immediately.
A nonempty selection still scans the visible series in plot order, so a
direct edit to a point's key or contributors takes effect on the next call.

| Rows | Apply both linked selections, before → after (µs) | Mounted dispatch, before → after (µs) | Full refresh, before → after (ms) |
| ---: | ---: | ---: | ---: |
| 100 | 21.81 → 1.02 | 62.5 → 63 | 0.120 → 0.076 |
| 1,000 | 151.25 → 5.89 | 212.5 → 59.5 | 0.755 → 0.564 |
| 10,000 | 1,487.73 → 79.00 | 1,822.5 → 301 | 7.125 → 5.530 |

The baseline is `8e1270a`, which includes histogram indexing. The workbench
still builds 15 rows, applies two linked selections, visits N + 18 marks and
uses one histogram lookup. The speedup at 10,000 rows came from reducing work
per mark. The 100-row dispatch medians were within 0.5 µs of each other.

### Would a persistent key index pay for itself?

A separate prototype maps a key to its ordered hits in a fixed plot snapshot.
It only handles single-key queries. Each process alternates the same two
fixture rows through the optimized live scan and through prepared scatter and
histogram indices. Checks compare hit identity and ordering, including repeated
marks, contributors, hidden series, noninteractive points and missing keys.

| Rows | Live scan (µs) | Snapshot lookup (µs) | Build both indices (µs) | Selections to recover build cost |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 0.97 | 0.53 | 15.5 | 36 |
| 1,000 | 4.72 | 0.55 | 133 | 32 |
| 10,000 | 48.45 | 0.59 | 1,224 | 26 |

The last column divides median construction time by the per-selection saving
and rounds up. It excludes index destruction and memory cost. Index storage
grows with the number of key-to-hit entries. These microbenchmarks use two
fixture rows in source order. The mounted benchmark uses sorted rows and runs
in separate processes. Compare variants within each table.

Keep the live scan as the default. A plot's public series and points can change
without advancing its revision, including changes to contributor identity or
interactivity. A retained index needs an immutable mark snapshot or a mutation
boundary that covers every such edit. Revisit it for a workload that repeatedly
selects on the same plot between refreshes. For the workbench, the next measured
source of redundant work is computing hidden selection counts twice per press.

To reproduce, use the histogram experiment commands above with baseline
`8e1270a`. Build `linked-index.mojo` with the candidate source and the same
`-O3` flags. Run the baseline, candidate and snapshot binaries in that order,
then in reverse order, and repeat the sequence once. Each binary discards a
warm-up and emits five samples per size. Timing excludes painting and native
presentation. The reproduction used Mojo 1.1.0 on arm64 macOS.
[Raw linked-selection samples](linked-timings.json)

## Counting hidden selections

The status message and table header both ask how many selected keys the
current filter hides. Empty selections and empty views now return immediately.
When every row is visible, the model checks whether each selected key identifies
its source row directly. This works for generated keys in any sort order.
For sparse keys or a partial view, the model scans visible rows until it finds
every selected key or reaches the end. A hidden key can still require the whole
visible scan. The change adds no retained index or refresh work.

| Rows | Visible rows visited per press, before → after | Selected keys checked directly per press, before → after | Median mounted dispatch (µs), before → after |
| ---: | ---: | ---: | ---: |
| 100 | 200 → 0 | 0 → 2 | 56.5 → 59 |
| 1,000 | 2,000 → 0 | 0 → 2 | 71.5 → 79 |
| 10,000 | 20,000 → 0 | 0 → 2 | 754.5 → 426 |

All six instrumented presses per size gave the same counts. The timing table
uses 40 uninstrumented presses per variant and size. At 10,000 rows the eight
process medians ranged from 217 to 1,943 µs before and 135 to 612 µs after.
The work reduction was reproducible. The size of the latency gain is uncertain,
and the two smaller fixtures had higher pooled medians after the change.

To reproduce, use the histogram experiment commands above with baseline
`dcdb258` and run the eight-process sequence twice. The measured fixture
has no active filter. The workbench model tests compare visible and hidden
counts with a full scan after sorting, filtering, and successful or rejected
imports, including sparse and absent keys. [Raw dispatch samples](visibility-timings.json)

## Constructing the virtual table

The workbench recreated a recycler for every build, even though its rows all
have the same height and its builder already resolves each position to a
stable source-row ID. It now uses `VirtualListState` to clamp the offset and
compute the visible range. The enclosing table portal lays out the resulting
row declarations.

| Total rows | Recycler array entries initialized per press, before → after | Median mounted dispatch (µs), before → after | Median batched setup (µs), recycler → fixed-height state |
| ---: | ---: | ---: | ---: |
| 100 | 401 → 0 | 37 → 34.5 | 0.593 → 0.001 |
| 1,000 | 4,001 → 0 | 43.5 → 37 | 3.750 → 0.001 |
| 10,000 | 40,001 → 0 | 117 → 71 | 42.062 → 0.002 |

Six instrumented presses per size each built 15 rows. At 10,000 rows the
recycler initialized 10,000 keys, 10,000 extents, 10,000 measurement flags
and 10,001 prefix offsets per press. The dispatch timings cover 40
uninstrumented presses per variant and size. The 10,000-row process medians
ranged from 95 to 133 µs before and 57 to 75 µs after. Compare timings within
this run, since host load varied across experiments.

The separate setup measurement constructs instances in reserved storage and
checks their contents after timing. It batches 32 recyclers or 4,096 scalar
states to resolve the shorter operation. Setup excludes teardown, building
rows, dispatch and painting. It isolates a cost and is not an additive
breakdown of dispatch. [Raw samples in nanoseconds](recycler-timings.json)

To reproduce, use baseline `713e3fc` in the histogram experiment commands
and run the eight-process dispatch sequence twice. Build `recycler.mojo`
with both source trees using the same `-O3` flags. Compare their `window`
and `row` output lines, then run the candidate eight times for the setup
measurements. The mounted check compares row IDs with the original recycler
and records bounds, text and accessibility values. All 199 row records
matched across 14 windows covering aligned and fractional scrolling, both
ends, sorting, filtering, resize and an empty result.

The native offscreen workbench quick benchmark also passed all 12 cases at
10,000 and 100,000 rows with one warm-up and one sample per case. It exercised
cold load, filter, hover, resize, scroll and selection. On-screen latency was
outside this experiment.

## Editing a filter on a sorted table

A threshold edit used to apply the field, rebuild and sort the visible rows
with the previous threshold, then rebuild and sort again with the new one.
The combined setter now validates the field and applies both inputs before
deriving the visible rows once. This matters even when only the threshold
changes.

| Source rows | Filter row visits per edit | Sorts per edit | Median mounted dispatch (ms) | Median software render (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 2,000 → 1,000 | 2 → 1 | 0.555 → 0.491 | 8.85 → 8.63 |
| 10,000 | 20,000 → 10,000 | 2 → 1 | 4.22 → 3.87 | 11.59 → 12.64 |

At 10,000 rows the baseline sorted 8,822 row entries across the two passes
on every edit. The new path sorted the 3,529 rows that passed the narrower
threshold or the 5,293 that passed the wider one. Both builds returned the
same visible and hidden-selection counts and the same retained-control and
plot raster checksums for every measured edit. Model tests check the exact row
order with ties, missing values, a changed field and a rejected field.

The mounted fixture uses a descending sort, two selected keys and a 1180 × 820
viewport. Each process alternates the text input between 4.50 and 3.50,
discards the first pair and records six edits per size. Dispatch includes
model changes and mounted view updates. Rendering covers retained paint,
plot scene construction and both software raster passes. Pixel checksums are
outside the timers. The four processes per build ran in alternating order on
arm64 macOS with Mojo 1.1.0 (8189361e). The dispatch medians fell at both
sizes, while the render medians moved in opposite directions. On-screen
presentation was outside the measurement. [Raw timing samples](filter-timings.json)

To reproduce, use the row-provider protocol below with baseline `a6954d7`,
add `--filter-edits` to both counting commands and build `filter.mojo` for
both timing binaries. Compare their `result` lines after the eight-process run.

## Reading mounted rows directly

The workbench model already stores each row's key, cell values, validity
flags and visible position. The table now reads the two axis cells from
that model when it builds a mounted row. This removes six list fields from
the demo component and their initialization, copy and refresh paths.

We compared the previous full refresh, a threshold-only change that copied
just the visible indices, and direct model reads. All three built 15 rows
per edit. At 10,000 source rows the full refresh copied 10,000 keys, wrote
40,000 axis value and validity entries, and copied 3,529 or 5,293 visible
indices depending on the threshold. The partial refresh copied just those
indices. Direct reads performed zero table-cache writes in either direction.

| Median time at 10,000 rows | Full cache | Visible indices only | Direct model reads |
| --- | ---: | ---: | ---: |
| Isolated table-cache refresh | 192 µs | 0.65 µs | No refresh |
| Mounted filter dispatch | 2.97 ms | 2.59 ms | 2.46 ms |
| Software render after dispatch | 9.90 ms | 9.81 ms | 9.34 ms |
| Mounted row press | 74 µs | Unmeasured | 76 µs |

At 1,000 rows the three median filter dispatch times were 0.429, 0.380 and
0.390 ms, respectively. At 10,000 rows direct reads had a lower dispatch
median than the full cache in all six process pairs. Row-press medians
varied between processes and offer little evidence of a consistent change.
The isolated refresh measures warm cache work separately from dispatch.
These headless measurements exclude native input and display presentation.

A host can fill a missing cell through the model's mutable storage. After
an edit from missing to 77 and a new threshold, the baseline and direct
version displayed 77. The partial refresh still displayed missing. This
distinction matters even when dataset size and axis names stay the same.
The mounted regression also checks row identities, labels, missing values
and selection on filter edits, an axis switch and same-size CSV replacement.
All 199 mounted row records matched the baseline across 14 windows in the
recycler experiment, including scrolling, sorting, filtering and resizing.

For reproduction, archive baseline `c1f92d1` twice as in the protocol below.
Apply [the partial-refresh patch](visible-cache.patch) from the second copy
with `patch -p1`. Build `filter.mojo` with `-O3` against each baseline
copy and the implementation. Run each of the six possible process orders
once, recording six warmed edits per size per process. Run the filter work
counters on each source tree separately. For the row-press control, build
`benchmark.mojo` against the baseline and implementation and alternate
their order across six pairs of processes. Build `cache-refresh.mojo`
against the unmodified baseline and run it six times to time the isolated
operations. The shorter index-copy operation uses batches of 64.
[Raw samples in nanoseconds](cache-timings.json)

## Editing a filter in a visible AppKit window

On December 7, 2026, a sorted 10,000-row fixture at `e4457ff` took a median
26.61 ms from a synthetic key event's timestamp to the final probe inside
AppKit's drawing callback (nearest-rank p95 35.52 ms). Narrowing to 3,529 rows
took a median 25.54 ms and widening to 5,293 rows took 29.75 ms. Each process
opened a visible 1180 × 820 point workbench window at 2× on macOS 27.2.1 arm64.

The experiment patches a scratch copy of the example host to initialize the
same sorted, two-selection fixture as the mounted benchmark. Before each edit
it checks visibility and the focused AppKit field editor, selects the leading
digit, then posts a key-down to the application. The editor replaces that digit
to alternate between 4.50 and 3.50. Model checks between samples verify the
threshold, visible count, hidden selection, total selection and sort direction.
Each edit produced one Moxi text-input event in its measured frame. Three fresh
processes ran ten alternating edits each. The first pair in each process warmed
both directions, leaving 24 edits for the summaries.

| Interval | Median ms |
| --- | ---: |
| Key timestamp to Moxi event receipt | 2.36 |
| Receipt to dispatch | 0.31 |
| Dispatch and layout | 2.42 |
| End of dispatch to start of plot scene | 4.75 |
| Plot scene construction | 2.15 |
| End of scene construction to frame ready | 0.54 |
| Frame ready to draw start | 0.37 |
| AppKit draw callback | 14.06 |

The earlier headless direct-read benchmark measured 2.46 ms for dispatch and
9.34 ms for software rendering. Native dispatch was similar on this run. The
renderers, backing scale and timing boundaries differ, so a renderer speed
ratio cannot be inferred. Stage medians are computed independently.

The largest measured interval was AppKit drawing. Next, split native drawing
time between plot rasterization, compositing and control painting during the
same filter edits. That would show which drawing work merits changing. This
trace covers CPU work through the draw callback. Physical input delivery,
compositor presentation and display scanout remain unmeasured.

Run `bash experiments/workbench-selection/native-filter.sh > timings.csv`
from the `07bdfb9` checkout with an unlocked macOS desktop. Keep the three
short-lived workbench windows visible and focused. The historical script builds the
optimized host and input driver in a temporary directory. It checks sample
order, queue contents and monotonic timestamps before emitting the CSV.
A second three-process run through the reproduction script yielded a median
28.17 ms end to end, 13.11 ms inside drawing and 3.46 ms in dispatch.
[First run](native-filter-timings.csv) · [Reproduction run](native-filter-replay.csv)
(both include warmups).

## Where native filter drawing spends time

On December 7, 2026, the native rectangle painter consumed a median **80.1%
of each draw callback** on the sorted 10,000-row threshold fixture. Narrowing
the filter painted 3,551 rectangles in 8.65 ms. Widening it painted 5,317 in
12.18 ms. The scatter plot emits rounded rectangles for its point marks.
The counts include other rectangle commands in the combined plot scene.

| Median per stage, instrumented build | ms |
| --- | ---: |
| Plot rectangle painting | 11.22 |
| Remaining plot raster work, including context flush | 0.66 |
| Remaining custom-paint work, including bitmap allocation and context setup | 1.04 |
| Drawing the cached bitmap into the view | 0.07 |
| Controls, surface fill and remaining view work outside custom paint | 0.84 |

The source was the native host and example from `fdd4ad5`, built on arm64
macOS 27.2.1. Both builds used the preceding key-event workload and existing
frame timing. Only the instrumented build added timestamps inside the draw
callback. Each of four pairs ran both builds in fresh processes, reversing
order every pair. Dropping the first two edits per process left 32 samples per
build. Every measured instrumented edit rebuilt and composited one plot layer.
Stage medians are independent. The bitmap draw interval measures CPU time
submitting the composite. It excludes later window-server and display work.

| Median interval | Ordinary | Instrumented |
| --- | ---: | ---: |
| Draw callback | 13.85 ms | 13.77 ms |
| Synthetic key to draw completion | 24.83 ms | 27.59 ms |

The dominant stage was consistent across process pairs. The differences in
whole-frame medians varied by pair, so these runs do not resolve probe overhead
or a change in user-visible latency.

Two extra processes captured the settled AppKit content view at 2360 × 1640
pixels after each edit direction. Both RGBA buffers matched their ordinary
counterparts byte for byte, and the two thresholds produced distinct images.
The fixture also checked row counts, hidden selections and sort direction.
[3,529 visible rows](native-draw-narrow.png) ·
[5,293 visible rows](native-draw-wide.png)

The next candidate is to avoid reinstalling an identical fill color on
consecutive rectangle commands. Count eligible transitions first. Keep each
mark's draw order, path and alpha blending, and check mixed styles and
overlapping marks as well as both threshold captures. The timers measure the
whole rectangle painter and cannot distinguish color setup, path construction
and Quartz rasterization within it.

Reproduce with `bash experiments/workbench-selection/native-draw.sh > timings.csv`
from the `c129249` checkout on an unlocked macOS desktop with Python and Pillow.
The script compiles the probes in a scratch copy and checks captured pixels,
event/frame identity, rebuild counts and timestamp order before writing results.
[Raw timings, including warmups](native-draw-timings.csv)

## Reusing consecutive rectangle fills

On December 7, 2026, the narrower filter painted 3,551 rectangles in six
consecutive runs of fill color. The wider filter painted 5,317 rectangles in
six runs. The native painter now sets the first fill in every slice, then sets
it again only when the four stored RGBA components change. Each rectangle still
gets its original path, fill and stroke in order. The change applies to the
AppKit custom rectangle painter.

| Median interval | Baseline | Reuse fill |
| --- | ---: | ---: |
| Rectangle painter, alternating implementations within each process | 12.11 ms | 10.30 ms |
| Native draw callback, separate binaries | 15.35 ms | 13.02 ms |
| Synthetic key timestamp to end of draw callback, separate binaries | 26.01 ms | 25.15 ms |

Against baseline `c129249`, all six process pairs had lower median draw times
with reuse. Each pair ran both binaries in alternating order, with eight
warmed edits per binary (48 per build). A separate six-process replay switched
painters every two edits inside the same process and reversed the starting
order between processes (24 warmed samples per painter). All six also favored
reuse inside the timed rectangle loop. High confidence in the direction for
this fixture; color diversity, host load and other painter workloads could
change the magnitude. Physical input and display presentation remain unmeasured.
[Frame samples](native-fill-timings.csv) · [Painter samples](native-fill-painter.csv)

In separate capture processes, both settled 2360 × 1640 RGBA images matched
their same-run baseline byte for byte. The images from the preceding drawing
study differ in one table-row highlight, including in the current baseline.
The native fixture verified the threshold, visible counts, selection and sort
on each edit. The 1× and 2× reference-painter tests covered overlapping
translucent fills, mixed strokes and repeated colors across a slice boundary.
The cache and scoped-paint tests also passed.
[Narrow capture](native-fill-narrow.png) · [Wide capture](native-fill-wide.png)

To repeat, build the preceding native threshold fixture against each revision
using the commands in `native-filter.sh`. Use `native-draw-input.m` for the
input object so separate capture runs can set `MOXI_DRAW_CAPTURE`. Run six
pairs of processes, alternating which binary starts. Parse the logs with
`native-filter-trace.py`. For the within-process comparison, apply the
[painter probe patch](native-fill-probe.patch) to a scratch copy of the
baseline native host, compile with `-I native`, and link that object into the
same fixture. Alternate unset and set `MOXI_FILL_REVERSE` across six launches.
Discard edits zero and one per process in both comparisons. In a separate
counting run, count the first rectangle and each pair of adjacent unequal
RGBA arrays within the slice.

## Editing a CSV path

Typing a local filename changes the text editor. The dataset and both plots
stay the same until import. At `03247a9`, the workbench reused plot output
for committed path text, including native keyboard edits routed through
focus. It checked every event before dispatch and verified that both plot
bounds still matched.

On December 7, 2026, a sorted 10,000-row fixture ran in a visible 1180 × 820
point AppKit window at 2× on arm64 macOS 27.2.1. Four process pairs each ran
ten native field-editor keystrokes, alternating which mode ran first. Both
modes used the same optimized binary. The reference forced the previous
rebuild behavior. Medians exclude the first two edits per process, leaving
32 edits per mode.

| Path-only edit | Force rebuild | Reuse plots |
| --- | ---: | ---: |
| Combined scenes built over 40 edits | 40 | 0 |
| Plot rasters built over 40 edits | 40 | 0 |
| Median total time inside canvas draw callbacks per edit | 16.41 ms | 0.80 ms |
| Median posted key to completion of host and canvas work | 24.41 ms | 5.97 ms |

The completion boundary is the later of frame ready and the last canvas draw
return. A retained frame can draw synchronously during control rendering,
before the host marks the frame ready. The existing post-ready timing trace
missed that draw. These probes measure AppKit work through both boundaries.
Physical input and display presentation were outside the measurement.
[Raw samples, including warmups and controls](native-path-timings.csv)

Each run then narrowed the threshold, sent one mixed batch in each order
and imported a two-row CSV from disk. Each of those four frames rebuilt
one combined scene and one raster. The fixture checked the filename, threshold,
visible and selected row counts, sort state and imported keys. In separate
capture runs the 2304 × 504 pixel plot area matched the reference at all seven
checkpoints. Path edits kept the original pixels, widening restored them,
and narrowing and importing each produced a distinct image.
[Plot captures after a path edit, narrowing and import](native-path-plots.png)

Reproduce this event-specific run from `03247a9` with
`bash experiments/workbench-selection/native-path.sh` on an unlocked macOS
desktop with Python and Pillow. The runner checks event kinds, queue depths,
counters, timestamps and plot pixels before emitting CSV.

## Presenting controls and plots together

On a threshold edit, the workbench used to present updated controls with the
old plot raster. Submitting the new scene then dirtied the canvas for another
AppKit draw. The workbench now uses the existing deferred renderer and calls
`window.present()` once after preparing each frame, including the initial
frame and edits that reuse the plots.

On December 7, 2026, four process pairs replayed the CSV-path experiment above
in a visible 1180 × 820 point AppKit window at 2× on arm64 macOS 27.2.1.
Both modes used the same optimized binary and retained path-only plots.
The split mode reproduced the host behavior at `03247a9`. Each process
delivered ten native path edits, a threshold edit, mixed edits in both orders,
and an import from disk. The runner alternated which mode started first.

| Per plot-changing frame, 16 frames per mode | Split | Combined |
| --- | ---: | ---: |
| Canvas draws per frame | 2 | 1 |
| Draws completed when the new scene was ready | 1 | 0 |
| Final draw completed before the next event-loop wait | 0 of 16 | 16 of 16 |
| Median time inside canvas draw callbacks | 12.12 ms | 11.99 ms |
| Median time from event receipt to host and canvas completion | 25.06 ms | 17.28 ms |

The median receipt-to-completion time fell in all four process pairs.
The early draw in split mode took a median 1.80 ms. The remaining difference
includes AppKit scheduling and other host work. Completion is the later of
the frame-ready timestamp and the last draw callback return. Physical input
and display presentation were outside this measurement.
[All samples and publication counters](native-publication-timings.csv)

All 40 path-only edits in each mode drew once before the next wait with zero
scene and raster builds. Median posted-key to completion on the 32 warmed
edits was 5.87 ms split and 4.97 ms combined. Both modes passed the native
field-editor and AppKit accessibility focus and value checks. Each of the
four plot-changing actions rebuilt one scene and one raster. Seven settled
plot captures matched across modes, and the three distinct plot states also
matched the previously saved pixels.
[Path edit, narrowed threshold and imported plots](native-path-plots.png)

Reproduce this event-specific run from `6f58b97` with
`bash experiments/workbench-selection/native-path.sh publication` on an
unlocked macOS desktop with Python and Pillow. Timing runs exclude bitmap
capture. The separate capture processes repeat the same state and draw-count
checks.

## Sorting the native table

Sorting changes the virtual table's row order. Both plots draw the filtered
rows in source order. At `07bdfb9`, the host retained the combined plot
scene and its raster at unchanged plot bounds when the Sort button was
pressed or a routed action reversed the sort. A plot-changing event in the
same batch still forced a rebuild.

On December 8, 2026, four pairs of processes ran the same optimized native
binary on an Apple M4 with macOS 27.2.1 and Mojo 1.1.0. Each used a visible
1180 × 820 point window at 2×, a 10,000-row fixture, and two selected keys.
Each process made ten clicks, delivering AppKit mouse-down and mouse-up
together before the host drained its queue. The reference forced a rebuild.
The order of the two modes alternated by pair. The latency runs excluded
bitmap captures and dropped the first two clicks per process for the medians.

| Complete sort click | Force rebuild | Reuse plots |
| --- | ---: | ---: |
| Scenes built over 40 clicks | 40 | 0 |
| Plot rasters built over 40 clicks | 40 | 0 |
| Canvas draws over 40 clicks | 40 | 40 |
| Median queue receipt to canvas draw return, 32 clicks | 26.52 ms | 4.37 ms |

The median was lower with reuse in 4 of four pairs.
The interval starts when the native host queues mouse-down and ends in the
AppKit draw callback. Physical input and compositor presentation were outside
the measurement. [Timing samples and frame counters](native-sort-timings.csv)

Both mixed batches rebuilt exactly once in every process. Sort followed by
filter narrowed the table from 5,293 rows to 3,529 and hid one selected key.
Filter followed by sort restored the rows, selection visibility and original
plot pixels. A press and release in separate frames, Enter on the focused
Sort button and AppKit accessibility press each redrew the controls without
rebuilding the plots in reuse mode. Every step checked the full sorted order,
mounted accessibility row IDs, button focus and pressed state.

Separate capture processes compared nine plot states and four table states
pixel for pixel across modes. Ascending and descending sorts changed the
visible table pixels while preserving both plots. One unforced replay of
the host at `6f58b97` independently reproduced the reference's build and
draw counts for all 16 steps. [Ascending and descending table captures](native-sort-rows.png)

Reproduce this event-specific run from `07bdfb9` with
`bash experiments/workbench-selection/native-path.sh sort` on an unlocked
macOS desktop with Python and Pillow.

## Declaring row order and retaining each plot

The virtual table reads the filtered rows in display order. Scatter and
histogram share a `WorkbenchPlotRows(WorkbenchRowOrder.SOURCE)` binding.
Filtering and import invalidate both row orders. Sorting advances the table
order revision alone. Each `PlotView` retains its scene and refreshes it when
the plot data, viewport or interaction state changes. The AppKit host asks
the workbench to refresh both layers after layout, and submits one combined
paint pass when either layer changes.

The application test adds a line plot with a `WorkbenchRowOrder.TABLE`
binding and nonmonotonic CSV keys. Sorting reorders the line's input and
changes its rendered path. The selected key survives, and neither original
plot builds a scene. The test also exercises a scatter hover that rebuilds
one layer, and checks retained against fresh SVG after routed path edits,
table scrolling, resize, failed and successful import, and linked selection.

On December 8, 2026, the native sort replay ran four alternating process
pairs with the 10,000-row fixture, macOS 27.2.1 and Mojo 1.1.0. Each ran in a
visible 1180 × 820 point window at 2× on an Apple M4. The forced mode calls
`combined_scene` directly for every submitted frame. The retained mode
counts each rebuilt plot separately from the combined AppKit raster.

| Work across 40 complete sort clicks | Event-specific host at `07bdfb9` | Retained layers | Forced rebuild |
| --- | ---: | ---: | ---: |
| Individual plot scenes built | 0 | 0 | 80 |
| Combined rasters built | 0 | 0 | 40 |
| AppKit canvas draws | 40 | 40 | 40 |
| Median native queue receipt to draw return over 32 warmed clicks | 4.37 ms | 3.84 ms | 30.62 ms |

The event-specific column uses the earlier checked-in samples. The retained
and forced columns use paired replays in the current checkout. Both mixed
sort/filter orders built two plot scenes and one raster per frame. Separate
press and release frames, keyboard Enter and AppKit accessibility activation
kept both scenes current. The harness checked full row order, mounted
accessibility row IDs, focus and pressed state, selected and hidden keys,
and matching pixels in nine plot and four table captures across modes.
Physical input delivery and display presentation were outside the timing
interval. [Event-specific samples](native-sort-timings.csv) ·
[Retained and forced samples](native-retained-sort-timings.csv)

AppKit retains one raster for the two plot layers. If an interaction changes
one plot, the other plot's scene stays cached and AppKit still rebuilds the
combined raster. The line plot is an application-level authoring probe.

The native path replay used the same fixture and four alternating process
pairs. Both modes used split publication, as in the earlier path experiment,
to isolate scene reuse.

| Work across 40 path edits | Retained layers | Forced rebuild |
| --- | ---: | ---: |
| Individual plot scenes built | 0 | 80 |
| Combined rasters built | 0 | 40 |
| AppKit canvas draws | 40 | 80 |
| Median synthetic key to host and draw completion over 32 warmed edits | 4.32 ms | 23.50 ms |

The interval starts just before creating the key event and ends at the later
of frame ready and the last draw return. The probe delivers each key directly
to the field editor. Earlier runs posted the key to AppKit, so compare timings
within these paired runs. The replay checked native field-editor and
accessibility focus and values, selection, the filtered table, both mixed edit
orders, and a successful CSV import. Seven plot captures matched the forced
reference pixel for pixel. The path edit, narrowed threshold and imported
plot captures also matched the checked-in baseline images.
[Path samples](native-retained-path-timings.csv) ·
[Matching baseline plot captures](native-path-plots.png)

The publication replay kept scene retention enabled and ran four alternating
pairs of split and combined frames. On all 16 plot-changing frames per
mode, both modes built two plot scenes and one raster. Split publication
drew twice, including one draw before the new plot scene was ready. Combined
publication drew once after it was ready. Both modes completed the final
draw before the next event-loop wait and matched at all seven plot capture
checkpoints. Median native queue receipt to host and draw completion for
those frames was 22.71 ms split and 19.52 ms combined.
[Publication samples](native-retained-publication-timings.csv)

Run the native checks from the repository root on an unlocked macOS desktop
with Python and Pillow. The path replay delivers a synthetic key to the
workbench window's AppKit field editor and filters ambient pointer motion,
scrolling, and pointer cancellation while the fixture runs. The sort replay
uses the key window's pointer, keyboard and accessibility routes. Each command
emits CSV after validating both modes and their captures. Set
`MOXI_PATH_EVIDENCE_DIR` to keep the images and process logs.

```sh
bash experiments/workbench-selection/native-path.sh sort
bash experiments/workbench-selection/native-path.sh path
bash experiments/workbench-selection/native-path.sh publication
pixi run workbench-test
pixi run test
pixi run native-custom-paint-cache
pixi run data-workbench-build
```

## Row-provider experiment protocol

Run from the repository root at `fb1f346`. The baseline is `25b4840`; the candidate changes
the workbench row provider to borrow its input. The measurements used native
arm64 macOS and Mojo 1.1.0 (8189361e) on 2026-12-07.

```sh
experiment=experiments/workbench-selection
tmpdir=$(mktemp -d)
git archive 25b4840 src | tar -xf - -C "$tmpdir"
python3 "$experiment/count.py" --source-root "$tmpdir"
python3 "$experiment/count.py"
pixi run mojo build -O3 -I "$tmpdir/src" "$experiment/benchmark.mojo" -o "$tmpdir/owned"
pixi run mojo build -O3 -I src "$experiment/benchmark.mojo" -o "$tmpdir/borrowed"
for variant in owned borrowed borrowed owned owned borrowed borrowed owned; do
    "$tmpdir/$variant"
done
```

The benchmark sorts once, fixes the viewport at 1180 × 820 and uses the
workbench's existing multi-select control with one selected row at a time.
Each sample activates one of the first two sorted rows through App's semantic
press path, starting with an empty selection. A second, untimed activation
deselects it. After both operations the benchmark checks all mounted row
markers against the expected source ID, compares row text and fill with a
fresh component build, and checks the linked selection counts and scatter key.

The timing covers App dispatch and retained view update. Sorting, setup,
correctness checks, paint, native input and presentation are outside it. Each
process discards one warm-up per size and records five samples. The table uses
the median of 20 observations per variant and size, across four processes in
alternating order. [Raw samples](timings.json) are in nanoseconds, grouped by
variant, process and row count.

The counting runner adds probes to a temporary source copy and compiles a
separate binary. Use its `work` records for counts and the uninstrumented
binaries for timing. Provider copies count column elements, not bytes or all
allocations in the app. This fixture uses dense keys and no active filter.
