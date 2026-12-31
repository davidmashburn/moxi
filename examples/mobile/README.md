# Portable demos

[Read the demos one at a time](SOURCE_GUIDE.md) for a source walkthrough and an experiment for each build.

Each directory defines one `application.mojo` entry point shared by iOS,
Mac Catalyst, native Android and the browser. Desktop lessons stay in `src/moxi_demo/` and `examples/`; the
demo browser catalog in `src/moxi_demo/demo_entry.mojo` is the metadata source
for names, summaries, and `pixi` tasks on macOS.

## Listing build targets

All portable app ids, bundle metadata, and output subdirectories live in one
registry:

```sh
bash -c 'source scripts/ios_app_registry.sh && ios_app_all_ids'
```

`pixi run ios-build` usage strings come from the same file (`ios_app_usage_suffix`).

| Count | Role |
| --- | --- |
| 28 | Desktop catalog entries (each maps to one portable id below) |
| 2 | Legacy-only hosts (`spring`, `counter`) — not separate catalog rows |
| 1 | Moxi Ink (`vector-editor`) |
| **31** | Total `pixi run ios-build <id> simulator` targets |

## Android and browser builds

From the repository root, select any registry ID. Omitting the ID selects Ink.

```sh
pixi run bash scripts/build_hosted_android.sh form
bash scripts/test_hosted_android.sh --package-only form
ANDROID_SERIAL=emulator-5554 bash scripts/test_hosted_android.sh form
pixi run bash scripts/build_hosted_web.sh form
```

The Android build needs JDK 17, SDK platform 36, build tools 36.0.0 and NDK
28.2.13676358. Set `ANDROID_HOME` and `ANDROID_NDK_HOME` for custom paths.
Install the debug APK on an ARM64 device running API 30 or later. The test
script verifies signing, alignment, native entry points and absence of a web
runtime. Its device check runs the APK's code in a disposable application.
It refuses to replace an existing install of that test application.

The web build needs Python 3, Clang with wasm64 support, and LLD. Open the
self-contained HTML file in a browser with WebAssembly memory64 support.
Find both builds under `output/hosted/<id>/` as `android/MoxiHost.apk` and
`web/index.html`. Ink retains `output/vector/` and the APK name `MoxiInk.apk`.

To exercise all web entries, build each ID and run both Playwright suites
in an environment with Python Playwright and the selected browser installed.

```sh
source scripts/ios_app_registry.sh
for id in $(ios_app_all_ids); do pixi run bash scripts/build_hosted_web.sh "$id" || break; done
python3 tests/hosted_catalog_web.py --engine chrome
python3 tests/vector_web.py --engine chrome
```

Repeat with `--engine webkit` to check WebKit. The catalog suite verifies
a painted frame per demo, both counters, Unicode form submission, axis
editing and a downloaded SVG. Ink has separate pen, journal and export checks.

Android uses native views, canvas drawing and a linked Mojo library. The
browser uses Canvas 2D, DOM controls and WebAssembly. On these hosts the
shaping lessons show estimates, the accelerated scene uses vector primitives,
and the formula lesson edits axis notation with a parsed preview. They do
not exercise CoreText, HarfBuzz, Metal or the full math typesetter. Live
compilation requires a desktop host that provides it.

## iOS and Mac Catalyst builds

From the repo root (locked Pixi env, Xcode, arm64 iOS Simulator SDK):

```sh
pixi run ios-build <app-id> simulator
```

Default `<app-id>` is `spring`. Mac Catalyst (Apple silicon):

```sh
pixi run ios-build <app-id> mac
```

Ripple Tank / Metal Window shares one bundle id; touch vs desktop layout:

```sh
pixi run ios-build ripple simulator          # touch (default)
pixi run ios-build ripple simulator desktop  # desktop layout in simulator
pixi run ios-build ripple mac desktop        # Catalyst desktop layout
```

Install on a booted simulator:

```sh
xcrun simctl install booted output/ios-host-sim/<subdir>/MoxiHost.app
xcrun simctl launch booted <bundle-id>
```

Bundle paths and IDs are resolved by `scripts/ios_app_registry.sh` (for example
`hello-window` → `output/ios-host-sim/hello-window/MoxiHost.app`,
`org.moxi.hello-window`).

### macOS desktop equivalents

