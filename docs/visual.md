# Moxi visual documentation

The wx-style showcase remains the component-level visual acceptance surface.
The full Moxi Playground is the repository's workbench acceptance surface: it
deliberately exposes the catalog, source/task metadata, real embedded
component pages, editable live reload, and standalone plot/rendering/text
entrypoints in one native AppKit window.

Run the browser with:

```sh
pixi run demo-browser
```

`pixi run demo` is the default alias for the same browser; use
`pixi run hello-window-demo` for the minimal renderer-only window.

The browser interaction model and catalog policy are documented in
[demo-browser.md](demo-browser.md).

Every catalog entry is mounted in the browser through a real component. Scene
and plot entries declare a canvas and send their renderer-neutral scene to the
active host renderer in that same window. The `Editable Live Component`
entry shares a session-local draft of `examples/editable_showcase.mojo` between
its Source and Demo tabs. Run rebuilds the draft into the existing canvas;
Revert restores and rebuilds the original source. Neither action writes the
example file. See the [editable scene workflow](demo-browser.md#editable-scene-source).
Standalone tasks remain available as companion commands from the terminal.

Inspect the component-level showcase separately with:

```sh
pixi run wx-style-demo
```

The source-controlled [showcase reference](wx-style-showcase.svg) records the
intended composition and labels the behavior that should be visible when the
demo runs. The [advanced reference](wx-style-advanced.svg) records the catalog,
scrolling, native-image, and scene-rendering surface. These references use
representative post-interaction states so the pending approval path,
determinate progress, and stateful controls are visible together:

![Moxi wx-style showcase reference](wx-style-showcase.svg)

![Moxi advanced catalog reference](wx-style-advanced.svg)

- Frame → Panel → vertical and horizontal BoxSizer-like containers.
- A text field, checkbox, determinate progress indicator, and routed actions.
- Slider, switch, radio, combo, list, table, tree, menu, dialog, tabs, canvas,
  separator, and image/resource descriptors in the shared catalog surface.
- Automatic root/linear overflow viewports plus an explicit clipped portal,
  with persistent scroll state and fixed/variable-extent visible-range math.
- A deterministic software scene surface covering basic shapes, gradients,
  clipping, opacity layers, and transforms.
- A source-controlled software golden corpus covering theme states, mixed
  text/fallback metadata, nested clipping/scrolling, accessibility focus, and
  the plot gallery. `pixi run visual-check` renders the corpus through
  `SoftwareSceneRenderer.ppm()` and compares the PPM pixels and checksums
  exactly; intentional changes use `MOXI_UPDATE_GOLDENS=1`.
- Backend, text-layout, rich-text, conversation, and capability status.
- The blocked `Agent reset` request followed by the trusted `Approve reset`
  action.
- The typed embedded counter component and the explanatory event-flow copy.

The post-0.5 visual surfaces use the same scene contract:

The plotting API and its current renderer/host limits are described in
[plotting.md](plotting.md).

- `pixi run plot-demo` renders the first plotting library slice through the
  deterministic software scene path.
- `pixi run demo-browser` mounts `Plot Scene` and `Plot Gallery` as live
  component-owned canvases with hover, click/keyboard selection, pan/zoom,
  brush, lasso, mark toggling, and a reactive stream toolbar.
- `pixi run plot-gallery` exercises the supported declarative plot surface;
  its headless replay covers the same interactions, linked selection, and a
  source refresh; the [gallery reference](plot-gallery.svg) shows its two
  facet panels, layered line/dot marks, categorical color, and size variation.
- The [statistical gallery reference](plot-analytics.svg) records the current
  histogram/density, box, heatmap, regression, and linked-selection slice.
  `pixi run plot-analytics-benchmark` exercises the same recipes from the
  shared typed fixture.
- `pixi run plot-svg` serializes that plot as browser-compatible SVG, which is
  the current Web-target visual export surface.
- `pixi run metal-window-demo-build` compiles the experimental native Metal
  window; launch the resulting binary on macOS to inspect Retina-aware
  CAMetalLayer presentation.

The Web host has a separate lifecycle gate:
`pixi run browser-check` serves `native/web/host_demo.html` and its module on a
fresh ephemeral port, verifies the readiness marker and Canvas metadata,
replays pointer/wheel input through `MoxiWebHost`, checks the generated ARIA
attributes, and tears down both host and server. The served page publishes
`window.__MOXI_HOST_READY__` and `window.__MOXI_HOST_STATE__` for a real-browser
smoke check; this harness does not claim that a Mojo Web package runtime ships.

These SVGs are deterministic design references. The offscreen native scene has
a checked-in tolerance/mask policy:
`pixi run native-screenshot-check` captures Metal pixels, compares them with
the software oracle, and writes `dist/native-artifacts/native-scene-report.json`
alongside the PPM capture. The CoreText region is explicitly masked because
font metrics, texture filtering, scale factor, and GPU color space are
platform output. Visible AppKit screenshots should still be captured on macOS
after launching the demo, because window chrome and accessibility behavior are
also host output. The headless counterpart is covered by
`tests/wx_style.mojo`, `tests/wx_advanced.mojo`,
`tests/scene_renderer.mojo`, `tests/golden_render.mojo`, and
`tests/package_consumer.mojo`. The SVGs are checked as well-formed XML by
`pixi run check`. On a mismatch, `visual_check.sh` writes actual, expected,
and diff PPM artifacts under `dist/visual-artifacts/` for CI review.
