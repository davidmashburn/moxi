# Moxi Plot

Moxi Plot is the first product built on Moxi's portable data, scene, and
interaction contracts. It lives in the sibling `moxi_plot` package, which
depends on `moxi` for geometry, scene, style, accessibility, and the renderer
packet contract (`moxi.plot_render`); `moxi` never imports `moxi_plot`. A plot
can be inspected and tested without a window; the same `Scene` can then be
rendered by the deterministic software backend, macOS Metal, or
browser-compatible SVG.

## Smallest useful example

```mojo
from moxi import Rect
from moxi_plot import PlotDataTable, PlotSpec, plot_from_spec

var data = PlotDataTable()
for index in range(20):
    _ = data.append(Float32(index), Float32(index % 7))

var spec = PlotSpec("signal")
_ = spec.add_line("signal", "x", "y")
_ = spec.add_hover()
_ = spec.add_brush()
_ = spec.add_pan_zoom()
_ = spec.add_click_select()
_ = spec.add_lasso()
var plot = plot_from_spec(spec, data, Rect(0.0, 0.0, 640.0, 360.0))
var scene = plot.build_scene()
```

`PlotSpec` is serializable and owns declarative configuration. `Plot` owns
compiled scales, marks, layout, hit regions, and accessibility summary.
`PlotRuntime` adds persistent viewport and selection state; `PlotView` combines
that runtime with a Moxi view boundary.

## Data and statistical recipes

`PlotDataTable` has typed nullable columns, dictionary-backed categories,
monotonic versions, and stable row keys independent of sorting, filtering, or
level-of-detail reduction. `snapshot()` copies the table for an immutable
boundary. `view()` and `view_selection()` borrow the original table and copy
only row indices, so a filtered selection does not duplicate column storage.
Transforms materialize when they change rows or values.

For a batch of imported rows whose explicit keys are not increasing, use
`append_rows(keys, x, y, x_valid, y_valid)`:

```mojo
var accepted = data.append_rows(
    [900, 42, 7000],
    [1.0, 2.0, 3.0],
    [5.0, 0.0, 8.0],
    [True, True, True],
    [True, False, True],
)
```

All five lists must have equal length. Negative keys, duplicates within the
batch, or keys already present return `False` without appending any rows or
changing the version. Existing extra columns receive missing values. Successful
rows preserve input order and advance the version once per row; generated keys
continue beyond the largest accepted key, or remain exhausted after `Int.MAX`.

The batch validates keys in expected O(existing + incoming rows) time with a
temporary hash set of that size. It retains no index, so copying, rollover, and
direct mutation of public key storage cannot leave a stale batch index. Use a
single substantial batch: repeatedly submitting tiny batches rescans existing
keys. Ordinary `append` and increasing `append_with_key` calls avoid this hash
allocation; nonmonotone single-row appends still scan for duplicates. In the
workbench experiment, batch construction removed the nonmonotone quadratic
cost but added temporary memory and overhead for already-monotone input.

Reproduce the bounded comparison from the repository root:

```sh
mkdir -p dist
pixi run clang -O3 -Wall -Wextra -Werror -c native/benchmark_clock.c -o native/benchmark_clock.o
pixi run mojo build -I src -Xlinker native/benchmark_clock.o benchmarks/plot_key_construction.mojo -o dist/plot-key-comparison
dist/plot-key-comparison > dist/plot-key-comparison.tsv
```

It measures three in-process repetitions at 1k, 10k, and 100k rows for monotone,
reversed, deterministically shuffled, and sparse shuffled keys. Each case pairs
single-row and batch construction. Key generation is excluded; batch input
value/validity lists are included. The printed samples are construction elapsed
timings, not native frame latency. Preserve the full output and run without
competing compilation or benchmarks when comparing changes.

The current recipe set is deliberately small but executable:

| Recipe | Output | Notes |
| --- | --- | --- |
| `add_histogram` | x/x2 bins, y/count | Equal-width bins; zero-count bins are retained. |
| `add_density` | x/y | Histogram-derived density with area approximately one. |
| `add_ecdf` | sorted x/y | Stable-key sorted empirical cumulative distribution. |
| `add_box` | q1/q3 plus low/high/median | Tukey-style whiskers; optional category grouping. |
| `add_heatmap` | x/x2/y/y2/count | Rectangular 2D density bins. |
| `add_hexbin` | x/x2/y/y2/count | Bounded rectangular compatibility fallback; hex tessellation is staged. |
| `add_regression` | sampled x/y | Ordinary least-squares line over the observed x domain. |

Every recipe is a pure transform in the spec and can be validated against its
source table. The layer mark consumes the derived fields, so the transform
does not leak renderer-specific geometry into the data source.

## Interaction and linking

Selections are stable row keys, not screen rectangles. Click selection,
interval brushing, and option-drag lasso selection update `PlotRuntime` and
remain available for tooltips, accessibility, and data-table fallback. A
`PlotLink` explicitly captures one runtime's selection and applies it to
another runtime. This explicit propagation makes update ownership visible and
avoids hidden global state; an application can choose union/intersection or
cross-filter its own data views.