| Portable id | Desktop catalog / task | Notes |
| --- | --- | --- |
| `spring` | — | Spring study only on portable hosts |
| `counter` | — | Imperative counter (not catalog Counter) |
| `authoring-counter` | Counter · `counter-demo` | Catalog authoring counter |
| `ripple` | Metal Window · `metal-window-demo` | Same `ripple_app` / tank as desktop Metal window |
| `editable-showcase` | Editable Live Component · `live-script-demo` | Shared lesson model; **live script edits on iOS need rebuild** |
| `theme` | Theme & Recipe · `theme-showcase-demo` | |
| `form` | Form · `form-demo` | |
| *(other ids)* | Same slug as directory · `*-demo` or catalog task | See `ios_app_id_for_catalog_task` in the registry |

Regression: `pixi run demo-catalog-check` asserts 28 catalog tasks, 31 portable
ids, unique bundle ids, existing `examples/mobile/<id>/application.mojo`, and the
aliases above. `pixi run mobile-app-tests` links each entry through the portable
host adapter.

## Layout notes (spring, counter, ripple)

Spring Study and the legacy Counter use imperative `HostedApp` frames.
Ripple Tank and the desktop Metal Window both run
[`ripple_app.mojo`](../../src/moxi_demo/ripple_app.mojo) with the same wave
model; layout is selected at build time (`MOXI_DESKTOP_LAYOUT`).

On macOS, the Metal window demo:

```sh
pixi run metal-window-demo              # desktop layout
pixi run metal-window-demo --touch      # touch layout
```

## Host contract

Each demo supplies `HostedApp` in `application.mojo` (`frame`, `input`, optional
`text_input`). Xcode compiles
[`portable_app.mojo`](../../native/hosts/portable_app.mojo) with
`-I examples/mobile/<id>`. See [`moxi_app.h`](../../native/hosts/moxi_app.h) and
[`mojo_apple_runtime.c`](../../native/hosts/mojo_apple_runtime.c).

Apps with document operations must also declare `HostedDocuments` from
[`moxi.host_documents`](../../src/moxi/host_documents.mojo). For example,
[Ink](vector-editor/application.mojo) declares both traits. When migrating an
existing app, add this conformance even if it already defines import or copy
methods. Without it, the shared C adapter rejects document operations and
reports no image budget.

`pixi run mobile-app-tests` exercises models and records the C presenter ABI per
app (no simulator required).

### Checking touch behavior in the simulator

For a hosted canvas, attach an action with `root.set_action(canvas_id, action_id)`
when the component handles taps as clicks. A tap then ends with one click in
place of pointer-up, as on desktop. A drag still ends with pointer-up. Leave the
action unset for canvases that handle raw pointer events. Hosted coordinates
include the scroll offset. Subtract the canvas origin once when sending a
position to a plot whose bounds start at zero.

After running the portable tests, check these paths on a phone-sized simulator.

- In **Plot Gallery**, open Linked scatter before selecting anything. It should
  show zero selected. Return to Telemetry, tap a mark and open Linked scatter
  again. Both panels should report one selection. Pan without selecting another
  point.
- In **Interaction Lab**, open the modal and tap an action. Open the nested menu
  and dismiss it outside. The row underneath should keep its selection.
- In **wx-style**, scroll to the bottom, tap the canvas off center and drag
  across it. The orange dot should follow your finger.
- In **Editors**, pin a draft, reverse the drafts and move the pin. Check that
  the same draft moves and that the button remains readable when disabled.
- In **Ripple Tank**, let the initial wave settle. Record a center drop and a
  separate tap. Inspect the recording 150 and 400 ms after each wave first
  appears. Look for one expanding ring per input. Separate screenshot commands
  can take longer than the interval being measured.

## Limitations

- **No feature parity claim** between AppKit catalog windows and UIKit hosts:
  some lessons use hosted components; others use bespoke portable UI (spring,
  counter, ripple layouts).
- **Live editable scenes** (`editable-showcase`): editing the on-disk Mojo
  source and hot-reloading works on desktop; on iOS you must rebuild the app
  bundle after source changes.
- **HarfBuzz** and **formula-editor** simulator builds may pull extra native
  artifacts (`MOXI_SKIP_IOS_HARFBUZZ`, etc.) when dependencies are absent.
- Catalyst builds are arm64-only; simulator builds target
  `arm64-apple-ios*-simulator`.
