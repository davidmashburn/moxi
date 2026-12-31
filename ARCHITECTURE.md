# Moxi architecture: 0.5 baseline and post-0.5 slices

The [0.6.0 workspace](pixi.toml) builds on the 0.5 contracts described here.
See the [support matrix](docs/support-matrix.md) for package availability
and platform evidence. [SPEC.md](SPEC.md) records longer-term proposals.

## Application boundary

Applications exercise Moxi's cross-platform core. When a feature needs new
platform support, add a reusable capability to Moxi and implement its platform
details in shared backends. Keep the application portable, including its UI
declarations, commands and document policy. This applies to examples and demos
too. See the [repository rule](AGENTS.md).

For example, Ink declares shortcuts and requests document operations through
[app_host](src/moxi/app_host.mojo) and [host_documents](src/moxi/host_documents.mojo).
The [host adapter](native/hosts/portable_app.mojo) translates callbacks and
borrows native resources. Shared presenters handle key dispatch, system artwork,
file access and memory pressure. A [recording host](tests/mobile_app_abi.c)
exercises the same application without a platform UI.

Run `python3 scripts/check_app_boundary.py` for application changes. It checks
Mojo examples, demo and fractal sources, portable vector code, catalog lessons,
the math view, plot axis text, embedded native files and Apple artwork mapping.
It also rejects imports of sibling Moxi packages from core. Review indirect
dependencies and application policy in shared backends separately.

## Packages

The core package, [`moxi`](src/moxi/), owns views, layout, runtime, scene
rendering, events, controls and platform adapters. All nine sibling packages
import core. [Core builds without sibling sources](scripts/core_package_check.sh)
and uses the external `canvas_mojo` package for raster export.

| Source package | Responsibility | Moxi dependencies beyond core |
| --- | --- | --- |
| [`moxi_canvas`](src/moxi_canvas/) | Canvas interaction | None |
| [`moxi_plot`](src/moxi_plot/) | Plotting | None |
| [`moxi_math`](src/moxi_math/) | Math editing | None |
| [`moxi_mindmap`](src/moxi_mindmap/) | Mind mapping | `moxi_canvas` |
| [`moxi_spatial`](src/moxi_spatial/) | Spatial interaction | None |
| [`moxi_vector`](src/moxi_vector/) | Ink documents, geometry and pixel editing | None |
| [`moxi_fractal`](src/moxi_fractal/) | Line-fractal application | None |
| [`moxi_demo`](src/moxi_demo/) | Sample screens, scenarios, plot fixtures, Playground, walkthroughs and workbenches | `moxi_fractal`, `moxi_math`, `moxi_plot` |
| [`moxi_python`](src/moxi_python/) | Mojo runtime for the native Python host | `moxi_plot` |

`mojo run -I src` and `mojo build -I src` resolve these source packages.
`mojo precompile` and `mojo doc` take one package directory per invocation.
See the [build tasks](pixi.toml), [check script](scripts/check.sh), and
[support matrix](docs/support-matrix.md) for packaging and host availability.

## Core contract

For application code, start with a `Screen` model in
[`moxi.authoring`](docs/authoring/README.md). Its `render` method declares
controls from the model’s fields. `HandlerHost` implements `Component` and
connects the screen to the same `App` loop described below.

Moxi components are Mojo values. A component owns application state, builds a
lightweight declarative view, and handles events:

```mojo
trait Component(ImplicitlyCopyable):
    def build(self, bounds: Rect) -> ColumnView:
        ...

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return False
```

`build(bounds)` returns the current view description for the supplied root
rectangle. `update()` returns `True` when the component changed and its view
should be rebuilt. Components do not own native window or renderer handles.
`App.dispatch()` adds the hit-test or focus target and its stable action id to
the event before calling the component.

`moxi_demo.CounterState` is the reference implementation of this contract. The counter
example uses the same lifecycle as a user component:

```mojo
var app = App[CounterState](
    CounterState(),
    Rect(0.0, 0.0, 384.0, 184.0),
)

if app.dispatch(event):
    app.render(renderer)

if app.resize(bounds):
    app.render(renderer)
```

This is a static, value-based component contract. `ComponentSlot[Child]` adds
typed composition without a dynamic registry: a parent owns a child value,
embeds the child's flat view under a namespaced container, and routes events
back to the child's local ids. `ViewNode` action ids provide a small stable
dispatch vocabulary without requiring dynamic callbacks or registries.
`App` is the small lifecycle convenience layer and callers can still use
`ColumnRuntime` directly when they need manual control.

