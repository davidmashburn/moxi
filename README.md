# Moxi

Moxi (pronounced “mox-ee”) is an experimental native UI library for Mojo inspired by
Raph Levien’s [Xilem](https://xilem.dev/). The name combines Mojo and Xilem,
echoes “moxie,” and nods to Xilem’s `xi` lineage.

Moxi also includes plotting, an in-process capability bus that authorizes
mutations, and host bridges for iOS, Android, and the web.

## Quick start

**Apple Silicon macOS.** The pinned Mojo 1.1.0 toolchain requires macOS 15+
and Xcode or Command Line Tools 16+. Install [Pixi](https://pixi.sh), then run
these commands from the repository root to open the Playground. See the
[Mojo system requirements](https://mojolang.org/docs/requirements/) for prerequisites.

The lockfile expects platform-specific Canvas packages. Use the same
[build backend as CI](scripts/canvas-build-backend) in each new shell.
The override affects all Mojo builds in that shell. Run
`unset PIXI_BUILD_BACKEND_OVERRIDE` when you leave Moxi.

```sh
export PIXI_BUILD_BACKEND_OVERRIDE="pixi-build-mojo=$PWD/scripts/canvas-build-backend"
pixi install --locked
pixi run --locked mojo --version
pixi run --locked demo
```

[Make the Playground counter yours](examples/authoring/README.md#make-this-counter-yours)
to edit and test its button action in your own directory, then build a macOS window.

**Vector drawing on iPad, iPhone and Mac.** [Draw and edit a moth in Moxi Ink](examples/vector_editor/README.md)
with pressure strokes, Bézier curves and layers. The guide includes setup for the
native prototype and a sample SVG you can open and edit.

**Linked plots with Python.** [Run Source Atlas](examples/coordinated-representations/README.md)
with Python 3.12 and this checkout. Can raising one reading lower the group
average? Trace the points back to their rows and try it in your browser.
No package installation or Mojo build is needed.

**Python on Apple Silicon macOS.** Run `pixi run python-component-demo` for a
Python-owned window or `pixi run python-graphics-demo` for canvas drawing and
an interactive plot. Edit and rerun either Python script using the same compiled
runtime. For installation from wheels, see the [Python guide](docs/python.md#native-python-components-on-macos).

Run `pixi run gearbox-mojo` for the native Mojo version or `pixi run gearbox`
for the Python version of the hand-cranked gearbox. Both have two outputs branching
off a shared idler. Drag any gear or use **Crank ¼ turn**. Click **Output** or
**Aux** on the gear face to disengage its clutch. The recessed gear can spin
freely while the other branch stays in mesh. Click again to seat the nearest
tooth and resume drive. **Shift ratio** changes gearing and zeros the counters.
Close and reopen to resume the same ratio, shaft positions, and clutches. See
how to choose which fields survive a restart in
[Mojo](docs/authoring/application-guide.md#save-a-model-and-undo-its-edits) or
[Python](docs/python.md#resume-a-component-on-its-next-launch).
Undo a crank, shift ratio instead, and undo again to explore both
[redo branches](docs/python.md#undo-and-redo-an-edit).

**x86-64 Linux.** Install the GTK4, Pango, and Cairo dependencies in the
[layout workbench guide](docs/layout-workbench.md), then check and open the
provisional native workbench from the repository root.

```sh
export PIXI_BUILD_BACKEND_OVERRIDE="pixi-build-mojo=$PWD/scripts/canvas-build-backend"
pixi install --locked
pixi run --locked linux-layout-check
pixi run --locked linux-layout-workbench
```

To write your own application, start with the [authoring guide](docs/authoring/README.md).

## Design

1. **Identity-based reconciliation.** Declarative view trees are reconciled
   onto retained runtime state by stable id, reusing nodes across rebuilds
   instead of rebuilding a widget tree from scratch.
2. **Backend-neutral rendering.** AppKit draws widget paint commands. A
   conversion to `Scene` lets Metal and the headless software renderer draw
   the supported subset. The retained workbench publishes a frame with
   paint, canvas geometry and accessibility data.
3. **Headless-first testing.** Deterministic headless renderers, golden-image
   corpora, and shared conformance fixtures make behavior testable without a display.

## Highlights

The full per-feature inventory, including fallback behavior and scope
caveats, is in [docs/features.md](docs/features.md).

- Declarative `ColumnView`/`ViewNode` layout with vertical/horizontal/stack/grid/split/portal containers and virtualized scrolling.
- Opt-in [content/fill layout](docs/content-layout.md) with width-dependent text measurement, weighted remaining space, and retained measurement counters.
- Provisional [native paragraph layout](docs/native-paragraph-layout.md) with a compiled custom policy and shared CoreText measurement/drawing (`pixi run paragraph-layout`).
- Optional [composed layout candidate](docs/layout-workbench.md) with Mojo-owned retained flow/grid, staged Kiwi forms, variable-height collections and fitted overlays (`pixi run layout-workbench`).
- Identity-based reconciliation with observable create/reuse/update/remove/move counters.
- Supported `moxi.authoring` application API for ordinary fields and methods,
  pure render declarations, stable keyed child identity, and typed current-owner
  context routing.
- A typed `Component`/`App` lifecycle with subtree and keyed-subtree execution for localized updates.
- Backend-neutral events, focus, and keyboard navigation, including native macOS IME composition.
- Semantic spacing/typography/color tokens with theme presets and reusable recipes.
- Native AppKit rendering, a batched Metal scene renderer, and a deterministic software renderer.
- Backend-neutral accessibility semantics mapped to a native macOS `NSAccessibilityElement` tree.
- A first-class Plot library with statistical recipes, facets, linked selection, and SVG export.
- Shared iOS, Android, and Web host bridges with deterministic fallbacks (not yet Mojo package targets).
- An opt-in [actual Mojo/Moxi browser FDG experiment](docs/browser-moxi-runtime.md), with a bounded Wasm64 runtime and native parity checks; the compiler route remains experimental.
- A deterministic in-process capability bus for agent-safe mutation authorization.
- A searchable Moxi Playground demo browser covering the core demos.
- Deterministic headless testing: golden-image corpora, text conformance fixtures, and CI-checked visual diffs.

## Authoring strategy

The [authoring guide](docs/authoring/README.md) introduces ordinary fields and
methods, keyed child models, and explicit reset lifetimes through four runnable
examples. It includes an [application how-to](docs/authoring/application-guide.md)
and [framework comparisons](docs/authoring/comparisons.md). These examples use
`moxi.authoring`; run their checks with `python3 examples/authoring/run.py` or
open `pixi run demo` and start with **Editors**. Pin First, reverse the list,
and edit it through the pin. Then explore Counter, Form, Shared document, or Workspace. Those Playground pages share their models with the standalone
examples. Start with them for application state, methods, and child ownership.
The `Component` API below remains available for layout, custom controls, and
rendering integration. Adoption is not repository-wide: these lessons and the
[Marko translator experiment](experiments/tags-authoring/README.md) use the new
API, while demos such as [Data Workbench](src/moxi_demo/data_workbench.mojo)
and the [graph app](examples/fdg/src/graph_app.mojo) still implement `Component`
directly. `HandlerHost` itself implements `Component`, connecting the authoring
API to the same application runtime.

## Comparison with other frameworks

Moxi spans two levels. Application authors declare views, much as they do in
Xilem. Control authors work with retained state, events, layout, and paint
commands, at a level closer to Masonry. The architecture guide compares that
lower layer with FLTK and GTK4 as well. [Toolkit comparison and platform dependencies](ARCHITECTURE.md#what-moxi-owns)

The [framework comparison](docs/authoring/comparisons.md) explains Moxi's choices
alongside Xilem, Marko, Solid, React, Svelte, Vue, SwiftUI, Flutter, Qt Widgets,
Qt Quick/QML, wxPython, and Enaml, with a separate discussion of Redux.

- **Xilem:** how declarative descriptions, retained UI state, and event routing
  fit together. This is Moxi's closest architectural reference.
- **Marko 6 and Solid:** how concise authoring relates to fine-grained updates.
  Moxi's ordinary fields do not automatically track dependencies.
- **SwiftUI and Flutter:** how state ownership and declarative view descriptions
  fit native applications.
- **React context and Redux:** how shared state reaches children and where
  mutations belong. State organization is a separate decision from how much UI
  work an update performs.

## Recommended authoring example

The supported authoring API keeps application state in ordinary model fields and
methods. `render` declares controls from the current values and must remain a
pure projection; `HandlerHost` connects the model to the existing `App` loop:

```mojo
from moxi import App, Rect
from moxi.authoring import HandlerHost, Screen, UI

struct Counter(Screen):
    var count: Int

    def __init__(out self):
        self.count = 0

    def increment(mut self):
        self.count += 1

    def render(self, mut ui: UI[Self]):
        ui.label("Count: " + String(self.count))
        ui.button("Increment", Self.increment)

def main():
    var app = App(HandlerHost(Counter()), Rect(0, 0, 320, 200))
```

This example constructs the model and host. The [native counter](examples/authoring/window.mojo)
also opens a window and runs the event loop. See the
[authoring guide](docs/authoring/README.md) for keyed child identity,
typed context routing, reset lifetimes, and the host/backend boundaries.

## Lower-level Component example

The lower-level `Component`/`App` contract remains supported for applications
that manage view trees and lifecycle directly. Components own state and produce
lightweight views; `App` owns the current view and retained runtime:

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

`Component.build(bounds)` receives the current root rectangle; `update()` and
`resize()` return whether `App` rebuilt its view and retained runtime.
`ComponentSlot[Child]` lets a parent own a typed child under a namespaced
container with local event routing, and `TypedSubtreeExecutor`/
`KeyedSubtreeExecutor` let a component-owned surface update without
rebuilding its parent. See [docs/features.md](docs/features.md) for the
full runtime and reconciliation contract.

## Examples and project checks

The optional [collaborative scratchpad](experiments/scratchpad/README.md)
combines a native Moxi panel with ymo replicas, a SQLite journal and Mojj
reductions. Run its standalone checks with matching sibling checkouts.
On macOS, [edit a formula in two windows](experiments/scratchpad/FORMULA.md)
with `pixi run --locked scratchpad-formula-live`. Disconnect the authors,
edit each copy, then reconnect and undo one author's change.

Run `pixi run build` to build the project and `pixi run test` for its test suite.

To run the supported authoring examples and checks, start with the
[authoring examples](examples/authoring/README.md):

```sh
python3 examples/authoring/run.py
pixi run --locked authoring-counter-build
./dist/moxi-authoring-counter
pixi run --locked authoring-workspace-build
./dist/moxi-authoring-workspace
```

On macOS, `pixi run --locked native-authoring` runs the native contract checks
with injected events. Set `MOXI_AUTHORING_OPEN_WINDOW=1` for the optional
attached-window smoke. These checks do not establish physical input, IME, human
usability, or rendering-performance acceptance.

To start a browser app, write a Mojo `Page` component and run `pixi run web-build <app-directory>` to produce a static site. The guide runs the same screen on macOS and compares the counter code in Moxi, React, Vue, Svelte, Solid and Marko. [Build a web app with Moxi](docs/moxi-on-the-web.md)

`pixi run demo` opens the Moxi Playground: search or filter the catalog, read
an example's overview/source, and mount its real component page in the same
window. `pixi run counter-demo` opens the interactive counter from the example
above; `pixi run plot-demo` renders the plotting library through the software
scene backend; `pixi run capability-bus-demo` opens a ten-step walkthrough
whose controls all go through a typed `CapabilityBus` handler; and
`pixi run interactive-fractal-demo` is a Metal-accelerated port of Xilem's
paint example. Run `pixi run web-fractal-demo` to serve it in a browser. The [browser benchmarks](docs/fractal-benchmarks.md#browser-throughput) and [native throughput comparison](docs/fractal-benchmarks.md#when-does-native-rendering-pay-off) include timings and reproduction steps. For the complete demo, benchmark, and packaging task list, see
[docs/demo-browser.md](docs/demo-browser.md) and
[docs/features.md](docs/features.md#demos).

`pixi run native-lifecycle` opens the macOS [two-window lifecycle workbench](docs/native-window-lifecycle.md): deep-row editing, native menus/sheets, row drag/drop, and close/reopen with retained independent models. Run `pixi run native-lifecycle-check` for ownership and automated AX assertions.

`pixi run data-workbench` opens a standalone numerical data workbench with
linked scatter/histogram views and a virtualized table. See
[the workbench guide](docs/data-workbench.md) for CSV limits, controls,
validation evidence, and performance measurements.

`pixi run workbench-release-gate` records the focused automated acceptance checks
and their logs. See [the release gate](docs/workbench-release-gate.md) for optional
package/benchmark checks and the separate manual checklist, and
[the external consumer milestone](docs/external-consumer-milestone.md) for the
next authoring and packaging exercise.

To build the distributable Pixi packages, run `pixi publish --target-dir
output/moxi` followed by `pixi publish --path packages/moxi_plot/pixi.toml
--target-dir output/moxi`; the workspace resolves `osx-arm64` and `linux-64`,
with `pixi run package-consumer` as the install-and-import smoke lane.

[![10-second Moxi Playground walkthrough](docs/moxi-capability-bus-walkthrough-10s.gif)](docs/moxi-capability-bus-walkthrough-10s.mp4)

The [force-directed graph example](examples/fdg/README.md) adds a native graph
explorer, an application-owned force solver, SVG export, and a Python launcher.
Run `pixi run fdg-demo` to build and open it. It runs in a separate window from
the Playground.

## Architecture

For new application code, the recommended surface is `moxi.authoring`: ordinary
model fields and methods declare controls through pure `render` methods, while
stable keys and typed owner/context routing preserve logical state through
changes. The lower-level `Component`/`App` lifecycle described here remains
available when an application needs direct view-tree control.

Views are Mojo values. A component owns application state and declares a view
tree. When an event requires a rebuild, `App` reconciles the new tree with
retained state. An event can also update retained output without a rebuild.

- Widget renderers consume `PaintCommands` through `Renderer`.
- `scene_from_paint()` translates supported commands to `Scene`. Metal and
  software implement `SceneRenderer`. Some controls translate to text alone.
- The [retained workbench](docs/layout-workbench.md) sends a `FramePacket`
  to a `FrameRenderer`. Its host owns the window and presents the result.

A Moxi button on macOS is a hit target in the Mojo layout tree and a paint
command drawn on a shared AppKit canvas. AppKit supplies the window and delivers
mouse and keyboard events. Some controls use deeper platform integration, such
as the native field editor for a focused single-line input. The provisional
Linux workbench shares the Mojo layout and event logic, with GTK4 for the
window and input, Cairo for drawing, and Pango for native paragraphs.

[ARCHITECTURE.md](ARCHITECTURE.md) documents the implemented contracts and
lifecycle in full. [SPEC.md](SPEC.md) is long-term design material and
includes ideas that are not implemented in this release.

### Styling a view tree

Set the application theme on the root. A container can supply a theme for
its subtree, including children added later. The closest theme supplies
the palette and control defaults. Each control keeps its recipe, so a
primary button stays primary when the palette changes.

For a screen built with the authoring API, pass the theme to its host. Mark
the primary action where the button is declared.

```mojo
# In Counter.render
ui.button("Increment", Self.increment, role=RecipeRole.primary())

# In main
var app = App(HandlerHost(Counter(), theme=light_theme()), Rect(0, 0, 320, 200))
```

Import `RecipeRole` and `light_theme` from `moxi`. The host keeps the theme
when it rebuilds the screen. Keyed authoring scopes group control identities.
To give a region its own palette, set a theme on its view container or mount a
component that supplies its own theme.

For a lower-level `ColumnView`, apply the theme and any local overrides directly.

```mojo
view.set_theme(light_theme())
view.set_theme_for(sidebar_id, dark_theme())
view.set_corner_radius(save_button_id, 8.0)
```

The radius applies only to that button. Its colors still follow the nearest
theme. Use `set_style(id, style)` to own the entire appearance of a node,
and `clear_theme_for(sidebar_id)` to resume inheriting the enclosing theme.
Ordinary buttons use a neutral surface. Use `primary_button` for the action
that should stand out.

To give an inspector its own action color while following light and dark mode,
import `ThemeOverride` from `moxi` and set only the colors it owns.

```mojo
var inspector = ThemeOverride(
    primary=Color(0.10, 0.28, 0.55, 1.0),
    primary_text=Color(1.0, 1.0, 1.0, 1.0),
)
view.set_theme_override_for(inspector_id, inspector)
view.set_theme(dark_theme())
```

Save keeps the inspector's blue fill and white text. Ordinary buttons, panel
colors, and typography follow the enclosing theme. Primary buttons and accent
badges consume `primary` and `primary_text`. Progress bars and sliders also use
`primary` for their value ink. The `primary_hover` and `accent` tokens can be
overridden independently for components that read them.

Nested overrides apply from parent to child. A complete theme starts a new
palette, and an override on the same node refines it. Each call to
`set_theme_override_for` replaces that node's previous override. Use
`clear_theme_override_for(id)` to remove just the override. A partial override
on a layout container leaves its background transparent unless decorated.

For a reusable authored component, pass `theme_override=inspector` to
`HandlerHost`. This applies the override to its root, including when mounted in
another view. The equivalent call on a component's `ColumnView` is
`set_theme_override_for(-1, inspector)`.

### Copying a visual style

Start with a preset and keep your edits together in the screen module. For
an analytical screen, the plot and its surrounding controls can share an accent.

```mojo
from moxi import Color, Rect, light_tokens, theme_from_tokens
from moxi_plot import PlotSpec, PlotView, altair_plot_theme

var look = altair_plot_theme()
look.mark = Color(0.10, 0.42, 0.46, 1)
look.interaction.selection = Color(0.74, 0.27, 0.08, 1)

var tokens = light_tokens()
tokens.colors.primary = look.mark
var controls = theme_from_tokens(tokens)  # Pass to HandlerHost(theme=controls).

var spec = PlotSpec("Response by dose")
var samples = spec.add_scatter("Samples", "x", "y", color=look.mark)
_ = spec.set_layer_size(samples, look.marker_diameter)
_ = spec.add_click_select(painted_circles=True, clear_on_double_click=True)
var chart = PlotView(spec, data, Rect(0, 0, 720, 360), theme=look)
```

The [plot preset](src/moxi_plot/plot_theme.mojo) holds the canvas, grid,
axis rules and labels, title style, marker diameters, and interaction colors.
The Altair preset spaces numeric ticks in powers of ten scaled by 1, 2, or 5.
Each layer owns its mark color so a chart can encode several series distinctly.
For SVG output, pass `circle_symbol_paths=True` to `SvgSceneRenderer` to match
Vega’s antialiasing on small circles. The view retains its theme when data or
specifications are replaced.
The [linked notebook](examples/linked_notebook/README.md) shows the preset
with Altair-style point selection. Selected circles grow in their original
layer order. Click a circle to replace the selection, Shift-click to toggle it,
or double-click to clear. The comparison script replays the same gestures in
Altair and the live notebook and saves paired screen grabs.

## Attribution

The capability-bus concept is credited to David Ash and was seeded from [The
Mythophor capability-bus article](https://www.mythophor.com/agent-ready-architecture-the-capability-bus-pattern/).
The Moxi implementation adapts that seed into an in-process UI policy
boundary; the full design note is in
[docs/capability-bus-design.md](docs/capability-bus-design.md).

## License

Moxi is available under the [MIT License](LICENSE).
