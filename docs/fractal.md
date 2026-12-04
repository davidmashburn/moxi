# Streaming fractal demo

The example, Playground, and WebAssembly host import `FractalState` from
`moxi_fractal`, available in a source checkout with `-I src`. Import previously
root-exported fractal types, presets, and benchmark fixtures from
`moxi_fractal`. For other implementation symbols formerly in `moxi.fractal`,
use `moxi_fractal.fractal`. Host painters implement the shared
`moxi.segment_canvas` contract.

## Switch between native and web

Choose a host by running its command from the repository root. Both commands
build the demo before launching it. Each host starts its own session, so to
compare a shape interactively, select the same preset, depth and colors in both.

| Host | Command | Where the demo opens |
| --- | --- | --- |
| Native macOS | `pixi run interactive-fractal-demo` | A standalone window using Metal when available, with an AppKit fallback. Close the window to quit. |
| WebAssembly | `pixi run web-fractal-demo` | Open the [local browser demo](http://127.0.0.1:8776/experiments/fractal-web/) in a browser with memory64 support. Keep the server running while you use it. Press Ctrl-C in its terminal to stop it. |

To run them side by side, use a separate terminal for each command. The native
demo is also available under **Interactive Line Fractal** in `pixi run demo`. The web build
currently requires the [pinned Apple Silicon toolchain](fractal-benchmarks.md#measurement-and-reproduction).

Both hosts open on Koch Curve at depth 5. To see one million colored lines,
open **Presets**, choose **Peano Serpent**, and enter **6** in the depth field. Open **Options** and enable **Random colors**.

To build a new browser app and compare its UI code with JavaScript frameworks, see [Using Moxi on the web](moxi-on-the-web.md).

### Where the UI lives

Edit `FractalState.build()` to change the UI on both platforms. It declares the
depth field, plus and minus buttons, guide and color checkboxes, status labels,
canvas and preset chooser. The chooser shows one family at a time. The same Mojo component handles their events
and paints the canvas. Rebuild with the command for your host and reload the
browser page after a web build. [Shared UI source](../src/moxi_fractal/fractal.mojo#L907)

| Follow an action | What Mojo owns on both platforms | What the browser host does |
| --- | --- | --- |
| Show the presets | Open Presets and choose Classic or Experimental. The active preset carries a check mark. [Preset grid](../src/moxi_fractal/fractal.mojo#L1008) | The Wasm entry builds the component and publishes its widgets. A generic adapter creates accessible HTML controls and keeps their DOM identities across updates. [Build entry](../experiments/fractal-web/browser.mojo#L247) · [DOM adapter](../native/hosts/moxi_web_view.mjs) |
| Increase the depth | The component handles a press on the plus button, increments its arbitrary-precision integer and restarts the render. [Control handler](../src/moxi_fractal/fractal.mojo#L1057) | The DOM supplies focus and keyboard or pointer activation. The host forwards the widget ID and action to the component. [Event entry](../experiments/fractal-web/browser.mojo#L260) |
| Drag a handle | The component picks the handle, edits the generator and restarts rendering during the drag. Its painter orders the preview, bitmap, guides and handles. [Drag handler](../src/moxi_fractal/fractal.mojo#L1163) · [Canvas painter](../src/moxi_fractal/fractal.mojo#L1523) | JavaScript captures the pointer, converts its position to canvas coordinates and schedules frames. The Canvas 2D adapter executes the Mojo painter's primitives and uploads the bitmap. [Frame loop](../experiments/fractal-web/demo.mjs) · [Painter bridge](../experiments/fractal-web/web_painter.mojo) |

HTML supplies a mount point and loading text. CSS and native browser controls
provide responsive layout, keyboard focus and text editing. The DOM adapter
currently supports the containers, labels, buttons, text fields, checkboxes
and canvas used here. [Page shell](../experiments/fractal-web/index.html) ·
[Host styles](../experiments/fractal-web/style.css)

To compare the shared UI declarations with the browser widget adapter in Bygone:

```sh
bygone --diff src/moxi_fractal/fractal.mojo native/hosts/moxi_web_view.mjs
```

## How rendering works

Depth accepts nonnegative decimal integers of arbitrary length. The plus and
minus controls operate on the full value. Each branch draws its current segment
once it reaches the requested depth or measures less than one pixel on the
920×620 raster. A segment exactly one pixel long can still subdivide. Shorter
branches can finish before their neighbors. Generators whose segments stay
large can still produce arbitrarily many lines or take a long time to finish.

The cursor keeps an active segment, decimal counters, and the active path.
Consecutive levels that select the same child share one branch index and a
repeat count. A fixed 256-entry ancestor ring lets adjacent leaves reuse their
shared path. When the needed ancestor falls outside the ring, the cursor
replays from the root. Native hosts allow four milliseconds of compute per
frame, checking time between small batches of transforms.

Completed leaves accumulate in a fixed 920×620 RGBA image (2,281,600 bytes).
AppKit and Metal present bounded copies of this image. A small coarse preview
keeps editing useful before the first terminal segment arrives. Each drag movement
refreshes the preview and restarts rendering for the new geometry. Frame ticks
continue refining the curve while the pointer is held and after release.
Changing depth, a preset, geometry, or coloring discards the old job immediately.
Set depth to zero or reset the example to replace a practically endless job.

The Playground currently executes in the host process. Cooperative scheduling
and bounded output storage protect this workload; this is not an operating
system sandbox or a general guarantee for arbitrary user code. Input text and
generator size still consume memory, and finite hardware cannot accept
literally unlimited input. Geometry uses Float32 coordinates. Unrepresentable leaves
are skipped with a float overflow status.

Bitmap scene commands currently render through the AppKit and Metal adapters.
The portable canvas adapter counts them as unsupported fallbacks; software
and SVG output do not include the bitmap.

`tests/fractal_numerics.mojo` checks arbitrary decimal counters, huge-depth
cancellation, independent leaf-order/geometry oracles for every preset, and
finite raster clipping. `tests/fractal.mojo` checks pixel-limited completion and
bounded preview behavior. `pixi run bitmap-test` checks
native and Metal bitmap presentation. Historical renderer measurements in
[performance.md](performance.md) predate this streaming implementation.

<a id="when-does-native-rendering-pay-off"></a>
<a id="method-and-limits"></a>
<a id="reproduce-on-macos"></a>
<a id="browser-throughput"></a>
<a id="cost-of-updating-the-browser-controls"></a>
<a id="did-sharing-the-ui-change-rendering-speed"></a>
<a id="what-changed-during-measurement"></a>
<a id="measurement-and-reproduction"></a>

## Benchmarks

The [fractal benchmark report](fractal-benchmarks.md) compares native and browser rendering with the original JavaScript demo. It includes [browser control and Reset timings](fractal-benchmarks.md#cost-of-updating-the-browser-controls), raw samples and reproduction commands.