`CapabilityBus` is the explicit policy boundary for side-effectful work.
Descriptors form a fixed manifest, invocations carry caller/arguments/approval
metadata, and exclusive entries can be leased with `authorize()`/`complete()`.
`invoke()` is intentionally executor-less and returns
`CAPABILITY_EXECUTOR_REQUIRED`; registered typed handlers use
`invoke_handler()`, which records successful completion in a bounded recent
history for idempotent replay.
The bus also provides a bounded FIFO with observable overflow status and
`manifest_json()` for tool adapters. It authorizes but does not own transport,
LLM sessions, or application mutation; an application applies authorized work
through its own value state. `ConversationContext` keeps historical
role/content turns separate from a fresh active-state injection at each turn
boundary and can append structured capability results.

The event vocabulary is intentionally small: pointer, click, scroll, drag/drop,
key, text, IME composition, resize, frame-tick, task-result, touch, and
semantic-action events. Logical key constants and modifier flags are defined in
`event.mojo`; native key codes do not cross the backend boundary.

## Frame and event lifecycle

The ordinary root rebuild starts with the component's state and bounds.

```text
Component.build(bounds) → ColumnView.layout() → ColumnRuntime.reconcile()
                                                        │
                                                        ▼
                                          PaintCommands → Renderer

WindowBackend → Event → App.dispatch() → focus or hit test → component
                                                              │
                          rebuild if update() returns True ◄──┘
```

For a routed component event, [`App`](src/moxi/app_runtime.mojo) first tries
localized dispatch. If no child handles it, `update_retained()` can request
a repaint without rebuilding the view. Otherwise `update()` decides whether
to rebuild the root.

