# Apple application boundary

An application owns its model, layout, drawing intent, control labels and
interactions. Apple backend code translates those declarations into platform
objects, events, accessibility actions and operating-system services. A demo
may link the backend without compiling or maintaining its own Objective-C.

The following table maps the 14 example-local Objective-C and Objective-C++
files from the migration baseline (`1a33d6b1`) to their replacements. Paths
in the first column are relative to `examples/`.

| Former example inputs | Where behavior lives now | Regression scenario |
| --- | --- | --- |
| `allocation/probe.m`, `application-operations/host.m`, `motion-model/native.m` | The Mojo scenarios use backend test support for event delivery and frame capture. Normal apps link the window backend. | Allocation assertions, CLI and native selection, motion preview, cancel and undo. |
| `spatial-assembly/host.m`, `spatial-explorer/host.m`, `spatial-world-panel/host.m` | Mojo declares controls and owns camera, selection and edits. AppKit supplies native controls and text presentation. | The three example check scripts replay navigation, numeric edits, projected text editing and cancellation. |
| `inspectable-transforms/host.m` | The Mojo app owns keyboard bindings and decodes command records. The backend forwards registered keys for its window. | Replay the canvas and spatial variants through edit, undo and resize. |
| `investigation-tools/host.m` | The portable app owns investigation commands. Backend services measure and present text. Test support delivers native events and captures results. | Create and reopen an investigation, including long and mixed-script labels. |
| `fdg/native/save_panel.m`, `fdg/notebook/native_probe.m`, `fdg/tests/dialog/{mac,mac_cancel}.m`, `fdg/tests/native_frame_probe.m` | FDG owns document type and save behavior. The backend owns the platform picker and window services. Apple-specific test drivers live in backend test support. | Replay saving and cancellation, and inspect the native frame. |
| `lived-spaces/window.mm` | A C++ application draws and handles actions through the backend. The portable spatial model drives its studio and performance modes. | Run both modes through the regular window and compare their captures. |

Spring Study and Counter select separate Mojo entry points in the same iOS
target. Each can be built and installed alongside the other. See the
[simulator guide](../examples/mobile/README.md).

Run `python3 scripts/apple_boundary.py` and `python3 tests/test_apple_boundary.py`
to check the source inventory and fixtures. The source ledger classifies SDK
and test inputs. The build-input ledger records reviewed recipe references.
CI also checks actual Clang inputs from both iOS builds and from desktop build
recipes. [Source ledger](apple-boundary-sources.tsv) · [Build inputs](apple-boundary-build-inputs.tsv)

## Experiment and library consumers

Paths in the first column are relative to the repository. Each row names the
recipe that consumed the original input, including inputs compiled as test-only
libraries or included inside a generated translation unit.

| Former input | Target and replacement | Scenario |
| --- | --- | --- |
| `experiments/spatial-probe/{probe.m,renderer.m,spatial.h}` | `build.sh comparison` and `build.sh bridge` now compile `probe.cpp` against the mesh and window APIs. The app owns the camera, geometry fixture, input, clipping and overlay. The Apple backend implements offscreen rendering, readback and presentation. | Run each executable with `--replay DIR` to exercise both camera models, occlusion, color/alpha, teardown, stale revisions, resize, idle and frame timing. |
| `benchmarks/layout_workbench_host.m`, `experiments/not-implemented-capture/capture.m` | `scripts/layout_workbench_benchmark.sh` and the capture experiment's `run.sh` use the bitmap benchmark and capture helpers under `native/tests`. | Measure initial, unchanged and resized layouts. Capture the implementation-status displays. |
| `experiments/declarative-groups/{live-toolbar,responsive}/native_probe.m` | The toolbar's `native_check.sh` and the responsive and editors-lesson checks use the shared window replay and field editor probes. | Dispatch a shortcut, resize the window, focus a field, mark text and commit it. |
| `experiments/lifetime-integration/native_probe.m`, `experiments/math-backends/native/window_id.m` | The lifetime experiment's `run.py` compiles the backend queue-lifetime probe. The math experiment's `run-demo.sh` uses window replay for optional capture. | Reset an instance, deliver late accessibility input and capture the math window. |
| `experiments/python-native/native/graphics.c` | `build_native.py` builds the portable Python extension's drawing commands and a CoreGraphics bitmap/PDF sink. | Render the same scene to pixels and PDF. |
| `experiments/workbench-selection/native-{draw,filter,path,sort}-input.m` | `native-draw.sh`, `native-filter.sh` and `native-path.sh` build C scenarios against backend input and timing support. The old draw and path variants included other Objective-C drivers. The instrumented painter is generated only by `native/tests/build_timing_probe.sh`. | Edit a filter and compare rows, sort order, full and partial frame output and publication timings. |
| `native/math/font.m` | The math build and package recipes retain the CoreText, text input and clipboard adapter. The portable editor supplies the clipboard format and keyboard bindings. | Shape glyphs, compose Unicode text and copy/paste a math fragment. |
| `native/mindmap/{storage.m,capture.m}` | `scripts/mindmap/check.sh` builds C++ Freeplane storage with system and window services. Its replay target selects backend window test support. | Import, save, recover and cancel a destination picker. |

## Running the boundary checks

The static check covers tracked and nonignored source files and recipes,
including implementation includes, templates, Xcode language overrides and
generated Objective-C filenames. A registered backend translation unit can be
compiled directly by a new application. Backend test support belongs in
`native/tests/` or `tests/`. The two Freeplane `.mm` documents are validated
as XML maps.

The simulator CI job collects Clang compilation records for Spring Study and
Counter and checks the selected Mojo entry and its local imports. Desktop CI traces the normal Spatial Assembly, Spatial Explorer, Lived
Spaces and D05 comparison builds. It follows response files, forced includes
and local include paths, traces the selected Mojo source and checks explicit linker inputs against compiled
objects and archive members. Other targets receive the repository scan and
their own functional tests. A new backend API's ownership still requires
review of its behavior.

```sh
export MOXI_IOS_BUILD_DIR="$(mktemp -d)"
export MOXI_CLANG_FRAGMENT_DIR="$(mktemp -d)"
pixi run bash scripts/ios_build.sh counter
python3 scripts/apple_boundary.py --require-mojo --clang-fragments "$MOXI_CLANG_FRAGMENT_DIR"
pixi run python3 scripts/check_apple_desktop_build.py examples/spatial-assembly/build.sh
```

## Desktop replay results

The December 15 migration was compared with the application sources at
`1a33d6b1`. All 14 Spatial Assembly frames and all 17 Spatial Explorer frames
matched their original AppKit RGB captures. All six World Panel frames matched
the checked-in gallery. Investigation Tools passed its 17-frame workflow, 31
invalid document checks, 10 layout captures and 104 Unicode captures.

The linked notebook reproduced the original native input, selection and RGB
frames at all 158 checkpoints across three fixtures. Its Chrome/Altair
comparison still differs from AppKit at four successive checkpoints per fixture
when dragging selected axis text. The native and browser traces converge again
when the gesture ends and the selection clears.
