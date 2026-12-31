# Moxi feature inventory

Use this inventory to find a feature, its supported backends, and a demo that
exercises it. The [scope boundaries](#scope-boundaries) distinguish the 0.5
baseline from later additions. Each feature lists its own limits and fallbacks.

## Data flow

Views are Mojo value types; a component owns application state, builds a
lightweight declarative view, and handles events. The current data flow is
intentionally small:

```text
Component + root bounds -> App -> ColumnView/tree -> ColumnRuntime -> PaintCommands
       ^                         |       ^          |                 |
       |                         |       |          |           MacOSRenderer
       |                         |       |          |                 |
 Event <- WindowBackend <-------+       +-- focus --+-> AppKit canvas
                   pointer/key/text/resize/action

PlotSpec + PlotDataTable -> PlotView/PlotRuntime -> Scene (oracle/export/fallback)
                                               └-> PlotRenderPacket -> Software | Metal
```

The Mojo core does not own AppKit handles. The platform adapter owns the native
window and translates paint commands across a narrow C ABI boundary; a
`PaintCommands` stream can also be translated into the backend-neutral
`Scene`/`SceneRenderer` path. [ARCHITECTURE.md](../ARCHITECTURE.md) documents the
implemented contracts and lifecycle in full.

## Recommended application authoring

For new application code, use the supported [`moxi.authoring`](authoring/README.md)
API. Models keep ordinary state and behavior in fields and methods; pure
`render` methods declare controls; `Keyed` and stable keys preserve logical child
identity across reorder; and typed owner/context routing sends actions to the
current model. `HandlerHost` connects that model to the existing `App` loop.
The `Component`/`App` data flow above remains supported for lower-level view-tree
and lifecycle control.

The [authoring examples](../examples/authoring/README.md) run headlessly with
`python3 examples/authoring/run.py`; the authoring guide records reset semantics,
backend limits, and the distinction between contract checks and human/native
acceptance.

## Runtime, components, and reconciliation

The following inventory describes the supported lower-level `Component`/`App`
runtime.

- Mojo package precompilation through Pixi.
- Retained runtime state for the declarative control catalog.
- A value-based `Component` contract used by the counter example.
- Typed `ComponentSlot` composition with namespaced child ids and local event
  routing.
- Stable action ids that decouple component handlers from view ids.
- A high-level `App` lifecycle helper and a component example.
- Keyed, generation-tagged request scheduling with explicit cancellation and
  stale-result rejection on the normal event path, plus explicit lifetime
  scopes that suppress detached completions and prune dropped records. Keyed
  subtree executors can pair insertion/removal with those scopes without adding
  lifecycle callbacks to `Component`; host adapters own transport and deadline
  policy.
- Canonical `App.run()` and `App.run_with_clipboard()` event-loop helpers.
- Identity-based minimal reconciliation that reuses retained nodes across
  rebuilds while preserving declaration order.
- View-tree validation for duplicate ids, invalid parents, and cycles.
- Frame-tick events, explicit scalar animation, merged invalidation regions,
  and paint-command changed/removed metadata.
- A typed localized-subtree executor with scope/dependency invalidation and
  observable build, reconciliation, paint, and dependency work counters.

Components own state and produce lightweight views. `CounterState` is the
reference component. `App` owns the current view and retained runtime:

```mojo
from moxi import App, Event, Rect
from moxi_demo import CounterState

var app = App[CounterState](
    CounterState(),
    Rect(0.0, 0.0, 384.0, 184.0),
)

# After the window backend produces an Event:
if app.dispatch(event):
    app.render(renderer)

# The same root can be rebuilt after a window resize:
if app.resize(Rect(0.0, 0.0, width, height)):
    app.render(renderer)
```

`Component.build(bounds)` receives the current root rectangle. `update()` and
`resize()` return whether `App` rebuilt its view and retained runtime. See
[responsive layout](responsive-layout.md) for the resize event path, the
width-driven layout primitives, and the parts of adaptive layout that are not
implemented. Components are static Mojo value types in this release. `ComponentSlot[Child]` lets a
parent own a typed child, embed its view under a namespaced container, and
route targeted events back to the child's local ids. Views can also expose
stable action ids through `set_action()`/`set_action_id()`; `App` attaches the
matching action to routed events so handlers can survive view-id changes.
`App.dispatch()` adds the current focus or hit-test target to each event before
it reaches the component.

For a component-owned surface that should update without rebuilding its parent,
use `TypedSubtreeExecutor[ComponentType]`. It wires one `StateScope` and
dependency edge to a retained runtime, exposes `invalidate()` and
`rebuild_if_dirty()`, and reports `ExecutionWorkCounters` for builds,
dependency visits, reconciled nodes, and paint commands. When a parent owns
more than one typed child, give each child a `KeyedSubtreeDescriptor` and
retain it in `KeyedSubtreeExecutor[Child]`. The keyed executor preserves child
state across reorder, counts insertion/removal/move work, and rebuilds only
invalidated children; `build_parent()` composes their retained views without
rerunning child builders. `App` dispatches components that opt into the
localized hooks through the same keyed parent/child lane, recomposing the
parent around the updated child while preserving runtime identity and
reporting zero root fallbacks for that local update. Components that only
implement `build()`/`update()` retain the explicit
`ExecutionWorkCounters.root_fallbacks` path. The repeatable workload is
`pixi run benchmark-quick`, which includes a 1/10/100-child matrix in its
structured report.

View ids must be unique within a tree and stable across `build()` calls.
`ColumnRuntime` matches active nodes by `(id, kind)`, updates only the matched
retained slot, and keeps declaration order in a separate index list. The
`last_created()`, `last_reused()`, `last_updated()`, `last_removed()`, and
`last_moved()` counters make reconciliation behavior observable in tests.
`ColumnView.is_valid()` checks tree identity and parent links; an invalid view
is rejected by `ColumnRuntime.reconcile()` and can be observed through
`validation_failed()` or `App.view_is_valid()`.

`Animation` is advanced explicitly with `advance(delta_seconds)`. Components
can receive the same clock through `app.tick(delta_seconds)`, which delivers a
`FrameEvent` and follows the ordinary update/rebuild path. `App.paint()` merges
the runtime's changed and removed command bounds into its pending
`Invalidation`; `App.render()` clears that invalidation after the renderer and
accessibility snapshot complete. `PaintCommands.changed_count()`,
`removed_count()`, and `dirty_region()` let a backend or test inspect the
frame delta. Renderers default to complete-frame dispatch. A retained-surface
backend can override `supports_incremental()`; `App.render()` then clears
removed regions and submits only changed commands.

`MacOSWindow.event_queue_depth()`, `dropped_event_count()`, and
`command_overflow_count()` expose native backpressure. AppKit grows per-kind
draw tables from 1,024 to 4,096 slots per window. Ordered paint and custom
primitives have separate limits. See [table storage and growth](canvas-table-storage-evidence.md).
Core action, capability and task queues accept configurable capacities.

For a standard loop, open a `WindowBackend` and call `app.run(window,
renderer)`. Use `app.run_with_clipboard(window, renderer, clipboard)` when
system copy/cut/paste synchronization is needed. For system clipboard
synchronization, pass a `MacOSClipboard` to
`app.dispatch_with_clipboard(event, clipboard)`. Headless callers can use
`MemoryClipboard` with the same API.

The compatibility root remains broad for existing 0.5 callers. New code can
use `moxi.authoring` for supported model/method authoring, `moxi_plot.plot_api`,
`moxi.host_api`, or `moxi.experimental_api` as focused import paths, and
`docs/api-lanes.tsv` (`moxi`), `docs/plot-api-lanes.tsv`
(`moxi_plot`), and `docs/demo-api-lanes.tsv` (`moxi_demo`) record the support
lane for every public module. The API check rejects an unclassified re-export
instead of silently treating it as experimental. The authoring package has its
own focused support lane in [`authoring/api-lanes.tsv`](authoring/api-lanes.tsv).

## Layout

- Composable `ColumnView` containers with ordered `ViewNode` children.
- Deterministic vertical layout with uniform padding and spacing.
- Resize-aware root layout and repainting in the native counter example.
- Opt-in root and nested-container clipping with paint-command clip metadata.
- A horizontal row layout with fixed-width children and flexible slots.
- Stack, grid, split, and automatic overflow scrolling for roots, linear
  containers, typed component slots, and explicit portals, with persistent
  offsets and fixed/variable-extent virtual-range math.
- Opt-in deterministic intrinsic text and control measurement.
- Start/center/end and space-between main-axis distribution, with cross-axis
  alignment for columns and rows.
- Nested column/row containers in one flat, parent-aware view tree.
- Deterministic min/max size constraints with conflict normalization.

`ColumnView` keeps explicit preferred sizes as the default. Call
`set_intrinsic_width()` or `set_intrinsic_height()` on a node to opt into the
stable `measure_text()` estimate. Call `set_wrap()` or `set_wrap_text()` to
measure a node against its preferred width and derive a deterministic
intrinsic height. `ViewNode.intrinsic_size()` and `ColumnView.intrinsic_size()`
expose the measured result. Call `set_clip_to_bounds()` on a root or
`set_clip_children()` on a nested container to attach rectangle clip metadata
to descendant paint commands. Arrow keys navigate between semantic buttons and
text inputs, while left/right remain text editing keys when a single-line
input owns focus.

## Styling and theming

- Backend-neutral RGBA `Color`, `Style`, and rounded `Panel` primitives.
- Semantic spacing, radius, typography, and color tokens with dark, light,
  zinc, and emerald theme presets, plus reusable button, badge, and card
  recipes.

For a component that only needs a view, see
[../examples/hello_component.mojo](../examples/hello_component.mojo). For
explicit styling, use `add_label_styled()`, `add_button_styled()`,
`set_surface_style()`, and `set_panel()` on `ColumnView`.

## Controls

- Reusable label, button, and text-input control descriptors.
- Reusable checkbox and determinate progress control descriptors with
  retained state, keyboard focus, semantics, and native AppKit painting.
- Stateful combo-box, list, table, tree, menu, dialog, tabs, and canvas models,
  with theme coverage for every public catalog kind.

`CheckboxControl`, `SliderControl`, `SwitchControl`, `RadioControl`, and the
catalog descriptors extend the same pattern for stateful controls. The
`control_state` module supplies bounded selection, disclosure, dialog, tab, and
canvas state machines that are easy to own inside a component. Pointer, key,
and semantic-action paths share one update contract.

The component surface includes labels, buttons, single-line and multiline text
inputs, checkbox/switch/radio controls, determinate progress and slider
controls, image/resource descriptors, combo boxes, lists, tables, trees, menus,
dialogs, tabs, canvases, separators, spacers, nested containers, and typed
component slots. The catalog state models are deliberately small, but each
kind has a portable semantic role and a deterministic headless behavior path.
The wx-style showcase is the shared scenario for these controls, stable action
routing, clipping, scroll state, wrapped text, rich-text fallback reporting,
backend capabilities, capability authorization, and a typed embedded counter
component.

## Input, focus, and events

- A backend-neutral event model for pointer, key, text, and resize input.
- Focus preservation, Tab/Shift-Tab traversal, and keyboard button activation.
- Directional focus navigation between semantic controls with arrow keys.
- Pointer down/move/up routing with hover, pressed, enabled, and click state.

## Text and IME

- A single-line text input with Unicode-safe cursor movement, selection,
  insertion, and deletion.
- Backend-neutral marked-text composition with native macOS IME delivery,
  inline rendering, commit/cancel handling, and candidate-window anchoring.
- Visible native text selection plus portable copy, cut, and paste commands.
- Opt-in deterministic wrapped text measurement with intrinsic-height updates.
- Text layout requests, a small rich-text span model, and explicit reporting
  when headless measurement falls back from native shaping/bidi.
- A shaped-run contract carrying glyph ids, source clusters, fallback-face
  metadata, and a native CoreText adapter on macOS.
- A shared text conformance corpus plus native scene replay gate; structural
  parity is exact while platform-dependent glyph pixels remain a documented
  tolerance lane.

Text layout is an explicit contract: headless layout is deterministic and
codepoint-based, while the macOS renderer delegates shaping and bidirectional
display to AppKit. `RichText` preserves styled runs as data and reports the
current flattening fallback during portable measurement.

`TextLayoutRequest`, `TextLayoutResult`, `ShapedText`, `ShapedRun`, and
`ShapedGlyph` make portable text behavior inspectable. The portable shaper is
deterministic and explicitly approximate, with script/direction/fallback runs,
stable source clusters, wrapping, and auto-direction; native
`MacOSTextShaper` uses CoreText and preserves glyph ids, source clusters, bidi
direction, and measured advances. `HarfBuzzTextShaper` is an optional native
adapter that supplies OpenType substitution/positioning and UTF-8 clusters
when linked with `scripts/harfbuzz_check.sh`; custom fallback chains remain
host policy.

`MacOSRenderer.backend_capabilities()` reports AppKit text support, while
`MacOSMetalRenderer.backend_capabilities()` reports the initialized Metal
scene capabilities. The portable/native corpus and replay rules are documented
in [text-policy.md](text-policy.md); native scene checks compare structure and
fallback counters exactly while leaving raster pixels to a future
masked/tolerance lane.

`TextInputEvent("...", replacement_start, replacement_end)` can replace a
native-provided codepoint range; omitted ranges use the current editor
selection. `CompositionEvent("...", start, end)` carries transient marked text
without mutating the committed value. `CompositionEvent()` ends the current
composition. The native AppKit adapter implements `NSTextInputClient`, so
macOS input methods can update, commit, cancel, and position their candidate
window against a Moxi text input.

The keyboard and text-input slice is in
[../examples/form.mojo](../examples/form.mojo) and uses the shared `FormState`
scenario, including selection, marked-text IME composition, and portable
clipboard commands.

## Rendering backends

- Backend-neutral `PaintCommand` and `Renderer` contracts.
- Ordered `PaintCommands` streams for a complete frame.
- A native macOS AppKit window and canvas renderer.
- Optional incremental renderer dispatch for changed and removed regions.
- Headless renderer/window backends for deterministic integration tests.
- A deterministic software renderer for shapes, gradients, lines, typed path
  strokes, closed linear polygon fills, portable labels, clipping, layers and
  transforms. Legacy string paths use their bounds. See the
  [raster support table](API.md#scene-rendering).
- A macOS Metal scene renderer with offscreen checksums, batched geometry,
  dynamic vertex-buffer growth, blending, rounded rectangles, gradients,
  nested clips, transform/layer state, embedded ASCII GPU glyphs, CoreText
  Unicode text textures, registered image textures, curve/elliptical-arc paths,
  concave polygon tessellation, resize/Retina handling, and a visible CAMetalLayer
  window demo.
- Backend capability reporting for headless, macOS AppKit, GPU, Windows, and
  Linux targets, with unsupported targets reported rather than silently used.
- A source-controlled software visual corpus with exact lossless PPM goldens,
  checksums, and reviewable actual/expected/diff artifacts on failure.

`Scene`, `SceneCommand`, and `SceneRenderer` form a richer rendering seam;
`SoftwareSceneRenderer` is a deterministic raster backend and
`MacOSMetalRenderer` is the batched GPU path. Its ASCII, CoreText Unicode
texture, image, curve/arc, and concave-simple-path support is
resource/capability dependent, with unsupported inputs counted as fallbacks.

`pixi run visual-check` regenerates the deterministic software frames and
compares them byte-for-byte with `tests/goldens/manifest.json`. Set
`MOXI_UPDATE_GOLDENS=1` when an intentional renderer change updates the
checked-in PPM corpus. On mismatch, actual/expected/diff PPM artifacts are
written under `dist/visual-artifacts/` for CI review.

The core exposes dirty regions and changed commands, and `TestRenderer`
exercises incremental dispatch. The native AppKit renderer conservatively
submits a complete frame. `SceneRenderer` has both a deterministic software
backend and a macOS Metal backend. Metal renders printable ASCII text on a
fast geometry path, rasterizes Unicode through CoreText textures, supports
registered file-backed images, quadratic/cubic (`Q/C/S/T`) paths, and
elliptical arcs; it tessellates concave simple polygons plus bounded
even-odd compound/self-intersecting paths, while malformed/overlarge paths
and unregistered resources remain explicit fallback behavior.

## Accessibility

- Backend-neutral accessibility semantics with stable roles, labels, values,
  hints, checked/expanded state, numeric ranges, bounds, and parent ids.
- A native macOS accessibility tree generated from those semantics, including
  catalog roles, AX actions, value/state changes, nested hit testing, and
  semantic action routing.

`TestRenderer`, `TestWindow`, `TextInputState`, and the control descriptors are
available from the package root for headless application tests. The
`AccessibilitySnapshot` returned by `App.accessibility()` mirrors the current
ordered view tree without requiring a platform bridge. `MacOSRenderer` also
publishes that snapshot as a native `NSAccessibilityElement` hierarchy; this
bridge routes catalog AX actions back through the same logical event path.
Existing semantic values also emit native AX value-change notifications when
they change between rendered frames. The full accessibility/native-widget
contract is documented in [accessibility.md](accessibility.md).

## Collections and virtualization

- A stable-key `VirtualRecycler`/`VirtualizedList` that builds only the
  visible/overscan window, reuses slots, clamps scrolling, and supports
  ensure-visible behavior.

`VirtualListState` and `visible_range()` provide range math; `VirtualRecycler`
and `VirtualizedList[Builder]` add stable-key recycling, overscan, bounded
active slots, measured variable heights, prefix-offset lookup,
anchor-preserving updates, and `ensure_visible()`. `ScrollState` clamps
offsets against content and viewport extents.

For a table with uniform row height, use `VirtualListState.visible()` to
build the viewport and overscan rows. Resolve each visible position to its
source row before assigning a control ID so sorting preserves identity.
If the list uses measured heights or recycled slots, retain its recycler
across updates. Constructing a fresh one initializes storage for every item.

### Experimental collection interaction foundation

The post-0.5 interaction slice adds renderer-independent contracts for features
mined from MojoGUI-UI: `CollectionSelection` retains focus and selected rows by
stable key across reconciliation and reorder; `ReorderInteraction` owns a
pointer-threshold/cancel/drop lifecycle and emits stable-key reorder commands;
`TreeCollectionState` tracks visible disclosure state; `ScrollbarState` computes
thumb geometry and step/page commands for fixed or variable content; and
`PopupLayerState` manages nested combo/menu/dialog layers, keyboard dismissal,
stable action IDs, and focus restoration. These are state and geometry
primitives, not painted collection widgets or native menu/dialog ownership.
The shared 10,000-row workload is available from
`make_interaction_foundation_scenario()` and the repeatable benchmark is
`pixi run interaction-benchmark`.

`moxi_demo.canonical_scenarios()` is the source-controlled registry for the 19
scenario descriptors and their demo, test, benchmark, and golden consumers;
its deterministic `fixture_size` and `fixture_seed` fields also supply the
default collection and plot data used by those consumers. The same module owns
the shared text conformance corpus, theme-mode records, capability walkthrough
steps, and their shared test data. Fractal benchmark presets live in
`moxi_fractal.fixtures`. `pixi run scenario-check` verifies that the paths, Pixi tasks,
golden labels, and fixture metadata still agree.

An interaction lab renders and exercises stable-key collection/table, tree
disclosure, scrollbar geometry, nested popup layers, and pointer reorder state
in one live component (`pixi run interaction-showcase-demo`, also available as
`Collection & Interaction Lab` in the Moxi Playground).

## Plotting

- A first-class Plot model, typed stable-key data source, executable
  declarative spec, composable core and statistical recipes (histogram,
  density, ECDF, box, heatmap/hexbin, regression), field encodings,
  transforms, independent facet scales, lasso/linked selection, line/scatter
  level-of-detail reduction, accessibility summary, deterministic software
  output, and Web-compatible SVG serialization.
- A row-oriented static catalog lane for the inventoried `dataviz_mojo`
  marks. Python uses `PlotSpec.add_catalog_mark`; Mojo uses canonical `PLOT_*`
  constants. Every catalog name has shared validation, exports, row anchors,
  and parity/benchmark fixtures; common interval, sector, edge, calendar, and
  sized-point families have deterministic row-native geometry, while richer
  nested layouts remain explicitly distinguishable from upstream pixel parity.
- An optional ordered `PlotRenderPacket` fast path for dense line, marker,
  bar, and rectangle marks, with software parity and instanced Metal
  expansion.

The plotting contract is documented in [plotting.md](plotting.md); the
ecosystem convergence boundary — the Python value-boundary package, the pinned
upstream `canvas_mojo` adapter, and the contract-driven `dataviz_mojo`
capability inventory — is recorded in
[architecture/ecosystem-convergence.md](architecture/ecosystem-convergence.md).
The support-matrix view of every plotting/rendering surface, its status, and
its evidence is in [support-matrix.md](support-matrix.md).

## Platform hosts

- Separate `WindowBackend` and `WindowConfig` contracts.
- A deterministic browser-host lifecycle harness that serves the Web demo,
  replays normalized input, verifies Canvas sizing and ARIA publication, and
  always tears down its server/host.
- iOS, Android, and web host bridges normalize touch, pointer, key, text, and
  resize events and provide deterministic software or SVG fallbacks.
  `pixi run host-check` checks the host artifacts. The Mojo workspace targets
  `osx-arm64` and `linux-64`. The [browser runtime experiment](browser-moxi-runtime.md)
  uses a separate compiler route for a bounded application.

The [hosted applications](../examples/mobile/README.md) compile a shared
Mojo entry point for UIKit, Mac Catalyst, Android ARM64 and browser Canvas.
See the [support matrix](support-matrix.md) for the separate build commands.

`pixi run ios-build` builds Spring Study for the arm64 iOS simulator at
`output/ios-host-sim/MoxiHost.app`. `pixi run ios-build counter` builds Counter
in the `counter/` subdirectory. Both use Xcode and the same UIKit shell.
[Mobile app build and interaction guide](../examples/mobile/README.md). `pixi run android-build` requires the
Android SDK/NDK and produces a signed arm64 API-35 APK at
`output/android/moxi-host-debug.apk`. To inspect the browser host, serve the
repository and open `native/web/host_demo.html`, for example:

```sh
python3 -m http.server 8765
```

`pixi run browser-check` exercises the served `native/web/host_demo.html`
lifecycle and host-side ARIA mapping without requiring a browser package
runtime; the page itself exposes readiness and Canvas state markers for a
real browser smoke check.

## Capability bus

- A deterministic capability bus with a fixed manifest, side-effect policy,
  exact agent approval checks, typed handler execution, replay, and explicit
  exclusive-call leases.
- A visible agent-approval path: `Agent reset` creates a blocked request and
  `Approve reset` is enabled only after a trusted approval is available.

`CapabilityBus` is an in-process authorization boundary: it does not pretend
to be a network transport or an LLM protocol. UI and agent adapters construct
the same `CapabilityInvocation`; destructive or policy-marked calls must carry
a bus-issued approval bound to the exact request, and asynchronous adapters
can hold an exclusive lease with `authorize()`/`complete()`. The bounded FIFO,
`manifest_json()`, and `ConversationContext.turn_payload()` cover the queue,
tool-manifest, and fresh turn-boundary seams without forcing a network client
or LLM session into the UI core. `invoke()` is deliberately executor-less and
returns `CAPABILITY_EXECUTOR_REQUIRED`; typed handlers use `invoke_handler()`.

`CapabilityBus` can sit beside component state as the policy boundary for
mutations. Register a `CapabilityDescriptor`, construct a
`CapabilityInvocation`, and call `authorize()` when the application owns the
mutation. Use `invoke_handler()` for a registered typed executor; plain
`invoke()` rejects executor-less work. Exclusive authorizations return a lease
token that must be supplied to `complete()`.

The capability-bus concept is credited to David Ash and was seeded from [The
Mythophor capability-bus article](https://www.mythophor.com/agent-ready-architecture-the-capability-bus-pattern/).
The Moxi implementation adapts that seed into an in-process UI policy
boundary. The full design note, including the seams reserved for a future
agent/transport bridge, is in
[capability-bus-design.md](capability-bus-design.md).

## Scope boundaries

### 0.5 scope

This release combines the focused native UI core with its first platform and
agent-integration contracts. The component surface includes labels, buttons,
single-line and multiline text inputs, checkbox/switch/radio controls,
determinate progress and slider controls, image/resource descriptors, combo
boxes, lists, tables, trees, menus, dialogs, tabs, canvases, separators,
spacers, nested containers, and typed component slots. The catalog state
models are deliberately small, but each kind has a portable semantic role and
a deterministic headless behavior path. The wx-style showcase is the shared
scenario for these controls, stable action routing, clipping, scroll state,
wrapped text, rich-text fallback reporting, backend capabilities, capability
authorization, and a typed embedded counter component.

### Core scope

This is a focused 0.5 UI core rather than a full cross-platform framework.

- Supported demo target: macOS on Apple Silicon (`osx-arm64`).
- The current layout supports vertical columns, horizontal rows, stack/grid/
  split/portal containers, alignment modes, fixed/flexible slots, spacers,
  min/max constraints, intrinsic estimates, and deterministic wrapping.
  Portable glyph shaping and rich-text painting remain outside the headless
  rasterizer; the explicit portable shaper is approximate, while CoreText
  supplies native shaping/bidi on macOS. Overflow scrolling is bounded and
  persistent. `VirtualRecycler` provides fixed estimates plus measured
  variable-height item recycling; static track/thumb painting is part of the
  retained path, with pointer-driven thumb dragging and track paging handled by
  the shared App event path. The animation API is frame-stepped; it does not
  provide a hidden platform scheduler.
- The macOS adapter translates pointer down/move/up, key, committed-text,
  IME-composition, and resize events into Moxi events. Single-line inputs
  render marked text inline and anchor the macOS candidate window to the
  requested caret range. Committed text carries AppKit replacement ranges
  through the event boundary. `MacOSClipboard` provides optional system
  pasteboard synchronization for copy/cut/paste. The native event queue is
  bounded and exposes depth/drop counters for diagnostics.
- The native adapter is a small Objective-C AppKit shim. `WindowConfig`
  size-limits, resizability, and fullscreen flags are passed to AppKit.
  iOS, Android, and Web have shared lifecycle/event/scale contracts, named
  host bridges, native accessibility surfaces, deterministic fallbacks, and
  host demos under `native/ios`, `native/android`, and `native/web`. Metal
  covers the supported geometry/text/resource slice; AppKit remains the stable
  widget renderer.
- The core exposes dirty regions and changed commands, and `TestRenderer`
  exercises incremental dispatch. The native AppKit renderer conservatively
  submits a complete frame. `SceneRenderer` has both a deterministic software
  backend and a macOS Metal backend. Metal renders printable ASCII text on a
  fast geometry path, rasterizes Unicode through CoreText textures, supports
  registered file-backed images, quadratic/cubic (`Q/C/S/T`) paths, and
  elliptical arcs; it tessellates concave simple polygons plus bounded
  even-odd compound/self-intersecting paths, while malformed/overlarge paths
  and unregistered resources remain explicit fallback behavior.
- The 0.5 public boundary is the APIs documented in the [README](../README.md)
  and in [ARCHITECTURE.md](../ARCHITECTURE.md); larger facilities remain
  explicit follow-up work.

For the public-surface inventory, see [API.md](API.md). Public export changes
are checked against the generated API surface snapshots
([`moxi`](api-surface.tsv), [`moxi_plot`](plot-api-surface.tsv),
[`moxi_demo`](demo-api-surface.tsv)) and the shared explicit
[compatibility manifest](api-compatibility.tsv); focused/provisional imports
do not silently change the root compatibility promise.

## Build, packaging, and testing

`pixi run check` generates compiler API metadata at `dist/moxi-api.json`,
checks the canonical scenario consumer inventory, runs the software visual
corpus, and runs the host lifecycle checks. `pixi run benchmark-quick` is the
portable smoke profile; `pixi run benchmark-full` adds the complete plot,
collection, fractal, and Metal matrix. Both profiles write structured JSON
under `dist/benchmark-results/`; see [benchmarking.md](benchmarking.md).
Reviewed release references and the host/dispersion policy plus clean-tree
refresh command live under [`../benchmarks/results/`](../benchmarks/results/).

The supported authoring workflow has a headless runner and explicit macOS
tasks:

```sh
python3 examples/authoring/run.py
pixi run --locked native-authoring
pixi run --locked authoring-counter-build
pixi run --locked authoring-workspace-build
```

`native-authoring` uses injected events by default; set
`MOXI_AUTHORING_OPEN_WINDOW=1` for the optional attached-window smoke. These
checks do not establish physical input, IME, human usability, or rendering
performance.

To build the distributable Pixi package:

```sh
pixi publish --target-dir output/moxi
```

The workspace publish produces both the compiled `moxi` Mojo package and its
Mojo 1.1-compatible `canvas_mojo` runtime dependency. The workspace resolves
`osx-arm64` and `linux-64`; `pixi run headless-check` is the portable Linux
package lane, while the native AppKit demo remains a repository-level example
and is not bundled into either library artifact. Use `pixi run
release-preflight` with an explicit remote channel and Pixi auth file before
uploading public artifacts.

`pixi run interactive-fractal-demo` opens the interactive line-fractal port of
Xilem's paint example. Its dense canvas uses Metal when available, with AppKit
as a fallback. A cooperative replay cursor streams leaves into a fixed-size
RGBA image, without retaining the full curve or allocating a stack proportional
to the requested depth. Depth accepts arbitrary-length decimal integers. Each branch stops subdividing
when its segment is shorter than one raster pixel. Long-running jobs yield
between small work slices and restart when edited. Metal uploads the image
through a reusable three-frame ring. See [fractal.md](fractal.md) for memory,
precision, and cancellation behavior, and [performance.md](performance.md)
for benchmark methodology and historical comparison caveats.

## Demos

The common `pixi run` task list (build, test, and demo/benchmark tasks):

```sh
pixi run mojo --version
pixi run build
pixi run test
pixi run demo
pixi run live-script-demo
pixi run hello-window-demo
pixi run counter-demo
pixi run component-demo
pixi run capability-bus-demo
pixi run demo-walkthrough
pixi run demo-record
pixi run demo-catalog-walkthrough
pixi run demo-catalog-record
pixi run form-demo
pixi run row-demo
pixi run alignment-demo
pixi run nested-demo
pixi run wx-style-demo
pixi run animation-demo
pixi run wrapped-text-demo
pixi run composed-demo
pixi run interaction-showcase-demo
pixi run theme-showcase-demo
pixi run demo-browser
pixi run interactive-fractal-demo
pixi run plot-demo
pixi run plot-gallery
pixi run plot-svg
pixi run plot-analytics-benchmark
pixi run plot-large-benchmark
pixi run plot-metal-benchmark
pixi run metal-benchmark
pixi run fractal-benchmark
pixi run benchmark-quick
pixi run benchmark-full
pixi run scenario-check
pixi run visual-check
pixi run browser-check
pixi run harfbuzz-demo
pixi run benchmark
pixi run package-consumer
pixi run python-check
pixi run python-package-consumer
pixi run dataviz-parity
pixi run plot-spec-contract
pixi run check
pixi run ios-build
pixi run android-build
```

`pixi run demo` and `pixi run demo-browser` both open the Moxi Playground,
inspired by wxPython's demo browser. Search or filter the catalog, read the
selected example's overview/source, and mount its real component page in the
same window. Ordinary component pages show a Storybook-style live preview next
to the component-usage code that mounts it; scene and plotting pages render
their component-owned canvas in this same window. `Plot Scene` and `Plot
Gallery` are live surfaces: hover/click/keyboard selection, pan/zoom,
shift-brush, option-lasso, mark visibility, and a deterministic streaming
update are all exercised in place. The headless `plot-gallery` replay also
demonstrates linked selection. Press `Escape` to clear the search query.

In `Editable Live Component`, edit the scene draft in the Playground and
choose **Run** to compile it. A failed build leaves the last successful scene
visible. **Revert** restores and rebuilds the original source. Both actions
leave the example file on disk intact. See the [editable scene guide](demo-browser.md#editable-scene-source)
for keyboard shortcuts, diagnostics, and the `live-editor-check` task.

`pixi run hello-window-demo` retains the smallest native window example.
`pixi run capability-bus-demo` opens the ten-step walkthrough component. Its
Next, Previous, Restart, and agent approval controls all construct capability
invocations and execute them through a typed `CapabilityBus` handler. The
matching plain-text transcript and recording directions are in
[capability-bus-walkthrough.txt](capability-bus-walkthrough.txt). `pixi run
demo-record` produces the reproducible 30-second single-window capture from
the same normal host; it needs no agent or manual UI interaction.
`pixi run demo-catalog-record` captures the full catalog sweep in a
55-second single-window video. Both recording tasks use the same validated
H.264/60fps workflow. The generated `dist/` files and native object file are
local build artifacts.

The inline GIF below is an accelerated 10-second teaser of the normal live
demo window, with the capability bus driving the counter, plot, Metal, and
collection examples:

[![10-second Moxi Playground walkthrough](moxi-capability-bus-walkthrough-10s.gif)](moxi-capability-bus-walkthrough-10s.mp4)

For the full-speed version, watch or download the
[30-second walkthrough](moxi-capability-bus-walkthrough-30s.mov). Recreate the
source capture locally with `pixi run demo-record`.

`pixi run counter-demo` opens the interactive counter. Click `Increment` to
regenerate the composed view and repaint the updated count; resize the window
to see the root column relayout.

`pixi run form-demo` opens the 0.5 interaction scenario. The name field starts
focused; type, use the arrow/Home/End keys, press Tab to focus `Submit`, and
activate it with Enter or Space.

`pixi run row-demo` opens a horizontal action bar. Move over a control to see
hover state, press and release it to exercise the pointer lifecycle, and click
to rebuild the selected control.

`pixi run alignment-demo` shows centered cross-axis alignment and main-axis
distribution. `pixi run nested-demo` shows an editable control tree composed
from nested column and row containers. `pixi run wx-style-demo` is a guided
wxPython-style lesson: a frame owns a panel, the panel owns vertical and
horizontal box sizers, and the controls demonstrate routed events, stable
actions, capability authorization, focus, clipboard handling, checkbox/progress
state, wrapped/rich-text contracts, clipping, backend reporting, and a typed
embedded counter component.

`pixi run wrapped-text-demo` shows opt-in codepoint wrapping with intrinsic
height recomputation as the root width changes. `pixi run animation-demo` is a
deterministic, headless frame-clock lesson showing how `Animation` and
`Invalidation` compose without a platform timer.

`pixi run composed-demo` shows a parent component owning a typed counter
child; the child is embedded with namespaced ids and still handles its local
action.

`pixi run interaction-showcase-demo` opens the interaction lab: select and
reorder sparse stable-key rows, inspect tree disclosure and scrollbar movement,
and open nested menu/modal layers. The same component is available as
`Collection & Interaction Lab` in the Playground.

`pixi run theme-showcase-demo` opens the token and recipe showcase. Switch
between the built-in palettes and exercise the primary, secondary, destructive,
outline, ghost, input, checkbox, and switch recipes; the same page is available
as `Theme & Recipe Showcase` in the Playground.

`pixi run plot-demo` renders the shared first-class plot through the software
scene backend. `pixi run plot-gallery` exercises typed fields, categorical
color, per-row size/opacity/tooltips, temporal axes, facets, declarative
interactions, linked selection, and a reactive source refresh. It also runs
the shared histogram, box, heatmap, and regression recipes with lasso-ready
selections. `pixi run plot-analytics-benchmark` repeats those recipes and
links stable-key selections. `pixi run plot-svg` prints the same scene as
Web-compatible SVG; `pixi run plot-large-benchmark` measures a 10k-point line
and bounded 100k scatter scene. `pixi run plot-stress-benchmark` runs the 1M-row
scatter stress case with a 50k geometry limit. `pixi run plot-metal-benchmark`
measures the packetized dense-mark path and complete plot composition.
`pixi run metal-window-demo-build` compiles the visible Metal window; run the
resulting binary locally when a GUI session is available.

The visual acceptance surfaces are listed in [visual.md](visual.md).

### Examples

The first component slice is in
[../examples/hello_window.mojo](../examples/hello_window.mojo):

```mojo
struct HelloWindow(Component):
    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 24.0, 12.0)
        root.add_label(1, "Hello from Moxi", 36.0)
        root.add_label(2, "This view is built by a Component.", 0.0)
        root.layout()
        return root^

var window = MacOSWindow()
var renderer = MacOSRenderer()
window.open(WindowConfig("Moxi · Hello Window", 560.0, 320.0))
var size = window.size()
var bounds = Rect(0.0, 0.0, size.width, size.height)
var app = App[HelloWindow](HelloWindow(), bounds)
app.run(window, renderer)
```

The event-driven composition slice is in
[../examples/counter.mojo](../examples/counter.mojo). It lays out a title,
count label, and button, then regenerates the view and command stream after
each click on `Increment` or root-size change. The smaller lifecycle example
is in [../examples/hello_component.mojo](../examples/hello_component.mojo).

The [editable showcase](../examples/editable_showcase.mojo) supplies the initial
draft for the [Playground scene editor](demo-browser.md#editable-scene-source).

The reusable-control and horizontal-layout slice is in
[../examples/row.mojo](../examples/row.mojo) and uses the shared `RowState`
scenario. The first 0.5 layout slices are in
[../examples/alignment.mojo](../examples/alignment.mojo) and
[../examples/nested.mojo](../examples/nested.mojo); both use shared component
scenarios and are covered by headless tests.

The learning-oriented wxPython-style slice is in
[../examples/wx_style.mojo](../examples/wx_style.mojo) and uses `WxStyleState`
from [../src/moxi_demo/wxstyle.mojo](../src/moxi_demo/wxstyle.mojo). It keeps the
familiar `Frame -> Panel -> BoxSizer -> control` vocabulary while showing the
actual Moxi lifecycle: build, route, stable action, capability authorization,
update, rebuild, and render. It includes every currently shipped control kind,
stateful catalog interactions, a registered native image, scrolling, and the
typed embedded counter component.

## Roadmap

The plot foundation has typed data, executable statistical transforms,
composable marks, independent facet scales, lasso/linked selection, a
view/runtime boundary, and bounded large-data geometry. iOS, Android, and Web
have portable event/fallback bridges plus host-side accessibility surfaces,
but are not yet supported Mojo package targets. The portable shaper remains
approximate, while complex GPU typography, async pacing, and full
cross-platform resource backends remain staged follow-up work. The
capability-bus design note is in
[capability-bus-design.md](capability-bus-design.md); the in-process
authorization boundary it describes is part of the Moxi core, and the larger
transport/agent bridge it anticipates is not yet implemented.