Components can opt into model history with `history_options`. Tree history
retains alternate redo branches. Independently, `App.run_session()` restores
the model before the first build and saves it after a successful run. Each
new application starts with fresh in-memory history. See
[Save a model and undo its edits](docs/authoring/application-guide.md#save-a-model-and-undo-its-edits).

[`scene_from_paint()`](src/moxi/paint.mojo) converts widget paint commands to
`Scene` for software, Metal or SVG output. It maps some controls to styled
text alone. The [retained workbench](docs/architecture/adr-005-host-frame-contract.md)
sends paint, a canvas scene, semantics and resource identities together in
a `FramePacket` to a `FrameRenderer`.

For capabilities, a component constructs an invocation from the same routed
event or from an agent adapter, sends it through `CapabilityBus`, then applies
the authorized mutation and rebuilds. This keeps policy and mutation
ownership separate while preserving one observable state path.

`App` owns component state, root bounds, and the current view. `ColumnRuntime`
owns retained widget data, the active declaration order, and
focused/hovered/pressed ids. The renderer owns platform handles. The core
package never stores an AppKit object.

## Views and layout

`ViewNode` is the lightweight leaf/slot descriptor. Its `kind` covers labels,
buttons, single-line and multiline text inputs, checkbox/switch/radio controls,
progress and sliders, images, combo boxes, lists, tables, trees, menus,
dialogs, tabs, canvases, separators, spacers, and nested containers. It carries
a stable, tree-unique id, optional stable action id, text, preferred
height/width, focusability, optional cursor and selection positions, clip
policy, enabled state, resource handle, control values, semantic metadata, and
the bounds assigned by layout. A child records its parent id, so nested trees
remain simple flat values suitable for Mojo package boundaries.

`ColumnView` stores an ordered `List[ViewNode]`. Its `ColumnLayout` applies one
uniform padding value on all sides and one spacing value between children. The
column gives every child the same content width and uses the caller-provided
preferred height. `set_row_layout()` switches the same lightweight container
to `RowLayout`, which gives fixed-width children their requested widths and
shares remaining width among flexible children. Main-axis start/center/end and
space-between distribution plus cross-axis start/center/end/stretch alignment
are available for both axes. A `SPACER_KIND` child reserves space without
producing a paint command. `add_column()` and `add_row()` create nested
containers; `add_column_to()` and `add_row_to()` allow a container to own
another container, while `add_to()` and the typed helpers attach leaf children.
`add_stack*`, `add_grid*`, `add_split*`, and `add_portal*` select z-stack,
fixed-column grid, split-pane, and explicitly clipped scrolling containers.
The root and all linear containers become clipped scroll viewports when their
content overflows, including typed component slots. Offsets are bounded and
persistent through `App` rebuilds. `layout()` must be called after adding
children; the older `layout_children()` spelling remains a compatibility
wrapper. `ScrollState`, `VirtualListState`, and
`visible_range()` provide portable scroll and fixed-extent range math.
`VirtualRecycler` adds stable-key slot ownership, overscan, release-before-
allocate recycling, measured item extents, cumulative offsets, binary-search
range lookup, clamped offsets, and `ensure_visible()`. `VirtualizedList` builds
only active slots through a typed item builder; `set_item_height_preserving_offset()`
keeps the current content anchor stable when an earlier item changes size.
Overflow produces a backend-neutral scrollbar command. The thumb takes its
color from the viewport's foreground and occupies five points of an
eight-point track. Clicking and dragging use the full track width.

Text measurement is deterministic and backend-neutral. `measure_text()` uses
the current style's font size and codepoint count to provide a stable
single-line estimate. `measure_text_wrapped()` adds explicit newline handling
and greedy codepoint wrapping for a caller-provided width. `ViewNode` exposes
`set_wrap()`/`set_wrap_text()` as an opt-in contract; when wrapping is enabled,
`intrinsic_size()` derives line count and height from the node's preferred
width, while preserving the existing control chrome.
`TextLayoutRequest`/`TextLayoutResult` make backend selection and fallback
explicit, and `RichText` stores styled spans as portable data. The
`PortableTextShaper` emits deterministic cluster-aware approximate runs with
fallback-face classes. `MacOSTextShaper` delegates to CoreText and retains
native glyph ids, source clusters, positions, advances, bidi direction, and
font fallback through the same `ShapedText` contract. The optional
`HarfBuzzTextShaper` uses an owned, ordered `FontCollection` and real OpenType
shaping/positioning through the same contract. Retained `HarfBuzzParagraph`
snapshots provide bounded cluster wrapping, selection/caret geometry and
revision-aware cache invalidation. CoreText keeps its own native fallback
ownership; [the text policy](docs/text-policy.md) defines the supported subset.
The headless rasterizer still does not invent glyph pixels.

`ViewNode` supports independent minimum and maximum width/height constraints.
Setting a conflicting bound deterministically normalizes the other bound so
`min <= max`; zero means unconstrained. `ColumnView.is_valid()` checks that
ids are non-negative and unique, parent ids name containers, and parent chains
do not cycle. `ColumnRuntime.reconcile()` refuses an invalid tree without
discarding the previously retained runtime and exposes the result through
`validation_failed()`.

`ColumnView` can carry one optional `Panel` and a root surface `Style`.
Controls resolve their defaults or semantic recipes against the closest
theme in the view tree. Component mounts preserve their own explicit themes.
Setting one local style property leaves the other properties themeable.
Passing a complete explicit style gives the node ownership of all its
properties. See [Styling a view tree](README.md#styling-a-view-tree).
The public descriptors cover the complete 0.5 catalog, and
`SelectionState`, `ComboBoxState`, `ListState`, `TableState`, `TreeState`,
`MenuState`, `DialogState`, `TabsState`, and `CanvasState` provide small
portable state machines for the stateful catalog controls. Buttons, toggles,
and catalog controls can be disabled; the runtime excludes disabled controls
from hit-testing and focus. Progress and slider values are clamped to `[0, 1]`
and exposed through semantic values.
Each node also carries backend-neutral `Semantics` (role, label, value, hint,
explicit checked/expanded state, optional scalar range, actions, bounds, and
parent id), exposed through `App.accessibility()` and the paint command stream.
The native adapter uses the same semantic state alongside fill, text color,
corner radius, and font size.

`ColumnView.hit_test()` checks laid-out focusable bounds and the root/ancestor
clip chain, returning the matching view id or `-1` when there is no target.
`ColumnRuntime` applies the same visibility rule and preserves the focused
id across reconciliation when that id remains focusable; otherwise it selects
the first focusable child. Tab traversal wraps in declaration order.
Arrow keys can move between the nearest enabled semantic control using laid-out
geometry; text editing keeps its left/right behavior when a text input owns
focus. The macOS renderer exposes the same tree through a native
`NSAccessibilityElement` hierarchy, including the catalog roles and semantic
press, increment/decrement, pick, expand/collapse actions.

The current layout intentionally does not include baseline/flex negotiation,
intrinsic window resize policies, dynamic component registries, or arbitrary
action callbacks. Portable rich-text painting remains a fallback contract
rather than a custom shaping engine. Rectangle clipping is opt-in at the root
or container level. A caller can rebuild the root with new bounds;
`App.resize()` supplies that relayout path for the native demo.

The repository-level demo browser in `src/moxi_demo/demo_browser.mojo` is a
catalog and typed workbench, not a dynamic component registry in the portable
core. It lives in the `moxi_demo` package alongside `showcase.mojo` and
`demo_walkthrough.mojo`, and imports `moxi`, `moxi_plot`, and `moxi_fractal`. It keeps
the example inventory searchable, mounts every catalog page through an
explicit `ComponentSlot`, and renders scene/plot output into a declared canvas
in the same window. The development-only `MacOSLiveScript` adapter watches an
explicit C-ABI module (`moxi_live_frame`) and swaps its scene without replacing
the host window; standalone Pixi tasks remain separate companion entrypoints.
This side effect remains outside the portable `App` contract.

## Retained runtime

`ColumnRuntime.reconcile()` matches the current `ViewNode` list against active
retained `(id, kind)` slots. Matching nodes are updated in place; new logical
nodes are created, removed slots are reclaimed for later identities, and a
separate active-index list preserves declaration order. `paint()` emits an
ordered `PaintCommands` stream. Each
`PaintCommand` contains a kind, stable id, backend slot, text, final bounds,
a backend-neutral `Style`, focus/hover/pressed/enabled state, cursor and
normalized text-selection bounds, optional transient IME composition text and
its marked selection, optional `wrap_text` and clip metadata, a stable action
id, plus `Semantics`. A frame begins with a surface command, may contain panel
commands, and then emits the complete catalog of leaf commands; container and
spacer nodes are layout only. Composition text is never folded into the
committed text value: an update replaces the marked span, and a commit arrives
as ordinary text input.

The runtime exposes the last reconciliation's created, reused, updated,
removed, and moved counts for deterministic contract tests. `LocalizedExecution`
now records state-scope dependencies, propagates parent invalidation, and
accounts for consumed component builds; `App` uses it for root lifecycle
accounting. A component can opt into [localized execution](docs/features.md#runtime-components-and-reconciliation)
to rebuild a typed or keyed subtree. Components that implement only `build()`
use the full-root path.

`PaintCommand` carries a transient
`changed` bit; `PaintCommands` reports changed/removed command counts and the
union of their bounds. When a retained command moves, the runtime includes both
its previous and current bounds in that union. `App.paint()` folds that region
into its pending `Invalidation`, and `App.render()` clears it after the frame
completes. A renderer can opt into incremental dispatch with
`supports_incremental()`;
Moxi clears removed regions and submits only changed commands. The default
remains complete-frame dispatch, and `MacOSRenderer` currently uses that
conservative path.

`Animation` provides scalar frame-stepped easing without owning a timer.
`FrameEvent` and `App.tick(delta_seconds)` let a component advance its own
animation state through the regular update path. `App.run()` and
`App.run_with_clipboard()` centralize the standard window pump, event dispatch,
and render loop. They advance tasks and requests using monotonic elapsed time,
wait for the earliest deadline, and paint only invalidated frames. Components
request animation ticks explicitly with `request_animation_frames()`.

Core retains `Runtime`, `Label` and `Button`. The counter-specific runtime
lives in `moxi_demo.counter_runtime`. New composed code should use
`Component`, `App`, `ColumnView`, and `ColumnRuntime`.

## Rendering and windowing

### What Moxi owns

| Responsibility | Owner |
| --- | --- |
| Control identity, state, and interaction | The Mojo runtime reconciles the view tree, hit-tests laid-out nodes, tracks focus and presses, and routes actions to components. |
| Layout and text | Moxi places controls and decides how to use measured text. Native paragraph measurement and painting use Core Text on macOS and Pango in the Linux workbench. Font metrics can therefore change geometry across hosts. |
| Painting | Moxi describes a frame with ordered paint commands and canvas geometry. The AppKit renderer paints catalog controls on a shared view. Metal can draw supported scene content. The software scene renderer can exercise drawing headlessly. |
| Desktop integration | The host owns the window, delivers native input, and connects text input, clipboard, and accessibility to the OS. The macOS host uses native editors for focused single-line and multiline inputs. The provisional Linux workbench uses GTK4 and Cairo and implements a subset of the macOS controls. |

For example, when a user presses a button, AppKit delivers a mouse event to
`MoxiCanvasView`. The host translates it into a Moxi event. The Mojo runtime
uses the control bounds to find the button and updates its pressed state. The
renderer then paints the button on the shared canvas. A change to button hit
testing belongs in the runtime. A change to which events reach Moxi when a
drag crosses a window edge belongs in the host. [Mojo runtime](src/moxi/app_runtime.mojo) · [AppKit host](native/macos_window.m) · [Linux host](native/linux_window.c)

| Toolkit | Closest Moxi counterpart |
| --- | --- |
| Xilem / Masonry | Xilem's declarative views correspond to Moxi's authoring layer. Masonry's retained widgets, event routing, and layout correspond to Moxi's runtime. This is the closest comparison for someone implementing a new control. [Xilem architecture](https://github.com/linebender/xilem/blob/main/ARCHITECTURE.md) |
| FLTK | A custom FLTK widget implements `handle()` for events and `draw()` for appearance. Moxi gives control authors similar ownership of interaction and appearance, with drawing expressed as commands that a renderer consumes. [FLTK widget subclassing](https://www.fltk.org/doc-1.4/subclassing.html) |
| GTK4 | GTK measures and allocates widgets, then snapshots them into render nodes for GSK. Moxi has its own layout tree and paint stream. On Linux, GTK also serves as Moxi's desktop host while Mojo lays out the controls inside the window. [GTK drawing model](https://docs.gtk.org/gtk4/drawing-model.html) |

### Renderer and host contracts

`Renderer` has these relevant operations:

- `begin_frame()` clears the backend's previous command slots.
- `update_accessibility(snapshot)` publishes the current semantic tree to an
  optional platform accessibility bridge.
- `supports_incremental()` opts a retained-surface backend into changed-command
  dispatch; `clear_region()` clears stale removed-command bounds.
- `draw()` dispatches surface, panel, and every public catalog leaf command.
- The draw methods translate backend-neutral geometry and style.
- `end_frame()` completes a painted legacy frame; accessibility publication alone
  does not present it.

The canonical retained workbench uses `FramePacket` and `NativeFrameRenderer`.
Its packet contains metrics, ordered paint commands, a canvas scene, semantics
and paragraph identities, without native handles. `WindowBackend` owns native
lifecycle, waiting, accessibility publication and presentation. The renderer
pins exact measured paragraphs and rejects invalid resource leases before paint.
[ADR-005](docs/architecture/adr-005-host-frame-contract.md) records this contract
and its single-window, producer-scoped resource limits.

`MacOSRenderer` sends commands across the narrow Objective-C C ABI. The AppKit
shim starts each window with 1,024 slots per leaf kind and grows the tables
on demand to 4,096. Ordered paint and custom primitives have separate limits.
A mounted component may occupy several slots.
`MacOSWindow.command_overflow_count()` reports rejected commands. See
[AppKit table storage](docs/canvas-table-storage-evidence.md).

`MacOSWindow` owns the resizable window lifecycle, reports its current content
size, and translates pointer down/move/up, key, committed text, marked-text
composition, and resize input into logical `Event` values. Its native FIFO holds
64 pending events and exposes `event_queue_depth()` and
`dropped_event_count()` for backpressure diagnostics. AppKit replacement ranges
for committed text cross the event boundary as codepoint offsets. Buttons and
checkboxes expose hover, pressed, enabled, and focus state.

AppKit uses an `NSTextField` field editor for focused single-line inputs.
Focused wrapped inputs use a [native multiline editor](native/macos_source_editor.inc)
built from an `NSTextView` inside an `NSScrollView`. AppKit handles selection,
editing and composition while Moxi owns the model. The canvas draws unfocused
inputs and clips commands to their declared clip rectangles. When the canvas
itself handles text input, its `NSTextInputClient` methods queue composition,
commits, cancellation and command selectors. It reports the requested
character rectangle to AppKit for IME candidate placement. Portable clipboard
commands can use `MacOSClipboard` for the system pasteboard or
`MemoryClipboard` in tests.

After each rendered frame, `MacOSRenderer` publishes the semantic snapshot as an owned
`NSAccessibilityElement` hierarchy rooted at the canvas, including container
ancestry, visible/selected child collections, and screen-space frames. Catalog `AXPress`, `AXIncrement`,
`AXDecrement`, `AXPick`, `AXExpand`, and `AXCollapse` actions are routed back
through the normal event queue where the role exposes them. Existing semantic
values and boolean/range state are compared by stable Moxi id and post native
value-change, selected-child, and focused-element notifications when they
change. The runtime's structural identity diff is backend-neutral; the native
renderer still repaints the complete command stream under the current renderer
contract.

`LinuxWindow` and `LinuxRenderer` expose a provisional GTK4/Cairo retained
presenter through the shared Mojo `NativeWindow` transport. It presents labels,
buttons, single-line editors and custom canvas leaves; retained Pango paragraphs
supply the same payload for text measurement and paint. Mojo owns retained state,
flow/grid layout, hit testing and editor state, while Kiwi remains the constraint
solver. GTK supplies window/input-method services and both scroll axes. The
Ubuntu x86-64 VM runs the compiled workbench, with native contracts and synthetic
X11 interaction evidence in [docs/vm-validation.md](docs/vm-validation.md).
GTK accessibility proxies expose the retained semantic hierarchy, text and
actions through AT-SPI. `LinuxClipboard` exchanges Unicode text with the desktop;
its one-second read deadline preserves queued input within a finite overflow
contract. External AT-SPI/clipboard checks run separately from headless contracts.
Legacy widget parity, rich text, GPU acceleration and incremental rendering remain
unavailable. A [headless Wayland replay](experiments/wayland-host/README.md)
exercises keyboard input, modal focus recovery and resize in Sway. Physical
input and Wayland accessibility remain unverified.

`Scene` and `SceneRenderer` are a richer shape/resource boundary separate from
the widget paint stream. `SceneRecorder` preserves commands for tests, and
`SoftwareSceneRenderer` provides deterministic headless pixels for basic
rectangles, gradients, lines, typed path strokes, closed linear polygon fills,
portable labels, clipping, opacity layers and affine transforms. Legacy string
paths use their bounds. See the [raster support table](docs/API.md#scene-rendering)
for the differences between the software and Canvas backends.

`MacOSMetalRenderer` batches supported
rectangles, rounded rectangles, gradients, and lines into reusable/growing
per-frame buffers and ordered draw submissions; `MacOSMetalWindow` presents the
same scene through an AppKit `CAMetalLayer`, including drawable-size/scale
handling. `MacOSMetalCanvasPainter` embeds a Metal layer over the canvas region
of the regular AppKit host, leaving controls, input, and accessibility on the
host view while routing dense canvas geometry to Metal. Its uniform line-segment
batch uploads endpoints once and expands them to quads in the GPU vertex
shader; visible canvas frames use a three-slot asynchronous buffer ring.
Metal renders printable ASCII glyph geometry, CoreText-rasterized
Unicode texture text, registered file-backed image textures, flattened
quadratic/cubic/elliptical-arc paths, concave simple polygons, and bounded
even-odd compound/self-intersecting fills. A bounded text-texture cache reports
hits and rasterizations separately; malformed/overlarge paths and unregistered
images remain explicit fallbacks. Complex path fills can differ from software.

`Plot`, `PlotDataTable`, `PlotSpec`, and `PlotRuntime` form the first
application library on the scene contract; they live in the sibling
`moxi_plot` package, which depends on `moxi` and is never imported back by
it. A plot owns data-space series and linear scales, emits axes/grid/legend/
core and statistical mark geometry, supports inverse mapping, pan/zoom,
nearest-point hit testing, independent facet scales, stable-key lasso/linked
selection semantics, and extrema-preserving line LOD. `PlotRenderPacket`
(defined in `moxi.plot_render`, alongside the renderers it feeds) is the
optional dense-mark seam: it keeps source rows in the plot model while
exporting ordered flat screen-space line/instance buffers. The software
renderer consumes the packet for parity, and Metal expands its records with
instanced line/quad shaders; both compositions are free functions in
`moxi_plot.plot_render_bridge` rather than renderer methods, so `moxi.metal`
and `moxi.software` stay free of plot-model imports. Unsupported marks retain
the complete `Scene` fallback. `SvgSceneRenderer` serializes the same scene
for browser-compatible SVG and escapes arbitrary text labels.

`BackendCapabilities` is the runtime capability matrix for a renderer. The
shipped `MacOSRenderer` reports native windowing, AppKit shaping/bidi,
accessibility, and rectangle clipping; `MacOSMetalRenderer` reports readiness
only after its device/pipeline is initialized; `TestRenderer` inherits the
deterministic headless profile and opts into incremental dispatch. The Linux
profile reports the retained presenter's native windowing, Pango shaping/bidi,
clipping, input-method support and AT-SPI implementation. `HostCapabilities` and
`RendererCapabilities` separate host services from pixel capabilities; neither
certifies manual acceptance or dependency availability. Generic GPU
and Windows descriptors remain explicit contracts so callers can gate features
without probing platform internals.

`PlatformTarget`, `SurfaceConfig`, `PlatformSurface`, `PlatformAdapter`, and
`HostContract` define the common lifecycle/scale contract for macOS-style
hosts, iOS, Android, and Web. Named iOS/Android/Web adapters normalize host
input and provide deterministic software fallbacks (plus SVG frame export on
Web). The package-side `HostContract` reports native support as unavailable
for these three targets. Source builds link the platform SDKs separately.

The [hosted applications](examples/mobile/README.md) share a
[Mojo entry point](native/hosts/portable_app.mojo) that connects the selected
application to its presenter. The C ABI carries drawing commands, controls,
input and elapsed frame time. The application owns layout and interaction.
Apple builds target the iOS simulator, iOS devices or Mac Catalyst. Android
links the Mojo object into an ARM64 shared library. The browser build
retargets Mojo-generated LLVM IR to Wasm64 and uses a Canvas host.
The standalone Android and browser host demos and the
[DOM widget host](docs/moxi-on-the-web.md) exercise separate paths.

`TestRenderer` records a frame without a platform window. `TestWindow` queues
backend-neutral events and exposes the same window lifecycle shape, allowing
component and event-loop tests to run deterministically in headless builds.
`WindowManager` provides the corresponding bounded portable ownership model
for multiple window IDs. On macOS, `MacOSWindowInstance` owns a native window.
The [two-window lifecycle workbench](docs/native-window-lifecycle.md)
demonstrates independent state, input routing, and close/reopen behavior.

The portable package resolves macOS on Apple Silicon and Linux x86-64. The
AppKit demo catalog and provisional GTK retained workbench are source-level
native hosts. The iOS, Android, and web hosts have separate guides. The
in-process capability bus authorizes operations and manages leases.
The [capability design note](docs/capability-bus-design.md) describes how an
external agent bridge could add transport, serialization, and session orchestration.

## Performance contract

`PerformanceCounters` records deterministic per-frame reconcile, layout, paint,
scene, and rasterized-pixel work. `PerformanceReport` combines those counters
with host-supplied elapsed time and checks the 60 Hz (16.67 ms) or 120 Hz
(8.33 ms) frame budget. `scripts/benchmark.sh` repeats the retained pipeline,
interactive fractal canvas, portable/statistical plot, dense plot generation,
packetized Metal plot composition, and synchronized offscreen Metal cases;
`MOXI_BENCHMARK_RUNS=1` is the quick path and the default is three runs.

The retained runtime's open-addressed identity index and the recycler's
release-before-allocate behavior are measured hot-path improvements. The Metal
bridge reports CPU-side vertex counts, draw submissions, text texture/cache
work, buffer growth, and a deterministic offscreen checksum. Visible
CAMetalLayer canvas frames submit asynchronously and only wait when the
three-slot ring is exhausted; the offscreen renderer and checksum path remain
synchronized. Both report CPU encode/wait/frame durations and Metal GPU
start/end timestamps when the driver exposes them. The fractal benchmark
additionally separates endpoint upload from GPU line expansion and synchronized
completion. See
[docs/performance.md](docs/performance.md) for workload definitions and
interpretation.

## Validation surface

The shared counter scenario is exercised by:

- `tests/component.mojo` — component trait, rebuild, resize, and command flow
- `tests/layout.mojo` — exact layout, command order, and hit-testing
- `tests/counter.mojo` — state updates through the component API
- `tests/form.mojo` — text editing, cursor movement, IME composition, focus,
  and activation
- `tests/headless.mojo` — controls, row geometry, pointer lifecycle, Unicode
  editing, semantics, and headless backends
- `tests/alignment.mojo` — 0.5 main/cross-axis distribution contracts
- `tests/nested.mojo` — 0.5 nested-container geometry and semantic ancestry
- `tests/measurement.mojo` — opt-in intrinsic measurement contracts
- `tests/wrapped.mojo` — deterministic wrapping and intrinsic-height contracts
- `tests/composed.mojo` — typed component slots and stable action routing
- `tests/clipping.mojo` — rectangle intersection and nested clip metadata
- `tests/capability.mojo` — manifest policy, agent approval, and exclusive leases
- `tests/controls.mojo` — checkbox/progress semantics and paint commands
- `tests/backend.mojo` — shipped and reserved backend capability profiles
- `tests/platform.mojo`, `tests/platform_adapters.mojo`, and `tests/targets.mojo` — target lifecycle, scale, and fail-closed adapters
- `tests/virtualization.mojo` and `tests/virtual_view.mojo` — stable-key recycling and typed visible-window building
- `tests/execution.mojo` — dependency propagation and localized build accounting
- `tests/plotting.mojo`, `tests/plot_data.mojo`, `tests/plot_spec.mojo`, `tests/plot_runtime.mojo`, `tests/plot_statistics.mojo`, `tests/plot_selection.mojo`, and `tests/plot_render.mojo` — plot data, spec, scene, statistical recipes, LOD, lasso, linked interaction, packet ordering, and software parity
- `tests/svg.mojo` — escaped Web-compatible scene output
- `tests/performance.mojo`, `benchmarks/interactive_fractal.mojo`, `benchmarks/plotting_large.mojo`, and `benchmarks/plotting_metal.mojo` — work counters, fractal host timing, dense-plot reduction, and packetized Metal timing
- `tests/text_shaping.mojo` — portable clusters/fallback metadata
- `native/macos_metal.m` and `examples/metal_window.mojo` — native GPU bridge and visible scene demo
- `tests/text_layout.mojo` — deterministic layout and explicit fallback flags
- `tests/wx_style.mojo` — the complete shared wx-style showcase scenario
- `tests/diff.mojo` — stable identity, reorder, update, removal, and slot reuse
- `tests/constraints.mojo` — size constraints, invalid-tree rejection, and
  topmost hit-testing
- `tests/animation.mojo` — easing, frame ticks, invalidation, paint deltas,
  and canonical event-loop helpers
- `tests/extended_controls.mojo` — slider, switch, radio, image, and multiline
  control contracts
- `tests/catalog_state.mojo` — state transitions for the catalog controls
- `tests/style_theme.mojo` — theme coverage for every catalog kind
- `tests/accessibility_contract.mojo` — semantic roles, actions, ancestry, and
  snapshot validity
- `tests/scene_renderer.mojo` — deterministic scene pixels and scope markers
- `tests/live_reload.mojo` — shared-module build/load/render ABI smoke test
- `tests/property_contracts.mojo` — generated edge cases for ranges, scroll,
  trees, and accessibility identities
- `tests/reactivity_tasks.mojo` — action queues, task completion, and bounds
- `tests/windowing.mojo` — portable multi-window ownership and limits
- `tests/package_consumer.mojo` — package-boundary import and render smoke test
- `examples/counter.mojo` — native event loop and visible rendering
- `examples/hello_component.mojo` — minimal public component API
- `examples/form.mojo` — native keyboard and text-input scenario
- `examples/row.mojo` — native controls and horizontal-layout scenario
- `examples/alignment.mojo` — native alignment scenario
- `examples/nested.mojo` — native nested-container scenario
- `examples/wx_style.mojo` — wxPython-style frame/panel/sizer lesson
- `examples/demo_browser.mojo` — searchable wxPython-style runnable demo browser
- `examples/editable_showcase.mojo` — ordinary Component with the opt-in live ABI
- `examples/live_script_demo.mojo` — headless editable-component smoke test
- `examples/animation.mojo` — deterministic frame-clock and dirty-region lesson
- `examples/wrapped_text.mojo` — opt-in wrapping and resize-aware intrinsic height
- `examples/composed.mojo` — typed child composition and namespaced event routing

The visual acceptance surface is documented in
[docs/visual.md](docs/visual.md), with source-controlled references at
[docs/wx-style-showcase.svg](docs/wx-style-showcase.svg) and
[docs/wx-style-advanced.svg](docs/wx-style-advanced.svg). The public API
inventory is in [docs/API.md](docs/API.md).

Run the checks with:

```sh
pixi run test
pixi run counter-demo
pixi run form-demo
pixi run row-demo
pixi run alignment-demo
pixi run nested-demo
pixi run wx-style-demo
pixi run wrapped-text-demo
pixi run composed-demo
pixi run benchmark
pixi run package-consumer
pixi run release-check
```

The distributable package contains the core Mojo module. The native AppKit
examples and Linux GTK workbench remain repository-level demos and are not
bundled into the package.
