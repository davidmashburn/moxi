# Actual Moxi browser runtime experiment

This experiment compiles two applications. The authoring Counter uses the
existing `Screen` and `HandlerHost`. The original P01 demo uses the FDG `App[GraphApp]`, solver, Moxi event
dispatch, view/paint pipeline, SVG renderer, and accessibility snapshot to
Wasm64. JavaScript supplies runtime imports and connects the existing
`MoxiWebHost`; it does not implement the graph solver or scene.

The [shipped contract and measured limits](../../docs/browser-moxi-runtime.md)
describe the original FDG subset. The mount and ABI below extend that experiment. This is **not** an official Mojo web target.
The earlier independent solver probe in `experiments/browser-execution` remains
separate and unchanged; this experiment can run without that directory.

## Build and check

Run from the repository root on Apple Silicon. Start with Pixi (tested with
0.81.0), Node, Python 3 and Apple Command Line Tools installed. The locked
Canvas dependency requires the repository's build backend override. Keep it
exported for the build as well as the install. Check the Clang version below
before building. On the tested Mac the Xcode default was a different version.

```sh
export PIXI_BUILD_BACKEND_OVERRIDE="pixi-build-mojo=$PWD/scripts/canvas-build-backend"
export PATH="/Library/Developer/CommandLineTools/usr/bin:$PATH"
clang --version
pixi install --locked
bash experiments/browser-moxi/build.sh > /tmp/moxi-p01-build.log 2>&1
cat experiments/browser-moxi/dist/counter-check.json
cat experiments/browser-moxi/dist/check.json
cat experiments/browser-moxi/dist/runtime-check.json
```

Required tools are Mojo `1.1.0 (8189361e)`, Apple Clang
`21.0.0 (clang-2100.3.34.2)`, LLD `24.0.0`, Python 3, and a memory64-capable
Node (validated with `26.10.0`). `build.sh` refuses unvalidated compiler versions.
It records the direct-target failure separately, emits host LLVM, audits and
retargets it, links the actual application, generates independent native
fixtures, and runs runtime and application checks. Artifacts are in ignored
`dist/`; compiler-target logs remain available even when the direct target fails.

To reuse an already installed identical environment, set
`MOXI_PIXI_MANIFEST=/absolute/path/to/other/moxi/pixi.toml`. The script still
compiles this checkout's sources. No installation or source copy into the
other checkout is needed.

The default builds both examples. `bash experiments/browser-moxi/build.sh counter`
or `bash experiments/browser-moxi/build.sh fdg` selects one. A second argument
chooses an artifact directory, e.g. `build.sh all /tmp/moxi-build`. Serve the
default `dist/` for the pages and browser checks below. If Xcode has a different
Clang, prepend `/Library/Developer/CommandLineTools/usr/bin` to PATH only if
that installation has the pinned version. In an existing activated environment,
`MOXI_TOOLCHAIN_BIN` can point directly to its bin directory containing Mojo
and LLD, skipping Pixi environment resolution. Compiler checks still apply.

## Embed a Counter

Start the loopback server below and open `counter.html` beside the graph page.
Click **Increment**, then press Enter and Space. The expected counts are 1, 2
and 3. The [Counter model](../../src/moxi_demo/authoring_examples/counter.mojo)
binds the method in the normal authoring API:

```mojo
def increment(mut self):
    self.count += 1

def render(self, mut ui: UI[Self]):
    ui.label("Running total")
    ui.label("Count: " + String(self.count))
    ui.button("Increment", Self.increment, role=RecipeRole.primary())
```

The [adapter](counter/adapter.mojo) selects `HandlerHost[Counter]`, constructs
`App(Model(Counter()), bounds)`, dispatches to the app, and converts its paint
commands to a scene. It requests no optional capabilities. The build selects
one adapter at compile time via the Mojo import path. Only FDG appends extra
exports to the common entry module. A minimal embedding beside these examples is:

```html
<div id="total" style="width:100%;min-width:320px;height:320px"></div>
<script type="module">
  import {mountMoxi} from './moxi-browser.mjs';
  const controller = new AbortController();
  const view = await mountMoxi(document.querySelector('#total'), {
    module: './dist/counter.wasm',
    signal: controller.signal,
    onError(error) { console.error(error); },
  });
  // Call view.dispose() when removing the component.
  addEventListener('pagehide', () => view.dispose(), {once:true});
</script>
```

Use trusted local builds only. The module supplies markup for SVG presentation.
The mount owns a child surface, listeners, observer, animation and runtime.
It rejects startup errors, including an abort during fetch or compilation.
After resolution the signal has no effect. `dispose()` is idempotent and should
also be called after detaching a target. A later failure stops dispatch, cleans
up, and calls `onError` once. A trap invalidates the entire module. Remount with
a fresh instance. The advanced FDG demo calls `mountRuntime(target, runtime,
options)` for two views sharing one caller-owned runtime and handle registry.
Each view releases its own app. Runtime disposal tears down both views.

