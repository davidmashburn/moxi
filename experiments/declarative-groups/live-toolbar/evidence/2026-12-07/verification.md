# Live toolbar verification

Captured December 7, 2026, approximately 20:15 UTC. Base revision
`88c487a4de715be6dc766c4c3aa5e611e34214ba`, with the uncommitted `live-toolbar/`
implementation. A temporary writable copy
used symlinked `src/`, `native/`, and the existing pinned Pixi environment from
the source checkout; the checks passed again in the implementation checkout. The source hashes are in [sources.sha256](sources.sha256).

Environment: macOS 27.2.1 (26B131), ARM64, Mojo 1.1.0 (`8189361e`). The native
test rebuilt `native/macos_window.m` from the tested source. The actual window
was 760 × 600 logical pixels; Retina PNGs are 1520 × 1200. Synthetic local
counter data, no account, customer data, network service, or browser. The finite
native runner and interactive demo share `driver.mojo`, `Toolbar`, the AST
loader, the current native renderer, and `HandlerHost`.

| Scenario and steps | Expected result | Observed result |
| --- | --- | --- |
| Launch, click Increment, send Command-S and Command-K through AppKit | Draft 2, saved 1; mouse and shortcut input reach current handlers | PASS, counters exactly 2/1. [Initial window](01-initial.png) |
| Write the rename/reorder fixture to the watched file, then Command-S | Changed labels and order within the same process; unchanged primary ID; saved becomes 2 | PASS, same primary ID and displayed reordered names; saved 2. [Renamed window](02-renamed-reordered.png) |
| Save swapped Command-S / Command-R bindings; increment then use both chords | Existing command ID retained, Command-S now reverts and Command-R now applies | PASS, draft and saved 3, Apply count 3. [Edited shortcuts](02b-edited-shortcuts.png) |
| Save incomplete call data; increment and save while the error remains | Diagnostic, unchanged recipe revision and primary ID, complete prior toolbar stays usable | PASS, draft and saved 4, Apply count 4. [Invalid edit](03-invalid-last-usable.png) |
| Save a valid recipe replacing primary Apply with Revert; send old capture, increment and Command-S | Automatic recovery, fresh primary ID, old capture rejected, shortcut runs Revert | PASS, old capture rejected; draft and saved 4, Apply count stays 4, Revert count 2. [Recovery](04-recovered-replacement.png) |
| Headless: capture actions and queue targeted events, reorder, replace and remount | Rename/reorder preserves IDs and current-model routing; replacement/remount rejects retired input | PASS, production delivery checks. [Headless output](headless.log) |
| Headless: malformed call data and duplicate shortcut map | No partial recipe, command identity or shortcut publication | PASS, last usable recipe retained. [Headless output](headless.log) |
| Python boundary: domain conversion, supported data edits, invalid/unsafe forms, missing file, invalid UTF-8 and recovery | Exact named enum members and wire values; rejected input returns no candidate | PASS, four tests. [Headless output](headless.log) |

[Native output](native.log) records the finite native run. Screenshots establish
appearance; the assertions against native-event outcomes establish behavior.
The error and recovery captures were inspected for readable diagnostics,
toolbar continuity, new button labels, and visible counter results.

Confidence is high for this bounded macOS toolbar contract, based on actual
window rendering, native callback input, transactional loader checks, and
production delivery assertions. A failing repeat of either runner, or a recipe
that publishes partial controls/shortcuts, would change that conclusion.

Not verified: Linux or browser rendering, narrow viewports, continuous
editor-specific save patterns, file-system race guarantees, independent human
authoring, or native operating-system event provenance. The probe uses
synthetic AppKit events; it does not use a physical keyboard or mouse.
Retirement checks cover `HandlerHost.capture` and `HandlerHost.queue` envelopes.
A raw native click or key polled after a recipe swap resolves against the
current view; this slice does not add lifetime stamps to the native input ABI.
Saved values here live in the running model; restart persistence is not claimed.
No full repository suite or production rollout was run. The linker emitted a
macOS 27.2 object / 27.0 deployment-target warning; both checks completed.
