# Using Moxi on the web

The line fractal demo defines its controls, event handlers and drawing logic once in Mojo. On macOS, Moxi opens a native window. In a browser, the same component runs locally as WebAssembly (Wasm). JavaScript turns its control declarations into HTML elements and presents its drawing on a canvas. The browser integration is experimental. Porting another component still requires a Wasm entry point and a JavaScript host. [Shared component](../src/moxi/fractal.mojo) · [Browser entry point](../experiments/fractal-web/browser.mojo)

## Run the same UI on both hosts

Building currently requires Apple Silicon. Run `pixi install` from the repository root and use the pinned Mojo 1.1.0 (`8189361e`), Apple Clang 21.0.0 (`clang-2100.3.34.2`) and LLD 24.0.0 toolchain. The script compiles Mojo to LLVM IR, retargets it and links a Wasm module. Only the build machine needs those tools. To run the result, the browser must support WebAssembly memory64. [Toolchain and reproduction notes](fractal.md#measurement-and-reproduction)

| Target | Command | What to do |
| --- | --- | --- |
| Browser | `pixi run web-fractal-demo` | Open [Line fractal](http://127.0.0.1:8776/experiments/fractal-web/). Leave the server running. |
| macOS | `pixi run interactive-fractal-demo` | Use a second terminal to open the native window alongside the browser. |

Both start on Koch Curve at depth 5. Open **Options** in each and toggle **Show guides**. The guides disappear while the fractal stays visible. For a heavier workload, open **Presets**, choose **Peano Serpent** and set depth to **6**. Reopen **Options** and turn on **Random colors**. That draws one million lines. [Demo and benchmark instructions](fractal.md)

## Make a change once

The checkbox gets its caption, ID and checked state from `FractalState.build()`. Its click reaches `FractalState.update()` on both hosts. [Checkbox declaration](../src/moxi/fractal.mojo#L1055) · [Activation handler](../src/moxi/fractal.mojo#L1202)

```mojo
# build
root.add_checkbox_to(options, FRACTAL_GUIDES_ID, "Show guides", self.show_guides, 32)

# update
if event.target == FRACTAL_GUIDES_ID and _is_activation(event):
    self.show_guides = not self.show_guides
    return True
```

Try changing the caption to `"Show generator guides"` and keeping its ID. Close the native demo, stop the web server with Ctrl-C, and rerun the two commands. Reload the browser and open **Options** in each demo. Both controls have the new caption, and both still toggle the guides because the handler receives the same ID. A permanent rename should also update the browser check that locates the checkbox by its accessible name. [Browser interaction check](../experiments/fractal-web/browser-check.mjs)

## Where the implementations differ

| Responsibility | Native fractal | Browser fractal |
| --- | --- | --- |
| Controls and state | `App[FractalState]` runs the component. | The Wasm entry holds a `FractalState` and calls the same `build` and `update` methods. JavaScript receives the widget tree, including IDs, captions and checked state. |
| Layout and editing | Moxi lays out retained controls. AppKit hosts the window and native text editing. | The adapter uses HTML controls and CSS flex/grid. It reuses matching IDs and kinds, preserving focus and selection on ordinary refreshes. The browser computes layout and handles text composition. |
| Input and drawing | The native event loop delivers input. The canvas uses Metal when available and has an AppKit fallback. | JavaScript forwards widget events and pointer coordinates, requests animation frames, and gives Wasm batches of work. The same Mojo canvas methods handle the gesture and produce the image and guides. Canvas 2D presents them. |

To trace a click or a frame, start with the host entry for your target. Files ending in `.mjs` are JavaScript modules. [Native entry](../examples/interactive_fractal.mojo) · [Browser event and frame loop](../experiments/fractal-web/demo.mjs) · [DOM and Canvas adapters](../native/hosts/moxi_web_view.mjs)

### Bringing another component to the browser

The fractal starts from a `Component` whose `build()` returns a `ColumnView`. A desktop screen written with the higher-level `moxi.authoring.UI` would need a runner for that API or an adaptation to `ColumnView`. [Authoring contracts](authoring/comparisons.md)

Take a component that returns a label, a button and a text field in a `ColumnView`. The existing DOM adapter supports all three. You can reuse the Mojo component if its dependencies also work in Wasm. For example, the build rejects unsupported host-specific instructions, and the loader checks the imports the module requires. [Retargeting checks](../experiments/browser-moxi/retarget.py) · [Loader](../experiments/fractal-web/runtime.mjs)

1. **Expose the component to JavaScript.** Adapt the fractal's Mojo entry point to create and dispose your state. Its `moxi_widgets` export calls `build()` with the viewport size and passes the result to `publish_widgets`. Its `moxi_widget_event` export validates the control ID and event kind, converts a press or edited text to a Moxi event, then calls `update()`. The fractal's paint and work-batch exports serve its canvas. [Mojo entry point](../experiments/fractal-web/browser.mojo#L247) · [Widget publisher](../experiments/shared/web_view.mojo)
2. **Link and load it.** Point the build script at your Mojo entry and list your exports. Adapt the JavaScript loader to supply the imports and call those exports. Mount a `MoxiWidgetView` on your page, forward its events to the instance, and refresh its widget snapshot after an edit. The fractal host also handles resize and releases the instance on page disposal. Serve the HTML, CSS, modules and built Wasm over HTTP with their relative paths intact. [Build script](../experiments/fractal-web/build.sh) · [Loader](../experiments/fractal-web/runtime.mjs) · [Page setup](../experiments/fractal-web/demo.mjs)
3. **Check the widget and its interactions.** The adapter handles labels, buttons, single-line text inputs, checkboxes, canvases, rows, columns and grids. It displays portal contents in a flex container. The desktop portal’s clipping and scroll state do not carry over. A desktop slider would need an HTML control, its range and value in the published data, and an event mapping back to Mojo. Check its accessible name, keyboard operation and focus across refreshes. For the fractal, run `bash experiments/fractal-web/check.sh` after building for native/Wasm pixel and lifecycle checks. Use the browser check for editing, dragging and narrow layouts. [DOM adapter](../native/hosts/moxi_web_view.mjs) · [Browser check setup](fractal.md#measurement-and-reproduction)

There is also a scene-based route. The force-directed graph runs `App[GraphApp]` in Wasm and sends SVG plus an accessibility snapshot to the browser. Use that example to port a scene that Moxi already lays out and paints. Use the fractal example when the browser should own individual HTML controls. [Graph runtime and supported operations](browser-moxi-runtime.md)

## How Moxi compares with JavaScript frameworks

When a user toggles the checkbox, how does the new checked state reach the page?

| Tool | How the change reaches the DOM |
| --- | --- |
| Moxi fractal | A Mojo event changes a field. The host asks for a new widget snapshot. JavaScript checks it against retained elements and skips unchanged properties. [Event loop](../experiments/fractal-web/demo.mjs) |
| React | A state setter queues a render. React calls components to calculate the next UI and commits the necessary DOM changes. [Render and commit](https://react.dev/learn/render-and-commit) |
| Vue | A template can read a reactive value such as a ref. Changing it triggers a render effect. Vue patches the DOM using its compiled template and virtual DOM. [Rendering mechanism](https://vuejs.org/guide/extras/rendering-mechanism.html) |
| Svelte | Declare the value with `$state` and read it in the template. Svelte compiles the component so the UI responds when the value changes. [Svelte state](https://svelte.dev/docs/svelte/$state) |
| Solid | Read a signal in a JSX expression. Writing the signal reruns the computations that subscribed to it, including the binding for that control. [Signals tutorial](https://docs.solidjs.com/tutorial/signals/) |

Consider Moxi when a desktop app and a browser app need the same Mojo behavior. The fractal shares both its controls and its renderer, and processes thousands of transforms per Wasm call. For a browser-only form or content site, a JavaScript framework lets you author HTML elements directly and use browser libraries without extending Moxi's widget bridge.

### What the fractal measurements tell you

In headless Chrome on an Apple M4, Moxi drew the million-line Peano preset through canvas submission in **137.2 ms**. It rasterized into a pixel buffer in Wasm and submitted the buffer once. The original JavaScript iterator stroked each line with Canvas 2D and took **993.9 ms**. The antialiasing also differs. That timer excludes widget updates and frame scheduling. [Renderer benchmark](fractal.md#browser-throughput)

Before the collapsible preset picker shipped, a second test kept the Wasm renderer fixed and timed an actual Reset click through completion, including scheduled frames and progress updates. The median was **787 ms** with the shared Moxi UI and **768 ms** with the hand-written web panel. The faster panel varied across batches. [Renderer and interaction measurements](fractal.md#did-sharing-the-ui-change-rendering-speed)

A progress-label update in that earlier panel isolates the cost of sharing controls. Building the Mojo view, publishing 48 widgets and reconciling them took **78.5 µs**. Reconciling a prebuilt snapshot in JavaScript took **7.5 µs**. Assigning a precomputed string to a known label took **0.105 µs**. Those timings exclude browser layout and painting. None of these runs measured React, Vue, Svelte or Solid. [Widget benchmark and methodology](fractal.md#cost-of-updating-the-browser-controls)
