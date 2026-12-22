# Portable demos (iOS Simulator and Mac Catalyst)

These directories host thin `application.mojo` entrypoints for UIKit /
Mac Catalyst. Desktop lessons stay in `src/moxi_demo/` and `examples/`; the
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
| **30** | Total `pixi run ios-build <id> simulator` targets |

## Build and run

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

Regression: `pixi run demo-catalog-check` asserts 28 catalog tasks, 30 portable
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