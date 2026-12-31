# Ecosystem support matrix

| Surface | Status | Evidence | Policy |
| --- | --- | --- | --- |
| Moxi core package | installable | `pixi run package-consumer`, `pixi publish` | Mojo package for the `moxi` core; release versions stay aligned with sibling packages |
| Moxi Plot package | installable provisional | `pixi run package-consumer`, `pixi publish --path packages/moxi_plot/pixi.toml` | Separate package depending on the published `moxi` and Canvas packages; plotting remains provisional |
| Moxi Demo package | source-only | `pixi run demo`, `pixi run demo-browser` | Showcase sources are not part of the installable compatibility surface |
| Moxi Fractal application | experimental, source-only | `pixi run interactive-fractal-demo`, `tests/fractal.mojo` | The native demo, Playground, and browser experiment share `moxi_fractal` from the checkout. |
| iOS and Mac Catalyst applications | source-only | [Apple builds](../examples/mobile/README.md#ios-and-mac-catalyst-builds), `pixi run ios-build form simulator` | The UIKit host links one portable Mojo application. The device build compiles an unsigned binary. Installation requires provisioning. |
| Android hosted applications | source-only | `pixi run bash scripts/build_hosted_android.sh form` | The NDK links the Mojo object into an ARM64 shared library for Android API 30 or later. [Ink device evidence](../examples/vector_editor/web-and-android.md#verification) |
| Browser Canvas applications | experimental, source-only | `pixi run bash scripts/build_hosted_web.sh form` | The [shared application entry point](../native/hosts/portable_app.mojo) compiles through LLVM IR retargeted to Wasm64. [Ink browser evidence](../examples/vector_editor/web-and-android.md#verification) |
| Mojo WebAssembly package | blocked by pinned compiler target set | `pixi run web-package-check`, `pixi run web-package-required` | Checks whether Mojo lists a Wasm target. The ordinary check also exercises the JS lifecycle/ARIA harness. A distributable Mojo web package still needs compiler and package support |
| Browser widget pages | experimental, build from source | `pixi run web-build <app-directory>` | A Mojo component builds to a static site with a shared DOM host for labels, buttons, checkboxes, single-line text and row, column or grid layouts. [Web guide](moxi-on-the-web.md) |
| Browser graph and line fractal | experimental, source-only | [Graph runtime](browser-moxi-runtime.md), `pixi run web-fractal-demo` | A separate build retargets Mojo-generated LLVM IR and links app-specific Wasm modules. [Using Moxi on the web](moxi-on-the-web.md) |
| macOS AppKit host for Mojo applications | source-only | Native demo build tasks compile `native/macos_window.m` | Mojo applications link a matching host source or object. Python applications can install the companion wheel described below. |
| Linux GTK4 retained host | source-only, provisional | `pixi run --locked linux-layout-check`, `pixi run --locked linux-layout-workbench`; Ubuntu VM native contracts, app compilation and synthetic X11 interactions | GTK4/Cairo present retained labels, buttons, single-line editors and canvas leaves; Pango owns paragraph shaping/bidi while Mojo owns layout and retained state. Stable Mojo 1.1.0 VM GUI checks passed. AT-SPI proxies and the desktop clipboard are implemented and checked through an external client; spoken screen-reader traversal, legacy widget parity, rich text, GPU acceleration and incremental rendering remain unverified or unavailable |
| Mojo scene IR | stable | `pixi run test`, typed scene contract | backend-neutral contract; version changes require migration notes |
| Canvas raster/export | stable subset | `pixi run canvas-scene`, `pixi run canvas-benchmark` | Supports typed paths, isolated layers and portable labels. Other text, images and legacy string paths count as fallbacks. [Raster support](API.md#scene-rendering) |
| Software renderer | stable oracle | `pixi run test`, visual corpus | Strokes typed paths, fills eligible polygons and draws portable labels. Legacy string paths use their bounds. Other text and images leave pixels unchanged. |
| SVG export | stable | `tests/svg.mojo`, scene parity fixtures | structural output is canonical for browser export |
| Metal scene renderer | stable native lane | native scene parity and screenshot checks | native glyph/resource pixels remain platform-dependent |
| Python package | stable MVP / recipe wave | `pixi run python-check`, `tests/python` | no Mojo compiler at import time; NumPy/pandas optional |
| Python native component host | Local companion wheel, Apple Silicon macOS | `pixi run python-host-wheel-check`, `pixi run python-graphics-demo` | CPython calls the compiled AppKit runtime in-process. Wheel tags identify compatible interpreters and deployment targets. See the [Python guide](python.md#native-python-components-on-macos). |
| Moxi recipe wave | implemented value-boundary transforms | `tests/python`, `pixi run python-benchmark` | histogram, density, ECDF, regression, hexbin, and error bars; native interaction/accessibility promotion remains explicit |
| dataviz_mojo overlap | core six plus histogram recipe | `pixi run dataviz-parity`, `tests/python/test_python_api.py` | PlotSpec and core mark recipes are absorbed; reference-only waves stay explicit |
| dataviz_mojo full mark catalog | row-native static catalog lane | `pixi run dataviz-parity`, `tests/python`, `docs/dataviz-capabilities.tsv` | all catalog names share PlotSpec, static scene/export, row anchors, and benchmark evidence; common interval/sector/edge families have deterministic geometry. See the [specialized layout guides](capability-waves.md) for version 1 support and comparison limits |

## Version support

The Python package supports CPython 3.9+ and is intentionally independent of the Mojo compiler runtime. The Mojo workspace resolves `osx-arm64` and `linux-64`; `pixi run headless-check` is the portable package lane. The source-only Linux retained workbench uses GTK 4.14+ with Cairo/Pango and the pinned Kiwi solver. Its native contracts, app compilation and synthetic X11 checks passed in an Ubuntu 24.04 x86-64 VM with stable Mojo 1.1.0. External AT-SPI and Unicode clipboard checks also passed; these do not certify spoken screen-reader navigation. The separate [headless Wayland replay](../experiments/wayland-host/README.md) exercises the same workbench through an xdg-shell surface. Mojo package consumers resolve the pinned upstream Canvas revision through Pixi; public-channel upload still requires a chosen channel and release credentials. `pixi run release-preflight` checks the core and plotting package publish plans without uploading. The demo package remains source-only.

Linux setup, commands and guest evidence are recorded in
[VM validation](vm-validation.md) and [the layout workbench guide](layout-workbench.md).

## Optional desktop services

Use `comptime if` with the flags from `moxi.desktop` before constructing
an optional adapter. Unsupported constructors fail at compile time, before
the linker needs any native symbols. GTK and hosted canvas builds expose
none of these services.

| Flag | AppKit default | Service |
| --- | --- | --- |
| `HAS_WINDOW_INSTANCES` | Enabled | Independent window sessions |
| `HAS_MENU_COMMANDS` | Enabled | Register and enable menu commands |
| `HAS_DESKTOP_DEVELOPMENT` | Opt-in | Live editor, live script and demo task runner |
| `HAS_ACCELERATED_WINDOW` | Enabled | Metal renderer, canvas painter and window |

The ordinary AppKit object excludes the live compiler and demo launcher.
The demo browser enables `-D MOXI_DESKTOP_DEVELOPMENT=1` for both Mojo
and Clang and links the separate `native-development-object` build.
Use `-D MOXI_DESKTOP_METAL=0` to disable the Mojo Metal adapters.
Metal consumers must link the Metal object and frameworks and check
device readiness at runtime. On unsupported hosts, `reset_input`,
`add_menu_command` and `run_accelerated_window` raise an error.
Guard the non-raising `enable_menu_command` at compile time.

Run `bash tests/desktop_capabilities.sh` for a standalone hosted link and
constructor rejection checks. The same Mojo test builds on Linux without
desktop objects and on macOS with the AppKit and Metal objects.

## Desktop host evidence

Implementation capabilities and acceptance evidence are separate. The optional
retained profile remains a candidate until its manual promotion checks pass.

| Lane | Portable contract | Host build | Linked runtime | Accessibility evidence | Input evidence |
| --- | --- | --- | --- | --- | --- |
| Headless | Frame/semantic publication, deadline driver and exact event replay pass | No toolkit required | Software form/collection/chart oracle passes | Stable semantic snapshots and action round trips | Normalized replay; no OS IME |
| macOS AppKit/CoreText | Shared frame/controller | Host and ARM64 VM compile | Candidate and independent installed consumer pass | Native AX hierarchy/flags; semantic-only publication does not present | Native field-editor contracts; VoiceOver, Japanese IME and physical horizontal scrolling remain manual gates |
| Linux GTK4/Cairo/Pango | Shared frame/controller | Ubuntu 24.04 x86-64 VM compile | Actual X11 workbench and native contracts pass | External AT-SPI hierarchy, text/caret/selection, focus, bounds and actions pass; Orca speech unverified | GTK input/scale/lifecycle and cross-process clipboard pass; real IME evidence recorded separately in VM validation |
| Linux Wayland | Same portable contract | Ubuntu 24.04 x86-64 GTK link | Composed layout workbench in headless Sway | Not exercised | Virtual keyboard, modal focus recovery and output resize |
| Windows | Portable descriptor | Native backend absent | [Scalar counter DLL calls passed on native AMD64 and ARM64](../experiments/windows-host/README.md#native-result) at `7eb6d88` on November 26, 2026. This covers the C ABI only. | Not exercised | Not exercised |

The [host/frame ADR](architecture/adr-005-host-frame-contract.md) records ownership.
[VM validation](vm-validation.md) records source provenance and distinct GUI,
IME, service and performance observations. Linux TCG timings are a descriptive
VM baseline, not a native 60 Hz performance claim.