### Change the Counter without editing shared sources

After the default build, make a separate model under ignored `dist/`. Change
the first label and the method body. Keep the button and count label formats
used by the native/Wasm checks. The model override applies to both compilers.
The step is an independent test expectation and never enters the app.

```sh
demo=experiments/browser-moxi
model="$PWD/$demo/dist/pairs.mojo"
sed -e 's/Running total/Pair total/' -e 's/count += 1/count += 2/' \
  src/moxi_demo/authoring_examples/counter.mojo > "$model"
MOXI_COUNTER_MODEL="$model" MOXI_COUNTER_STEP=2 bash "$demo/build.sh" counter
```

Reload `counter.html` on the loopback server below. Look for **Pair total**
inside the rendered surface. Click Increment, then press Enter and Space.
The counts should be 0 → 2 → 4 → 6. To automate this with the Playwright
environment below, run `MOXI_COUNTER_MODEL="$model" MOXI_COUNTER_LABEL="Pair total" node "$demo/mount-check.mjs"`.
Run `bash "$demo/build.sh" counter` without overrides and reload to return to
the original model. The graph module is unchanged. This exercise verifies the
build and interaction path. Human authoring comfort remains untested.

### Experimental application ABI v1

- `moxi_abi_version()` must return 1. Required operations are create, destroy,
  event, resize, render, status and capabilities. The JS loader checks exports
  and rejects unknown capability bits. Pointer, key, semantic press and SVG
  are common. Optional bits are basic text (1), wheel (2), animation (4) and
  graph input/tools/inspection (8). Counter declares 0 and FDG declares 15.
  `moxi_status(handle)` reports pending presentation (1), animation demand (2)
  and a change from the last dispatch (4). Existing event and rejection codes
  are preserved. The browser treats a changed key or wheel dispatch as handled.
- Omit `initial` for Counter or the sample graph (create selector 1). FDG also
  accepts `initial: {groups:[0,1],links:[[0,1,1]]}` (selector 0). Up to 256
  nonnegative signed 32-bit groups name nodes by index, with up to 1,024
  [source, target, weight] links. Endpoints must exist and weights must be
  finite in [0, 1000000]. The host snapshots validated arrays for synchronous
  scalar imports during creation. There is no JSON decoder in Wasm.
- Each module has at most eight live apps and 64 MiB memory. Each surface
  needs 320–4096 CSS pixels per side. Zero-sized targets defer layout. Size
  the container explicitly and avoid CSS transforms. Layout and SVG share
  integer CSS pixels independent of device scale. Hidden documents or
  zero-sized surfaces suspend animation. FDG advances one fixed step per tick.
- Desktop pointer, basic keyboard and FDG search support single printable
  keys, selection and deletion. Text input and retained search are bounded
  to 512 UTF-8 bytes. No IME, clipboard integration, native widget chrome,
  caret/selection appearance, multitouch or SVG file export is promised.
  Semantics are an accessibility projection, without human usability evidence.
  Memory64 is required. Only use engines verified against your build.
- This remains a pinned LLVM retargeting experiment. The HandlerHost assertion
  path calls `exit(1)`. The audited converter lowers that exact call to a Wasm
  trap and rejects other exit signatures. No host process exit is imported.

## Run and reproduce the screenshots

In one terminal:

```sh
python3 experiments/browser-moxi/serve.py --port 8765
```

