# Moxi API inventory: 0.5 baseline and post-0.5 slices

The generated export inventory is mechanically checked against
[`api-surface.tsv`](api-surface.tsv). A removed root export must first appear in
[`api-compatibility.tsv`](api-compatibility.tsv) as a `deprecated`, `moved`, or
`removed` entry with its introduction and removal release; deprecated/moved
names remain exported until the removal release is intentionally recorded.
Public trait method sets are inventoried separately in
[`trait-surface.tsv`](trait-surface.tsv), because a trait method is a promise to
every implementer and is invisible to the export-name surface. Adding or
removing one — including a method with a default body — requires a reviewed
regeneration.

Run `pixi run api-status-check -- --write` after an intentional public-surface
change, review the generated/manifest diffs, and commit the compatibility
decision with the API change. This is a compatibility guard, not a promise that
host-adapter or experimental lanes are stable.

This is the short, navigable inventory of the public package surface. The
source files and Mojo compiler remain the normative API definition; the
release gate also emits `dist/moxi-api.json` with compiler-generated API
metadata.

## Recommended authoring API

For new application code, start with the supported [`moxi.authoring`](authoring/README.md)
API. `Screen` and `Pane` models use ordinary Mojo fields and methods; `render`
is a pure control declaration; `Keyed` and stable keys preserve logical child
identity across reorder; and typed child/context routing delivers actions to the
current owner. `HandlerHost` connects the model to `App`, while `update_model`,
`reset`, and `reset_headless` cover synchronous external changes and new root
lifetimes. The [`Component`/`App`](#application-lifecycle) surface below remains
supported for lower-level view-tree and lifecycle control. See the [authoring API
status](authoring/api-status.md) and [application guide](authoring/application-guide.md)
for the focused surface and host/backend boundaries.

## Application lifecycle

The following inventory covers the supported lower-level `Component`/`App`
surface.

| API | Purpose |
| --- | --- |
| `Component` | Value-based `build(bounds)` and `update(event, view)` contract. |
| `ComponentSlot[Child]` | Typed child ownership, namespaced ids, and local event routing. |
| `KeyedSubtreeDescriptor` | Stable child key, parent slot, execution scope, and private id namespace. |
| `App[ComponentType]` | Mount, dispatch, resize, tick, paint, render, and clipboard-aware loops. |
| `RequestScheduler` / `RequestScopeHandle` / `RequestHandle` | Keyed, generation-tagged request ownership with explicit scope cancellation. |
| `WindowBackend` / `WindowConfig` | Authoritative host lifecycle, normalized events, metrics and deadline waits. |
| `FramePacket` / `FrameHost` / `FrameRenderer` | Portable paint/scene/semantic publication; the host owns presentation. |
| `HostCapabilities` / `RendererCapabilities` | Separate implementation capability records; acceptance evidence remains in the support matrix. |
| `WindowManager` / `WindowId` | Bounded portable multi-window ownership model. |
| `Renderer` / `PaintCommands` | Backend-neutral complete-frame and optional incremental paint boundary. |
| `TestWindow` / `TestRenderer` | Deterministic headless integration adapters. |
| `moxi_demo.LiveScriptState` | Ordinary component shell for a development-reloadable canvas module. |

`TypedSubtreeExecutor[ComponentType]` is the localized lifecycle for a
component-owned surface. It retains one typed component/view/runtime, maps a
single `StateScope` dependency, and rebuilds only after a matching
invalidation. `ExecutionWorkCounters` reports invalidations, dependency
visits, dirty tokens consumed, component builds, reconciled nodes, paint
commands, keyed insertions/removals/moves, parent composition, explicit root
fallbacks, and a stable aggregate work value. `KeyedSubtreeExecutor[Child]`
retains multiple typed children by `KeyedSubtreeDescriptor.key`; child
invalidation rebuilds only the matching child, while `reorder()` preserves
the retained child state and `build_parent()` composes the cached child views.
`LocalizedExecution` remains the lower-level topology/counter primitive when
an application owns the lifecycle itself. Components that opt into the
localized hooks (`supports_localized_execution()`, `localized_view()`, and
`localized_dispatch()`) are dispatched through that keyed lane by `App`; the
parent is recomposed around the updated child and
`ExecutionWorkCounters.root_fallbacks` stays at zero for child-local updates.
If localized dispatch leaves the event unhandled, `App` calls
`Component.update_retained(event, view)`. Returning `True` repaints retained
output without rebuilding. Otherwise `update(event, view)` can request a
root rebuild by returning `True`.

Set `Component.history_options` to opt into undo and redo for `component.model`.
With `HistoryMode.TREE`, `app.redo_branches()` lists alternate futures and
`app.redo(index)` selects one. Independently, `App.run_session()` restores the
model from a matching `SessionFile` before the first build, starts with fresh
history and saves after a successful run. A restore or run failure leaves
the file unchanged. See [Save a model and undo its edits](authoring/application-guide.md#save-a-model-and-undo-its-edits).

`App.run()` and `run_with_clipboard()` advance tasks and requests from monotonic
elapsed time and wait until input or the next deadline. Components needing
periodic animation call `app.request_animation_frames()`; disable it when the
animation ends. `App.tick(delta)` remains the explicit deterministic tick API.
An idle native host does not repaint, and accessibility-only invalidation does
not begin or finish paint. Existing renderer consumers explicitly finish paint
with `end_frame()`; publishing accessibility alone no longer finishes it.
See the [host/frame decision](architecture/adr-005-host-frame-contract.md) for
the portable packet and native resource boundaries.

`NativeWindow.run()` is a lifecycle-only runner: it drains and discards normalized
input before waiting, and stops without another wait after close. Use `App.run()`
or an explicit event loop to dispatch input to application state.

`App.schedule_request(key, label, delay, payload)` is the small async seam for
component-owned work. A key identifies one logical request (for example, a
search query or resource slot); replacing that key cancels the old pending
task, increments its generation, and marks any late result as stale through
`RequestHandle`/`RequestResult`. `App.tick()` delivers request completions
through the ordinary `Event` path, with `request_key` and
`request_generation` on the event; stale generations are rejected before that
dispatch. The core still does not create threads or
perform I/O: a host adapter owns transport and may use the same identity
contract; `App.complete_request()` injects an adapter-owned completion into
the same queue. `App.create_request_scope()` and
`schedule_scoped_request()` group requests under an explicit mounted-surface
lifetime; `cancel_request_scope()` closes that scope, invalidates its queued
work, and prevents detached completions from reaching the component. Adapter
completion statuses include success, failure, cancellation, and timeout; the
core does not decide when a real transport has exceeded its deadline.
For keyed retained children, `RequestScheduler.mount_scope()` and
`unmount_scope()` provide the lifecycle bridge: `KeyedSubtreeExecutor` exposes
`insert_scoped()` / `remove_scoped()` so the same key that mounts a child also
closes its request lifetime. The bridge is explicit at the keyed host boundary
and does not add lifecycle callbacks to `Component`.

The effect policy is equally narrow: `build()` and view helpers are pure
projections, `update()` consumes events and changes state, and an adapter or
application command submits work through `App.schedule_request()`. Transport
callbacks acknowledge completion with `App.complete_request()`; they do not
call a component or mutate a view directly. See
[`tests/request_adapter.mojo`](../tests/request_adapter.mojo) for the
network-like contract test, including cancellation, timeout, and late-result
rejection.

For the supported authoring workflow, start with the [authoring guide](authoring/README.md)
and run [the authoring examples](../examples/authoring/README.md) with
`python3 examples/authoring/run.py`. For lower-level `Component` examples,
start with [examples/hello_component.mojo](../examples/hello_component.mojo),
then use [examples/form.mojo](../examples/form.mojo) for event routing and text
editing.

`DemoEntry`, `DemoCatalog`, and `DemoBrowserState` provide the searchable
wxPython-style example browser. The catalog exposes real source paths, Pixi
tasks, page kinds, and source excerpts; `DemoBrowserState` mounts the
catalog pages through typed `ComponentSlot`s. Scene and plot pages mount a
real canvas node and the host renders their `Scene` in the same window. The
opt-in editable page rebuilds an exported `moxi_live_frame` module in place;
see the [draft, Run, and Revert workflow](demo-browser.md#editable-scene-source).
Standalone Pixi tasks remain separate companion entrypoints. The core `App`
remains process-neutral.

## Focused import paths

The core root exports reusable UI and host APIs. Focused imports include `moxi.authoring` for supported
ordinary-model authoring, `moxi_plot.plot_api` for provisional plot
data/spec/runtime types, `moxi.host_api` for portable and macOS host adapters,
and `moxi.experimental_api` for capability, text-engine, and Metal
integrations. Source consumers of the line-fractal demo import `moxi_fractal`.
Import the sample screens, control IDs and canonical scenarios from
`moxi_demo`. This includes `CounterState`, `CounterView`, `CounterRuntime`,
`FormState`, `LiveScriptState`, `InteractionShowcaseState` and `ThemeShowcaseState`. The general
`Runtime`, collection and theme primitives remain in `moxi`. See the
[migration manifest](api-compatibility.tsv) for individual exports. Direct
imports of `moxi.scenarios` and `moxi_plot.fixtures` now use
`moxi_demo.scenarios` and `moxi_demo.plot_fixtures` respectively.
The demo package also exports `make_plot_scenario` and `make_plot_data_fixture`.
Direct source imports of `layout_workbench`, `layout_workbench_replay`, and
`lifecycle_workbench` now use the `moxi_demo` prefix. Import
`make_counter_column` from `moxi_demo.counter_view`. The reusable numeric CSV model
is `moxi_plot.numeric_table.NumericTable`. The demo keeps the `WorkbenchData`
alias and supplies the sample dataset.

Instance-driven views can use `drain_events` from `moxi.event_loop`.
It pumps an `EventSource`, dispatches at most 64 events by default, and
calls `EventPresenter.publish` after each dispatch and once at the end of
a successful batch. The caller chooses the wait and retry policy.

Direct callers of `moxi.desktop.reset_input()` must now handle or propagate
errors. This operation requires the AppKit backend. Other backends report an
unsupported operation without linking the AppKit input-reset symbol.

Each package records its public modules and their support lanes in the
corresponding API inventory. Run `pixi run api-status-check` to validate them.
The authoring package has its own focused support
lane in [`authoring/api-lanes.tsv`](authoring/api-lanes.tsv).

## View and layout

`ColumnView` owns an ordered flat tree of `ViewNode` values. Use
`add_label*`, `add_button*`, `add_text_input*`, `add_checkbox*`,
`add_progress*`, `add_slider*`, `add_switch*`, `add_radio*`,
`add_image*`, `add_multiline_text*`, the catalog helpers (`add_combo_box*`,
`add_list*`, `add_table*`, `add_tree*`, `add_menu*`, `add_dialog*`,
`add_tabs*`, `add_canvas*`, `add_separator*`), `add_spacer*`,
`add_column*`, and `add_row*` to construct it.
Call `layout()` after construction. Use `set_action_id`, `set_enabled`, the
intrinsic/wrapping setters, accessibility setters, and clipping setters to
declare behavior. `ColumnRuntime` reconciles that declaration into retained
widgets by `(id, kind)`.

`add_stack*`, `add_grid*`, `add_split*`, and `add_portal*` provide the 0.5
container modes. The root and linear containers automatically become clipped
scroll viewports when content exceeds their allocated bounds; typed component
slots use the same policy. Portal and automatic overflow offsets are bounded
and persistent through `App` rebuilds. `ScrollState`, `VirtualListState`, and
`visible_range()` provide
portable range math; `VirtualRecycler` and `VirtualizedList[Builder]` add
stable-key overscan slots, recycling, measured variable heights,
prefix-offset lookup, anchor-preserving updates, clamped offsets, and
`ensure_visible()`. `CollectionSelection`, `CollectionColumn`, and
`TreeCollectionState` add stable-key focus/selection, column metadata, tree
disclosure, keyboard navigation, and reorder results. `ReorderInteraction`
adds a pointer-owned press threshold, cancellation, and stable-key drop
command around that collection mutation. `ScrollbarState` adds
renderer-independent thumb geometry and step/page movement for fixed or
variable content; overflowing roots and linear containers emit a static
track/thumb paint command that every renderer can consume. `App` handles
pointer-driven thumb dragging and track paging. `PopupLayerState` provides nested
combo/menu/context-menu/dialog
layers with placement, keyboard dismissal, stable action IDs, and explicit
focus restoration.

The layout constants are `ALIGN_*`, `JUSTIFY_*`, `COLUMN_AXIS`, and
`ROW_AXIS`. Geometry is represented by `Point`, `Size`, and `Rect`.
`measure_text` and `measure_text_wrapped` are deterministic estimates;
`TextLayoutRequest`, `TextLayoutResult`, `RichText`, and `TextSpan` make the
native-shaping/rich-text fallback explicit.
The shared `canonical_text_corpus()` drives portable/native conformance for
grapheme-safe editing, mixed bidi, fallback, and wrapping; see
[text-policy.md](text-policy.md) for the exact parity boundary.

## Events and editing

`Event` is the portable envelope for pointer/click, scroll, drag/drop, key,
text, IME composition, resize, frame-tick, task-result, touch, and
semantic-action events. The event payloads stay backend-neutral; native key
codes and toolkit handles do not cross the boundary.
`TextInputEvent` can carry a codepoint replacement range; a negative range means
replace the current selection. `TextInputState` provides Unicode-safe cursor,
selection, insertion, replacement, deletion, composition, and clipboard
operations.

## Semantics and platform support

`Semantics` and `AccessibilitySnapshot` expose stable roles, labels, values,
hints, bounds, parent ids, enabled/focused/selected state, explicit
checked/expanded state, optional numeric ranges, and action masks without a
native dependency. The macOS adapter publishes the complete catalog as an
AppKit accessibility tree and translates AX
press/pick/increment/decrement/expand/collapse actions back to the logical
event path. AppKit uses an `NSTextField` field editor for focused single-line
inputs and a scrolling `NSTextView` for focused multiline inputs. The
Web host maps snapshots to ARIA, while the iOS and Android host artifacts
expose virtual native accessibility nodes. See [accessibility.md](accessibility.md)
for the platform mapping and current fidelity limits.

`backend_capabilities(kind)` reports the shipped headless, AppKit, and Linux
retained presenter targets and explicit contracts for GPU, Windows, iOS,
Android, and Web. `LinuxWindow`, `LinuxRenderer`, and `LinuxCanvasPainter`
from `moxi.linux` provide a provisional GTK4/Cairo window for retained labels,
buttons, single-line editors, and canvases, with Pango paragraph measurement
and drawing. Mojo owns retained state and flow/grid layout. `LinuxClipboard`
uses the desktop clipboard with a bounded asynchronous read and a stable Unicode
snapshot. GTK accessibility proxies publish retained semantics through AT-SPI;
the external client checks hierarchy, roles, state, text, focus and activation.
Legacy widget parity remains pending. Capabilities describe implementation;
screen-reader acceptance is recorded separately.
`pixi run --locked linux-layout-check` compiles and checks the native slice; `pixi run --locked linux-layout-workbench` builds and opens
the demo. See [layout-workbench.md](layout-workbench.md) for dependencies,
validation evidence, and remaining manual checks.
`MacOSMetalRenderer` reports runtime readiness for the macOS GPU path, while
`MacOSMetalWindow` presents scenes through a CAMetalLayer. The
`MacOSMetalCanvasPainter` adapts the same Metal geometry path to a dense
component-owned canvas embedded in the regular AppKit host; it keeps the host
view responsible for input, controls, and accessibility. Its scene path
covers geometry, ASCII fast-path glyphs, CoreText Unicode text textures,
registered file-backed images, curve/arc-flattened paths, concave polygon
fills, and bounded even-odd compound/self-intersecting path fills; it also
exposes draw-submission, text-texture, text-cache hit and text-rasterization,
CPU encode/wait/frame timing, optional GPU timestamps, vertex-capacity,
reallocation, resize, per-resource, and fallback counters. `PlatformTarget`,
`SurfaceConfig`, `PlatformSurface`, `PlatformAdapter`, and `HostContract` share
lifecycle, resize, scale-factor, and native-host status rules across the named
mobile/browser targets. `IOSBackend`, `AndroidBackend`, and `WebBackend`
normalize host input and expose deterministic software fallbacks;
`WebBackend.svg_frame()` is the browser-compatible export path.

The [hosted application builds](../examples/mobile/README.md) compile a shared
Mojo entry point for UIKit, Mac Catalyst, Android ARM64 and browser Canvas.
Apps that implement document import, image staging or copy must now declare
`moxi.host_documents.HostedDocuments` alongside `moxi.app_host.HostedApp`.
Without that opt-in, the C entry points reject these operations even if
the app defines methods with matching names. The former `SvgReceiver`,
`DocumentTransfer.parse_svg` and `moxi_host_svg_parse` callback API is
retired. Use `DocumentTransfer.read` with a portable decoder, as shown in
[Ink’s SVG importer](../examples/vector_editor/svg_import.md).
The browser build retargets LLVM IR to Wasm64. These builds are independent
of the workspace package targets, `osx-arm64` and `linux-64`. The
[support matrix](support-matrix.md) distinguishes source builds, available
toolchains and device evidence. `pixi run headless-check` exercises the Linux
package and plotting imports. Public package availability still depends on
release-channel preflight and upload.

`MacOSWindow` and `LinuxWindow` expose
native queue depth, dropped-event, and draw-command-overflow counters for
adapter diagnostics.

## Scene rendering

`Scene`, `SceneCommand` and `SceneRenderer` describe drawing independently of
widget painting. `SoftwareSceneRenderer` provides deterministic headless pixels.
`CanvasSceneRenderer` uses `canvas_mojo` for rasterization and raw RGBA, PNG
and BMP export. Both support basic shapes, gradients, clipping, transforms
and opacity layers.

| Command | [Software](../src/moxi/software.mojo) | [Canvas](../src/moxi/canvas_renderer.mojo) |
| --- | --- | --- |
| Line | Strokes the segment | Strokes the segment |
| Typed path | Fills a single closed linear contour when stroke width is zero. Otherwise strokes the path, including quadratic and cubic segments. | Uses an even-odd fill and applies a visible stroke when specified. |
| Legacy string path | Fills the transformed bounds | Counts a fallback |
| Portable label | Draws fixed-width glyphs | Draws the same glyphs |
| Other text and images | Leaves pixels unchanged | Counts a fallback |

A [portable label](../src/moxi/label_font.mojo) uses Moxi Mono directly or
as the fallback for anchored text with an alphabetic baseline. Canvas reports
unsupported commands in `fallback_count` and malformed scene input through
`error_count()`, `error_code()`, and `error_message()` using the stable
`CANVAS_RENDER_*` codes; export I/O remains an ordinary Mojo `raises` boundary.
`canonical_canvas_scene_fixtures()` and `make_canvas_scene()` supply the
shared primitive, theme, and plot-overlap fixtures used by all three
portable renderers. `SoftwareSceneRenderer.ppm()` exports the exact RGB
surface as a dependency-free lossless
image for the checked-in corpus at
[`tests/goldens/manifest.json`](../tests/goldens/manifest.json); run
`pixi run visual-check` to compare it byte-for-byte.
`MacOSMetalRenderer` batches geometry through Metal and
`SvgSceneRenderer` serializes the same scene for browser-compatible SVG. Metal
uses embedded printable-ASCII geometry for its fast path and CoreText texture
rasterization for Unicode text; image files must be registered before use.
Quadratic/cubic curves, elliptical arcs, and concave simple polygons are
supported, and compound/self-intersecting paths use a bounded even-odd
scanline tessellator. Malformed or overlarge paths and unsupported resources
retain explicit fallback behavior. Complex fills can produce different pixels
in Metal and software.
`pixi run native-scene-parity` replays a compact scene through both renderers
and checks structural counters/fallbacks. `pixi run native-screenshot-check`
also captures the offscreen Metal texture and applies the checked-in
[`native-screenshot-policy.json`](../tests/native-screenshot-policy.json)
against the software oracle, writing a report to `dist/native-artifacts/`;
native pixels remain a masked/tolerance contract rather than an exact checksum
promise.

## Plotting

`PlotDataTable` is a versioned, stable-key columnar source. It supports
nullable `Float32`, `Float64`, `Int64`, Boolean, string, category, timestamp,
and duration fields, plus append/patch/replace/rollover updates, immutable
snapshots, zero-copy row views, deterministic filter/sort/sample/bin/rolling/
impute/stack/aggregate transforms, statistical histogram/density/ECDF/box/
heatmap/hexbin/regression recipes, `view_selection()` projections, and `csv()`
for non-visual output. Category fields use dictionary indices while preserving
their string labels.

`PlotSpec` is a versioned declarative grammar with explicit channel encodings
(`x`, `y`, `x2`, `y2`, color/fill/stroke, size, opacity, text, tooltip, key,
row, column, and facet), validation, JSON round-tripping, layer/horizontal/
vertical/facet composition, core marks (line, step, dot, scatter, bubble,
bar/column, area/band, rect, rule, tick, text, interval, error bar, histogram,
density, ECDF, box, heatmap/hexbin, and regression), scale metadata,
annotations, and declarative hover/brush/lasso/pan-zoom/selection/keyboard
tools. `plot_from_spec()` applies the serializable transform pipeline and
compiles named fields into `Plot`; facet scale resolution can be shared or
independent per axis.

`Plot` owns Cartesian layout, linear/log/symlog/power/square-root/temporal/
ordinal/band and metadata-preserving output scale kinds, axes, grid, legends,
categorical labels, facets, nearest-point hit testing, inverse mapping,
pan/zoom, per-row styles, and accessibility summary output. Line and scatter
LOD are opt-in through `set_line_point_limit()` and
`set_scatter_point_limit()`; source rows and stable keys remain available for
hit testing.

`PlotRuntime` adds pointer/touch pan, shift-drag interval brushing, option-drag
lasso selection, scroll zoom, hover/crosshair/tooltips, click and
multi-selection, keyboard focus and selection, zoom-to-selection, Escape
reset, and semantic selection state. `PlotSelection` stores stable row keys;
`PlotLink` explicitly propagates a selection between runtimes, so linked views
do not rely on hidden global state. `PlotView`/`PlotControl` compile a spec,
retain its source snapshot, expose a CSV data-table fallback, and integrate
runtime scene/accessibility methods. `PlotView` also owns a localized
`LocalizedExecution` scope: `request_data()`/`request_spec()` enqueue a
snapshot, `reactive_dirty()` exposes the pending token, and
`rebuild_if_dirty()` consumes it. `replace_data()`/`replace_spec()` preserve
the eager compatibility path without retaining an idle pending snapshot.
The software, Metal, and SVG scene paths consume the same plot output; native
Metal covers geometry, printable ASCII glyphs, CoreText Unicode textures,
registered images, curve/arc-flattened paths, and concave simple polygons, while
unsupported text/path/resource cases remain explicit fallbacks. The portable
shaper remains approximate by design;
`HarfBuzzTextShaper` is an optional host-linked OpenType adapter, while custom
fallback chains and full paragraph bidi remain host policy.

## Capability and agent boundary

`CapabilityBus` organizes API operations behind a shared invocation and policy
boundary. See [capability bus versus API](capability-bus-design.md#capability-bus-versus-api)
for the distinction and the limits of that boundary.

`CapabilityDescriptor` defines the fixed manifest entry, side-effect class,
approval policy, availability, concurrency, input schema, and permissions.
`CapabilityInvocation` carries the request id, caller, arguments, routing
metadata, and optional approval. `CapabilityBus.authorize()` enforces policy
and returns a lease for exclusive work; `complete()` releases that exact lease.
`invoke_handler()` runs a registered typed `CapabilityHandler`, records the
successful result in a bounded four-entry recent-history, and supports
idempotent replay. Plain `invoke()` is an executor-less guard and returns
`CAPABILITY_EXECUTOR_REQUIRED`.

The 0.5 schema check is a bounded JSON grammar plus object-argument check; it
is not a full JSON Schema validator. `manifest_json()` is intended for an
adapter that owns transport and execution. `ConversationContext` keeps
historical turns separate from a fresh state payload and can append structured
capability results.

See [the agent design note](capability-bus-design.md)
for the boundary and [examples/wx_style.mojo](../examples/wx_style.mojo) for
the complete visible approval flow.

## Source map

| Area | Source |
| --- | --- |
| Public exports | [`src/moxi/__init__.mojo`](../src/moxi/__init__.mojo) |
| Application authoring | [`src/moxi/authoring/__init__.mojo`](../src/moxi/authoring/__init__.mojo), [`docs/authoring/README.md`](authoring/README.md), [`examples/authoring/README.md`](../examples/authoring/README.md) |
| Views and layout | [`src/moxi/view_leaf.mojo`](../src/moxi/view_leaf.mojo), [`src/moxi/view_node.mojo`](../src/moxi/view_node.mojo), [`src/moxi/column_view.mojo`](../src/moxi/column_view.mojo), [`src/moxi_demo/counter_view.mojo`](../src/moxi_demo/counter_view.mojo), [`src/moxi/layout.mojo`](../src/moxi/layout.mojo) |
| Controls and editing | [`src/moxi/controls_basic.mojo`](../src/moxi/controls_basic.mojo), [`src/moxi/controls_text.mojo`](../src/moxi/controls_text.mojo), [`src/moxi/controls_collection.mojo`](../src/moxi/controls_collection.mojo), [`src/moxi/controls_state.mojo`](../src/moxi/controls_state.mojo), [`src/moxi/control_state.mojo`](../src/moxi/control_state.mojo) |
| Runtime and invalidation | [`src/moxi/widget.mojo`](../src/moxi/widget.mojo), [`src/moxi/column_runtime.mojo`](../src/moxi/column_runtime.mojo), [`src/moxi/legacy_runtime.mojo`](../src/moxi/legacy_runtime.mojo), [`src/moxi/invalidation.mojo`](../src/moxi/invalidation.mojo) |
| Scene and resources | [`src/moxi/scene.mojo`](../src/moxi/scene.mojo), [`src/moxi/software.mojo`](../src/moxi/software.mojo), [`src/moxi/resources.mojo`](../src/moxi/resources.mojo) |
| Collection interactions | [`src/moxi/collection_state.mojo`](../src/moxi/collection_state.mojo), [`src/moxi/reorder.mojo`](../src/moxi/reorder.mojo), [`src/moxi/scrollbar.mojo`](../src/moxi/scrollbar.mojo), [`src/moxi/popup.mojo`](../src/moxi/popup.mojo), [`src/moxi_demo/interaction_showcase.mojo`](../src/moxi_demo/interaction_showcase.mojo) |
| Live development host | [`src/moxi_demo/live_script.mojo`](../src/moxi_demo/live_script.mojo), [`src/moxi/macos.mojo`](../src/moxi/macos.mojo), [`native/macos_window.m`](../native/macos_window.m), [`tests/live_reload.mojo`](../tests/live_reload.mojo) |
| Plotting | [`docs/plotting.md`](plotting.md), [`src/moxi_plot/plotting.mojo`](../src/moxi_plot/plotting.mojo), [`src/moxi_plot/plot_marks.mojo`](../src/moxi_plot/plot_marks.mojo), [`src/moxi_plot/plot_point.mojo`](../src/moxi_plot/plot_point.mojo), [`src/moxi_plot/plot_series.mojo`](../src/moxi_plot/plot_series.mojo), [`src/moxi_plot/plot_data.mojo`](../src/moxi_plot/plot_data.mojo), [`src/moxi_plot/plot_spec.mojo`](../src/moxi_plot/plot_spec.mojo), [`src/moxi_plot/plot_spec_names.mojo`](../src/moxi_plot/plot_spec_names.mojo), [`src/moxi_plot/plot_spec_json.mojo`](../src/moxi_plot/plot_spec_json.mojo), [`src/moxi_plot/plot_spec_types.mojo`](../src/moxi_plot/plot_spec_types.mojo), [`src/moxi_plot/plot_runtime.mojo`](../src/moxi_plot/plot_runtime.mojo), [`src/moxi/plot_selection.mojo`](../src/moxi/plot_selection.mojo), [`src/moxi_plot/plot_link.mojo`](../src/moxi_plot/plot_link.mojo), [`src/moxi_plot/plot_view.mojo`](../src/moxi_plot/plot_view.mojo), [`src/moxi/plot_render.mojo`](../src/moxi/plot_render.mojo), [`src/moxi_plot/plot_render_bridge.mojo`](../src/moxi_plot/plot_render_bridge.mojo), [`src/moxi/svg.mojo`](../src/moxi/svg.mojo) |
| Performance | [`src/moxi/performance.mojo`](../src/moxi/performance.mojo), [`docs/performance.md`](performance.md), [`docs/benchmarking.md`](benchmarking.md), [`scripts/benchmark.sh`](../scripts/benchmark.sh), [`scripts/benchmark_compare.py`](../scripts/benchmark_compare.py), [`scripts/benchmark_policy_check.py`](../scripts/benchmark_policy_check.py), [`benchmarks/result-schema.json`](../benchmarks/result-schema.json), [`benchmarks/benchmark-policy.json`](../benchmarks/benchmark-policy.json), [`benchmarks/results/`](../benchmarks/results/) |
| Platform targets | [`src/moxi/platform.mojo`](../src/moxi/platform.mojo), [`src/moxi/platform_adapters.mojo`](../src/moxi/platform_adapters.mojo), [`src/moxi/targets.mojo`](../src/moxi/targets.mojo), [`src/moxi/host_contract.mojo`](../src/moxi/host_contract.mojo), [`native/hosts/`](../native/hosts/) |
| Text shaping | [`src/moxi/text_shaping.mojo`](../src/moxi/text_shaping.mojo), [`src/moxi/coretext.mojo`](../src/moxi/coretext.mojo), [`src/moxi/harfbuzz.mojo`](../src/moxi/harfbuzz.mojo), [`native/macos_text.m`](../native/macos_text.m), [`native/harfbuzz_text.cpp`](../native/harfbuzz_text.cpp), [`docs/text-policy.md`](text-policy.md) |
| Reactivity and tasks | [`src/moxi/reactivity.mojo`](../src/moxi/reactivity.mojo), [`src/moxi/tasks.mojo`](../src/moxi/tasks.mojo), [`src/moxi/execution.mojo`](../src/moxi/execution.mojo) |
| Capabilities and conversation | [`src/moxi/capability_types.mojo`](../src/moxi/capability_types.mojo), [`src/moxi/capability_bus.mojo`](../src/moxi/capability_bus.mojo), [`src/moxi/json.mojo`](../src/moxi/json.mojo), [`src/moxi/conversation.mojo`](../src/moxi/conversation.mojo) |
| Demo browser | [`docs/demo-browser.md`](demo-browser.md), [`src/moxi_demo/demo_browser.mojo`](../src/moxi_demo/demo_browser.mojo), [`src/moxi_demo/demo_style.mojo`](../src/moxi_demo/demo_style.mojo), [`src/moxi_demo/demo_entry.mojo`](../src/moxi_demo/demo_entry.mojo), [`examples/demo_browser.mojo`](../examples/demo_browser.mojo) |
| Native adapter | [`src/moxi/macos.mojo`](../src/moxi/macos.mojo), [`native/macos_window.m`](../native/macos_window.m) |
| Contract tests | [`tests/`](../tests/), [`tests/goldens/`](../tests/goldens/), [`scripts/scenario_check.sh`](../scripts/scenario_check.sh), [`scripts/visual_check.sh`](../scripts/visual_check.sh), [`scripts/browser_check.sh`](../scripts/browser_check.sh) |