`PlotView` treats the interaction list as behavior configuration: a view with
no interaction declarations is inert, and only declared hover, brush,
pan/zoom, click-select, keyboard, and lasso gestures are accepted. The
lower-level `PlotRuntime` constructor remains permissive for imperative hosts;
call `runtime.configure(spec)` when compiling a declarative view.

The plotting demos use that contract as a retained interaction surface. In
`pixi run demo-browser`, open `Plot Scene` or `Plot Gallery` and use the
toolbar to reset the viewport, clear the selection, toggle the sample marks,
or start the reactive stream. Hovering shows the crosshair/tooltip; clicking
or using the arrow keys selects a point; drag pans; scroll zooms; shift-drag
brushes an interval; and option-drag selects a free-form lasso. The gallery
also demonstrates stable-key linked selection in its headless replay. These
patterns are inspired by Altair's declarative selections and linked-brush
examples ([interaction guide](https://altair-viz.github.io/user_guide/interactions/index.html),
[linked brush](https://altair-viz.github.io/gallery/scatter_linked_brush.html)).

`PlotView` is the reactive boundary for a changing source. It owns one
`LocalizedExecution` dependency scope, so a host can separate source
mutation from plot compilation: `request_data()` or `request_spec()` snapshots
the new source and marks only that plot scope dirty; `rebuild_if_dirty()`
consumes the dirty token and recompiles the retained plot. This is the same
explicit invalidate/consume contract used by `TypedSubtreeExecutor`, adapted
to a scene-producing child. `replace_data()` and `replace_spec()` remain
eager compatibility methods: they invalidate and consume immediately without
retaining a pending snapshot. `reset_view()` and
`clear_hover()` expose the small host controls used by the demo toolbar:

```mojo
var view = PlotView(spec, source, bounds)
var previous_version = source.version
_ = source.append(next_x, next_y)
if source.version != previous_version:
    _ = view.request_data(source)
    _ = view.rebuild_if_dirty()
```

`PlotView` also implements the Moxi `Component` contract. Mounting it through
`App` or `TypedSubtreeExecutor[PlotView]` routes interaction changes through
Moxi's normal `StateScope` invalidation path without rebuilding the stable
one-canvas view for retained scene changes. The direct `dispatch()` API remains
available for headless replay and hosts that already own their own event loop;
it is the imperative escape hatch, not a second reactive model.

`reactive_dirty()` and `reactive_work_counters()` let hosts and tests observe
whether a plot is pending and how much localized invalidation work occurred.
The interactive showcase queues its streaming sample during event handling
and consumes the token at the scene boundary, keeping the source snapshot and
scene rebuild ownership explicit.

The standalone `plot-gallery` command replays the same hover, click, zoom,
brush, and linked-selection events before patching a source field, so these
behaviors remain deterministic and testable without a window.

Facet scale resolution is independently configurable for x and y. Shared
scales are the default; `PlotSpec.set_shared_scales(False, True)` gives each
facet panel its own x domain while retaining a shared y domain.

## Rendering and performance

The software renderer is the deterministic oracle. The macOS Metal backend
handles rectangles, rounded rectangles, lines, interpolated linear gradients,
nested clips, transforms, layer opacity, fast-path printable ASCII glyphs,
CoreText-rasterized Unicode text, registered file-backed images, quadratic and
  cubic (`Q/C/S/T`) curve flattening, elliptical arc flattening, concave
  polygon tessellation, and bounded even-odd compound/self-intersecting fill.
  It
reuses a shared vertex buffer and grows it when a frame exceeds the initial capacity;
`vertex_count()`, `buffer_capacity()`, `buffer_reallocation_count()`,
`draw_submission_count()`, `rendered_text_glyph_count()`,
`rendered_text_texture_count()`, `rendered_text_texture_cache_hit_count()`,
`rendered_text_texture_raster_count()`,
`rendered_image_count()`, `rendered_path_count()`, and
`fallback_command_count()`, `frame_time_ms()`, `cpu_encode_time_ms()`,
`cpu_wait_time_ms()`, `gpu_time_ms()`, and `gpu_timing_available()` make the
path observable. Malformed/overlarge path commands and unregistered image
resources remain explicit fallbacks. Compound paths use an explicit even-odd
fill rule so Metal and SVG exports agree.

Run the focused workloads with:

```sh
pixi run plot-gallery
pixi run plot-analytics-benchmark
pixi run plot-interaction-benchmark
pixi run plot-metal-benchmark
pixi run metal-benchmark
MOXI_BENCHMARK_RUNS=1 pixi run benchmark
```

The analytics benchmark covers repeated histogram, box, heatmap, and
regression scene generation plus linked selection. The Metal benchmark also
forces one bounded vertex-buffer growth step. Wall-clock values are host
measurements; deterministic command counts, vertices, checksums, and selected
keys are the portable regression signals.

### Dense mark packets

The ordinary `Scene` path is the correctness, export, and fallback contract.
For dense line/scatter/bar/rect marks, `Plot.build_render_packet()` and
`PlotView.build_render_packet()` expose a compact screen-space packet with flat
ten-`Float32` wire records and ordered contiguous batches. The source table,
row keys, and accessibility model are not reduced.

Static plot composition can use the packet explicitly:

```mojo
var packet = plot.build_render_packet()
var chrome = plot.build_scene(False)
software.render_scene(chrome)
software.draw_plot_packet(packet)
```

`moxi_plot.plot_render_bridge.render_plot(renderer, plot)` and
`render_plot_view(renderer, view)` perform this composition for a complete
frame against either `MacOSMetalRenderer` or `SoftwareSceneRenderer`; the
bridge module calls only each renderer's public scene-drawing methods, so
`moxi.metal` and `moxi.software` stay free of plot-model imports. The Metal path expands line records into quads in one
instanced draw and expands marker/bar/rect records into rounded or square
instances in another. Per-mark color, opacity, width, and size remain in the
packet, so a plot does not need one native call per point. A packet retains
batch order across line and instance groups; renderers must not reorder it
across clip or compositing boundaries.

The packet reducer is viewport-aware: lines use up to four extrema-preserving
representatives per horizontal pixel by default, while scatter uses a
deterministic screen-space cell representative. Explicit line/scatter limits
remain available for application budgets. Reduction affects only visual
geometry; hit testing, tooltips, stable selections, accessibility, and CSV
fallback continue to use source rows.

Interactive runtimes retain a fixed screen-space grid around the plot. Hover
queries inspect only cells intersecting the pointer tolerance, and brush/lasso
operations first query their bounding rectangle before applying exact geometry
tests. The grid is invalidated by the monotonic `Plot.revision` and rebuilt
only after data, scales, visibility, bounds, or viewport changes. Selection
keys retain deterministic insertion order for linking and serialization, while
membership uses an internal open-addressed index.

`PlotRuntime.build_render_packet()` caches dense mark geometry by plot revision
and adds transient hover/selection overlays to a cloned packet. Tooltip text is
returned by `build_overlay_scene()` so a hover does not invalidate the dense
packet or force the full mark Scene fallback. Hosts that use
`render_plot_view()` draw chrome, packet marks, and this small overlay in that
order. Filled area/band marks, text marks, and active lasso paths still use the
full Scene fallback.

The million-row stress case uses the same packet builder after its source table
is fitted to the viewport. Its geometry remains bounded by occupied screen
cells rather than by source-row count; `pixi run plot-stress-benchmark` reports
both source/emitted representatives and packet bytes.

`fallback_required` is a deliberate correctness guard. Filled area/band marks,
text marks, and active lasso states remain on the full Scene path until their
packet representations exist. Software packet rendering is the
deterministic visual oracle for the Metal packet path.

### Dataviz catalog lane

The inventoried `dataviz_mojo` marks are available through the same versioned
PlotSpec boundary instead of a second fluent plot object. Python callers can
use `PlotSpec.add_catalog_mark(mark, label, x_field, y_field, ...)`; `x2_field`
and `y2_field` carry interval or extent data, while `size_field`,
`color_field`, and `text_field` are ordinary channel bindings. Mojo callers
use the corresponding `PLOT_*` constants with `PlotSpec.add_catalog_mark`.

The catalog lane is row-oriented and static, with a small row-native geometry
promotion already in place. Grouped/stacked bars, waterfalls, candlesticks,
spans, polar/radial sectors, calendar cells, graph-like edges, and sized points
emit deterministic geometry in Python; the matching interval and edge families
use native Scene primitives in Mojo. Every canonical mark name still has
validation, exports, row-anchor hit testing, accessibility/tabular identity,
and a shared parity/benchmark fixture. To use specialized geometry, opt into
layout version 1 for a supported mark. The [capability table](capability-waves.md)
links each family to its input contract, interaction behavior, and reference checks.

## Target matrix

`IOSBackend`, `AndroidBackend`, and `WebBackend` share lifecycle, resize,
scale-factor, and event-envelope rules. They normalize touch/pointer,
keyboard, text/IME, and resize notifications and expose deterministic
software fallback checksums. `WebBackend.svg_frame()` provides a browser-
compatible output path today. Native host shims live in `native/hosts/`; the
iOS simulator app, Android API-35 APK, and browser Canvas demo are built by
`pixi run ios-build`, `pixi run android-build`, and
`native/web/host_demo.html` respectively, all covered by
  `pixi run host-check`. Web ARIA, iOS virtual UIKit accessibility elements,
  and Android virtual accessibility nodes are implemented in the host shims;
  Mojo target runtime integration and device/browser CI remain
  capability-gated.

See [API.md](API.md) for the complete inventory and
[performance.md](performance.md) for benchmark policy and budgets.