Open [FDG](http://127.0.0.1:8765/experiments/browser-moxi/) and
[Counter](http://127.0.0.1:8765/experiments/browser-moxi/counter.html) in a
memory64-capable browser. Both FDG panes start paused after 100 actual solver steps and Fit.
Select and drag a node, drag empty canvas to pan, wheel to zoom, and use arrows
to change selection. Each graph has a menu. Choose **Find a node**, type
`node-12` in the Moxi field and press Enter. **Simulation** controls playback
and repulsion. **Display options** controls fit, labels and neighbors.
Open **Runtime controls and verification** below the graphs to resize, dispose
or recreate A. Verify runs the same native parity/lifecycle fixture
inside a separate Wasm module. `?unsupported` forces a clearly labeled feature
failure, not a successful fallback.

For deterministic captures and assertions, install the optional automation tool
outside the repository, then run against that server:

```sh
npm install --prefix /tmp/moxi-p01-tools playwright@1.65.2 --ignore-scripts
export MOXI_EVIDENCE_DIR="$PWD/experiments/browser-moxi/dist/chrome"
export MOXI_PLAYWRIGHT_MODULE=/tmp/moxi-p01-tools/node_modules/playwright/index.mjs
export MOXI_CHROME='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
node experiments/browser-moxi/browser-check.mjs > /tmp/moxi-p01-browser-check.log 2>&1
node experiments/browser-moxi/mount-check.mjs
```

`MOXI_CHROME` selects an installed Chrome executable; without it, Playwright
requires its separately installed Chromium. `MOXI_DEMO_URL` can override the
loopback URL. Automation launches a fresh headless profile, not the user's
logged-in browser. Captures use 1440×1100 CSS pixels at scale 1 and include the
full document. Assertions inspect actual Mojo state after real browser inputs.

Open `$MOXI_EVIDENCE_DIR/index.html` for the fresh self-contained slideshow.
The [gallery index](../../artifacts/demo-slideshows/index.md) links to the
[earlier capture](../../artifacts/demo-slideshows/browser-fdg/index.html).
The mount check records native Counter parity, a two-surface page at scale 2,
startup failures, cancellation, poisoning and recovery in `mount.json`.
The eight FDG PNGs, raw `paint-trace.json`, manifest and evidence JSON stay
alongside it in the ignored output directory. The script records
the base source revision plus working-source and Wasm hashes; uncommitted
implementation evidence is labeled explicitly rather than assigned a fake
commit. See the [capture notes](../../artifacts/demo-slideshows/browser-fdg/README.md)
for the collaborative-preview fallback and each scenario.

### Firefox and WebKit replay

`engine-check.mjs` checks the **normal interactive FDG app**, separately from
the earlier solver probe and Chrome's `browser-check.mjs`. It never writes to
the original Chrome gallery and does not require Chrome CDP paint tracing.
Install Playwright outside this repository and install its matching browser:

```sh
npm install --prefix /tmp/moxi-p01-engines playwright@1.65.2 --ignore-scripts
node /tmp/moxi-p01-engines/node_modules/playwright/cli.js install firefox webkit
# Build first, then start serve.py as above. Run once for each engine:
export MOXI_PLAYWRIGHT_MODULE=/tmp/moxi-p01-engines/node_modules/playwright/index.mjs
export MOXI_BROWSER_ENGINE=webkit
node experiments/browser-moxi/engine-check.mjs
MOXI_EVIDENCE_DIR="$PWD/experiments/browser-moxi/dist/$MOXI_BROWSER_ENGINE" \
  node experiments/browser-moxi/mount-check.mjs
```

The mount check uses the same engine selection. It tracks listener registration,
removal and abort signals on the test page. Chromium also checks the retired
surface and document with CDP. Document visibility is simulated separately
from actually hiding and revealing a surface. Use a fresh shell or unset
`MOXI_BROWSER_ENGINE` before returning to Chromium.

Repeat with `MOXI_BROWSER_ENGINE=firefox` where memory64 is available. Use `install --with-deps firefox`
when Linux system dependencies are missing. `MOXI_BROWSER_EXECUTABLE` optionally
selects a matching cached engine; mismatched Playwright/browser revisions can
fail before app navigation. Both engines use fresh headless contexts with no
custom flags or preferences. No logged-in user profile is opened.

`MOXI_DEMO_URL` must be a loopback normal URL, without `?unsupported`.
`MOXI_ENGINE_OUTPUT` overrides the default ignored `dist/engines/<engine>`
directory. Results include source/Wasm hashes, served-source identity checks,
engine version, viewport, scenario assertions and full-page PNGs. Keep raw
results private until reviewed: launch exceptions can contain local paths.
For a read-only container export without Git metadata, `MOXI_SOURCE_REVISION`
may name the full source SHA explicitly; results label this as asserted
provenance. Compare every recorded source hash and the Wasm hash with the host
checkout before relying on that run.

The replay checks pointer/keyboard selection, drag/release, pan/wheel zoom,
resize, real Resume/Pause/Reheat frames, typed Moxi search, independent state,
dispose/recreate/stale handles, native parity/lifecycle and reload. It always
checks the documented `?unsupported` path separately. A natural lack of
memory64 is reported as `unavailable`, with no interaction success claimed;
an unexpected app failure or harness launch failure exits nonzero. WebKit
automation does **not** establish Safari coverage. See the
[dated P01 alternate-engine evidence](evidence/alternate-engines-2026-11-26/README.md).

## Files and integration

- `browser.mojo`: bounded exported application ABI, input validation, lifecycle,
  Moxi scene and semantics transfer.
- `runtime.mjs`: handle registry, bounded allocator, audited imports, feature
  gate, trap poisoning, and JS owners.
- `../../native/hosts/web-shared/retarget.py`, `test_retarget.py`, `runtime-check.mjs`: narrow IR conversion
  and independent executable tests of the new compiler/runtime operations.
- `native.mojo`, `verify.mjs`, `check.mjs`: independent native oracle and the
  same state/render/lifecycle checks in Node and browsers.
- `demo.mjs`, `index.html`, `browser-check.mjs`: actual host wiring, interactions,
  measurement, and reproducible captures.

No core, native host, FDG, notebook, or server transport code is changed. Reuse
commits `ea99901` and `d642bff` can be integrated independently; this does not
overwrite their probes or supersede their independent measurements.
