# Linked plot notebook — P05 experiment

Explore assay dose and response in a scatter plot. Selecting a record links
the plot, details, and keyboard-accessible table. The executable builds Moxi `PlotDataTable`, `PlotSpec`, `PlotRuntime`, `PlotSelection`,
`Scene`, accessibility snapshot and `SvgSceneRenderer` output. It has no FDG
imports, solver or renamed graph. JavaScript presents the returned SVG and
translates browser input; it does not calculate plot geometry or emulate Moxi.

## Run and install

Notebook dependencies remain optional and separate from Moxi core. Build on the
validated Apple Silicon Mojo environment; no public package or binary release is
implied. The Python wheel contains the example widget, not a compiler or native
binary. The binary is an explicit application asset; its build platform must
match the kernel host. A browser does not need Mojo, Node or Wasm64 for this plot.

```sh
# From repository root; MOXI_PIXI_MANIFEST may name an existing identical env.
sh examples/linked_notebook/build.sh > /tmp/moxi-p05-build.log 2>&1
uv venv --python 3.13 /tmp/moxi-p05-venv
uv pip install --python /tmp/moxi-p05-venv/bin/python \
  -r examples/linked_notebook/requirements-capture.txt build pytest
/tmp/moxi-p05-venv/bin/python -m build --wheel examples/linked_notebook
uv pip install --python /tmp/moxi-p05-venv/bin/python \
  examples/linked_notebook/dist/*.whl
export MOXI_LINKED_BINARY="$PWD/examples/linked_notebook/dist/moxi-linked"
/tmp/moxi-p05-venv/bin/jupyter lab examples/linked_notebook/linked.ipynb
```

Run the notebook in that environment's Python kernel. Both outputs have separate
state and identities. The public surface of this **example package** is small:

```python
from moxi_linked_notebook import LinkedPlot, sample_rows
view = LinkedPlot(slot="my-cell", rows=sample_rows(), binary="/path/to/moxi-linked")
view.show()
view.update(sample_rows()[:6])     # atomic replacement; new data generation
view.set_backend_available(False)
view.set_backend_available(True)  # then use Retry in the output
view.close()
```

A row has exactly `label`, `x`, `y`: 1–64 records, labels of 1–80 printable
characters, numeric finite coordinates within [0,100]. Booleans, NaN, infinity,
unsupported schemas, extra fields and out-of-range values are rejected. Keys are
input row indices and survive a filter. Replacing data assigns new keys in a new
data generation and clears selection. Titles and labels are text, never markup.
Table buttons announce the original one-based record number alongside the label.
A label made entirely of spaces displays as “Record N” without changing the data.
If labels repeat or appear blank, the live selection summary includes record
numbers. Saved selection summaries always include them. A minimum response of
100 keeps records at 100. It leaves the sample table empty because the highest
sample response is 97.

Direct CLI inputs have independent schema/range validation before Float32
conversion. The inclusive minimum compares the submitted response before
rounding it to Float32 for rendering.

## Save a filtered view

After selecting records or changing the filter, call
`view.save_snapshot("assay-view.html")` before closing the widget. Open the file
offline to see the plot, visible rows, filter threshold and selection without
JavaScript. Use `view.snapshot()` to display the same view in a notebook cell.

Both use the last frame completed by the kernel. A gesture still waiting in the
browser is excluded. The kernel cannot tell whether the browser received its
latest reply. Snapshots omit session and transport data and leave the initial
saved display intact.

## Ownership and bounded work

Python owns the output session, slot generation, dataset generation and applied
snapshot. The frontend owns the comm lease. A short-lived Mojo process reconstructs the application from
that snapshot, applies stable-key selection and a declarative filter, builds its
scene and reports the authoritative visible/selected keys. Python derives record
details from those keys. Filtering keeps the selected records that remain visible. A
failed update leaves the previous frame and data in place. No persistent Mojo
process, native window or extra network listener exists.

Each request uses the authenticated widget comm. Version 1 envelopes contain
`v`, `session`, `generation`, `view`, `seq` and a named `kind`. State adds exactly
`selected`, `minimum`, cumulative `finals`, and `dataVersion`. The selection accepts a list of unique row keys or a legacy scalar key (−1 clears). The backend rejects
unknown fields, stale identity/version/data, non-increasing sequences, regressing
final counters, pre-hello state and a second view of the same widget. ACKs carry
the matching identity/sequence and data generation. Old or pending-obsolete frames
cannot replace a newer frame. Create separate objects/slots for separate displays.

The client holds at most one outstanding request and one latest desired state.
Intermediate selections are deliberately coalesced, not replayed. The final
selection/filter and cumulative final-action counter survive coalescing. Requests
are at least 50 ms apart, heartbeats 750 ms, and an outstanding request expires at
4 seconds. Background browser scheduling can extend detection; this is not a hard
wall-clock guarantee. An unresponsive kernel fails the lease; Retry
reconciles the backend’s last applied state. The status shows the cumulative
counter returned by the kernel, even when the browser has counted more actions.
Unsent pending input is dropped. An already-sent request can still apply after
the lease expires. Short busy periods preserve final intent. IPykernel may
handle comms concurrently while executing user code, so a long execution alone
does not imply a timeout. The local
integration test pauses its own kernel process to exercise a genuinely
unresponsive backend, then resumes it in `finally`. Each native invocation has a 2-second deadline;
`subprocess.run` kills and reaps the direct child on timeout. Client messages are
capped at 4 KiB, frames at 128 KiB, and timing samples at 120 per phase.

The scatter plot uses Altair’s point-selection gestures. Click a painted circle
to select it, Shift-click to add or remove it, and click empty space inside the
plot frame to clear. A Shift-click in empty space or a click in the title or
axis margin preserves the selection. Double-click anywhere on the chart to clear. Hovering and holding a press leave the marks in place.
Chrome hit-tests the SVG at its displayed size, including the larger selected
circle. Dragging between circles keeps the selection. Wheel input scrolls the
notebook and the axis domains stay fixed.

For background clicks, both the press and release must hit the plot. Chrome
decides whether the frame stroke was hit, including when the plot is scaled.
Axis text remains selectable. On macOS, holding a press over an existing text
selection can start a text drag. Returning to the same circle then releases
the drag without clicking the circle.

The widget paints the selected circles immediately using the paths, colors and
opacity supplied by Mojo. It keeps the mark elements in data order across
acknowledgments so rapid clicks and native double-clicks reach the same targets.
The table and details follow the kernel-confirmed keys. A failed request restores
the confirmed marks. Selection and filter acknowledgments keep each surviving
table button in place in the DOM. A mouse release over the same button or a
Space release on it can still select that record. Removing the row or replacing
the data cancels the unfinished press. Holding Space or Enter does not select
a newly focused record on repeat. Keyboard focus has a separate ring.
The SVG scales from a 720×360 viewBox. Narrow layouts stack the details beneath it.

Rerun of the same slot closes the prior comm; clear output and view removal cancel
listeners, capture, timers and the message callback. Explicit disposal does the
same and disables the retired controls. Disposing or replacing data during a
press drops the unfinished gesture locally. Neither operation submits another
selection. A valid disposal can close a widget whose first hello never arrived.
After hello, only the bound view can close it. Interrupting a running cell can
leave the kernel and widgets live. A restart requires rerunning the cells.
A failed backend preserves the last plot and shows Retry. A running native request
is bounded by its deadline even if the frontend disappears before it returns.

## Keyboard, semantics and saved output

Tab reaches the filter, controls, plot group and one table record. Arrow keys,
Home and End move the table's roving focus without selecting. Enter/Space selects;
Escape clears. Acknowledged redraw restores focus and the table scroll anchor to
the same visible key. If that key disappears, the first remaining record receives
focus and the table pane scrolls to reveal it without moving the notebook.
Removing all records moves table focus to the plot group.

After a backend failure, use Shift+Tab from a record to move back through the
plot and Dispose to Retry. Press Enter. If the backend is still unavailable,
focus stays on Retry. On success, focus returns to the current table button
(or the plot for an empty table) if you stayed on Retry during the request.

Selection is exposed through the table button's `aria-pressed`, textual details,
SVG image label and live status. The selected-record details verify Moxi's actual
selected semantic node. This is a bounded semantic projection, not a general
translation of every Moxi accessibility role.

`.show()` emits a separate script-free initial SVG **and full visible record
table** before the widget. This persisted HTML MIME output remains useful without
a widget manager or kernel. It is the initial frame for that display, not an
implicit save of later interactions. Saved fallback testing reads the actual
notebook output and reopens it offline with JavaScript disabled. The source
notebook contains no outputs, paths, tokens or user records.

## Extraction decision

**General adapter extraction is deferred.** P04's remote-host gate remains open.
The exercised second consumer supports a concrete candidate seam: versioned
identity, one-flight/latest-state scheduling, heartbeat/retry, widget mount and
cleanup, and independent saved output. P04's browser-owned runtime sends bounded
state summaries; this consumer's kernel-owned runtime returns bounded full frames.
Their ACK/state payloads, recovery semantics and resource ownership differ. Sharing
those policy decisions now would obscure an unverified compatibility contract.

Application-owned here: assay rows, limits, PlotSpec, stable-key selection,
filtering, details/table projection, native executable and snapshot reconstruction.
Application-owned in P04: graph solver and gestures, Wasm64 heap, browser event
routing and graph summary. The optional wheel is a **locally installed example
consumer**, not a reusable Moxi adapter or public cross-frontend support claim.
No P01/P02/P03/P04 or shared plotting geometry files are changed. A future
extraction needs real remote evidence and a second ownership-aware adapter review.

## Verification and evidence

```sh
MOXI_LINKED_BINARY="$PWD/examples/linked_notebook/dist/moxi-linked" \
  /tmp/moxi-p05-venv/bin/python -m pytest -q examples/linked_notebook/tests
node examples/linked_notebook/tests/check_channel.mjs
```

The reproducible source-free workflow assembles a local consumer directory,
installs the wheel in a fresh environment and starts Jupyter there. The macOS
ARM64 bundle includes the executable and its three Mojo runtime dylibs, relocates
the executable rpath, ad-hoc signs that copy, and verifies actual dynamic-loader
paths. No source checkout or compiler is used by the installed consumer. This is
local runtime validation, not a reviewed binary distribution/release format.
Use Python `-I` for the capture driver so its directory cannot shadow the installed
package. The driver checks installed JS and runtime hashes. To co-display the
unchanged actual P04 FDG for isolation regression, prepare its existing assets:

```sh
python3 examples/fdg/notebook/prepare_interactive.py
/tmp/moxi-p05-venv/bin/python -I examples/linked_notebook/prepare_consumer.py \
  > /tmp/moxi-p05-bundle.log 2>&1
uv venv --python 3.13 /tmp/moxi-p05-clean
uv pip install --python /tmp/moxi-p05-clean/bin/python \
  -r examples/linked_notebook/requirements-capture.txt \
  /tmp/moxi-p05-consumer/*.whl
/tmp/moxi-p05-clean/bin/python -I examples/linked_notebook/capture.py \
  > /tmp/moxi-p05-capture.log 2>&1
/tmp/moxi-p05-clean/bin/python -I examples/linked_notebook/gallery.py
```

The capture runner uses its own loopback Jupyter server on port 8918 and shuts it
down in `finally`; change `MOXI_NOTEBOOK_PORT` if occupied. For an interactive
source-free notebook, launch from `/tmp/moxi-p05-consumer` with
`MOXI_LINKED_BINARY=/tmp/moxi-p05-consumer/moxi-linked` and run
`/tmp/moxi-p05-clean/bin/jupyter lab linked.ipynb`.

T3 collaborative preview is exercised first. The documented P03/P04 Playwright
workflow supplies repeatable installed Chrome headless captures, held-pointer
checks, DPR emulation, real kernel interruption and restart, and browser Paint traces. Tests
label synthetic pointer cancellation and emulated DPR; they are not physical-input
or human acceptance. [Evidence and slideshow](../../artifacts/demo-slideshows/linked-notebook/README.md)
record source/binary/wheel/screenshot hashes, exact versions, measured limits and
capture types. Browser Paint event durations are main-thread work, not GPU
completion, display latency or compositor timing.

A separate local check used headless WebKit 27.2 with JupyterLab 4.4.10
at 1440 × 1000. Tab, ArrowDown and Enter selected Sample 02. The table's
pressed state, SVG label and selected-record region agreed, and updating the
second widget preserved focus in the first. Cutting a loopback TCP relay
expired the lease with the last selection visible. Restoring the relay and
clicking Retry recovered the same session and kernel PID. End and Space then
selected Sample 12 and kept its focused button visible in the scrolling table.
A kernel restart changed the PID, stopped the old view's
timer and allowed selection again after rerunning the cells.

Both consumers need a failed hello to leave the heartbeat stopped. P04 guards
timer startup on send success. P05 arms the timer before sending so its
synchronous failure handler can clear it. The P05 capture includes an injected
send exception for this edge case alongside the actual kernel recovery checks.

Remaining gates include a real remote kernel/frontend host and network, screen
readers (VoiceOver paused), physical input, independent usability, frontends
beyond JupyterLab, additional browser engines, Linux/Windows build/runtime,
and public compatibility. Local success
closes none of those gates. No public package, push, PR, planning or shared-ledger
write is part of this implementation.

### Compare the plot with Altair

With the example's Python environment active, install the optional reference and
capture tools and run this from the repository root with Chrome installed.

```sh
python -m pip install 'altair==6.4.0' 'vl-convert-python==1.9.0.post1' playwright pillow numpy
sh examples/linked_notebook/build.sh
python examples/linked_notebook/compare_altair.py examples/linked_notebook/dist/moxi-linked output/altair-comparison
```

The script saves four browser screen grabs of the same data and reports exact RGB
matches across the entire chart and across pixels with visible ink. Compare the
initial state and Sample 04 selected. To compare signed domains, endpoint marks,
compact and wide layouts, and an edited theme, build the additional fixture.

```sh
pixi run mojo build -I src examples/linked_notebook/compare_domain.mojo -o /tmp/moxi-domain
python examples/linked_notebook/compare_altair.py examples/linked_notebook/dist/moxi-linked output/altair-comparison --domain-binary /tmp/moxi-domain
```

To try a different aesthetic, change the
Altair reference, then adjust the Mojo plot theme and rerun the comparison.

To compare interactions, run the live notebook and Altair with the same browser
gestures. This command starts and stops its own local JupyterLab server. Install
the notebook capture dependencies in the same Python environment first.

```sh
python -m pip install -r examples/linked_notebook/requirements-capture.txt
python examples/linked_notebook/compare_interactions.py examples/linked_notebook/dist/moxi-linked output/altair-interactions
python examples/linked_notebook/compare_overlap.py examples/linked_notebook/dist/moxi-linked output/altair-overlap
python examples/linked_notebook/compare_filter.py examples/linked_notebook/dist/moxi-linked output/altair-filter
```

The overlap and filter scripts also accept `--browser firefox` or `--browser webkit` with the corresponding Playwright browser installed. They run on the same active output cell so a focus change cannot move a point between press and release.

Running `compare_interactions.py` from the checkout tests the local widget
even when you have installed the wheel. The script imports `compare_altair`
from the example directory and adds that directory to the kernel’s `PYTHONPATH`.
To test the **installed wheel** in both processes, copy only the two scripts and notebook
to a temporary directory.

Build the wheel and executable as described in [Run and install](#run-and-install).
With Chrome installed, run the following from the repository root. If Python and
the dependencies are cached, add `--offline --no-python-downloads` after each
`uv` for offline setup.

```sh
(
  set -eu
  unset PYTHONPATH
  example="$PWD/examples/linked_notebook"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  uv venv --python 3.13 "$tmp/env"
  py="$tmp/env/bin/python"
  uv pip install --python "$py" -r "$example/requirements-capture.txt" \
    "$example/dist/moxi_linked_notebook_experiment-0.1.0-py3-none-any.whl" \
    'altair==6.4.0' 'vl-convert-python==1.9.0.post1' 'Pillow==13.0.0' \
    'numpy==2.5.5' 'ipykernel==7.4.0'
  mkdir "$tmp/scripts"
  cp "$example/compare_interactions.py" "$example/compare_altair.py" \
    "$example/linked.ipynb" "$tmp/scripts/"
  mkdir -p output
  results=$(mktemp -d output/wheel-interactions.XXXXXX)
  printf 'Capture directory: %s\n' "$results"
  "$py" "$tmp/scripts/compare_interactions.py" "$example/dist/moxi-linked" \
    "$results"
)
```

Each gesture produces a pair of screen grabs and a result in `results.json`.
The check compares selected marks, linked table rows, browser-highlighted text
and RGB pixels. It also exercises a held kernel message, render failure and
retry, keyboard selection, and hit testing at a narrow viewport. The filter
comparison applies the notebook's rule that hiding a selected row removes its
key from the selection. It also records Vega's default selection store before
applying that rule. Read the saved state and pixel measurements separately
when the strict screenshot check fails.

Compare `range-return` and `clean-return` in the interaction results. Both
start on the same mark and return to it after a 400 ms hold and a move to
the plot center. The second starts after a background click clears the text
range. The events show whether Chrome cancelled pointer input to drag text
or delivered a click. The AppKit replay below delivers native pointer events
and does not model Chrome's text selection.

On macOS, replay the same pointer positions against an AppKit window hosting
the Mojo assay plot and a Chrome tab running Altair. This captures the actual
content view and compares selection keys and color-managed RGB at each step.
The inputs cover overlapping points, an enlarged selection, clicks on either
side of the frame stroke, double-clicks, and drags that leave and return.
The browser event trace distinguishes a point click from dragging selected
axis text.

```sh
python examples/linked_notebook/capture_appkit.py output/altair-appkit
```

The default run sends every native release and keeps the original timing.
Its strict selection check can fail when Chrome starts dragging a highlighted
axis range instead of delivering the corresponding click. Keep that result.
Run the controlled comparison in a separate directory.

```sh
python examples/linked_notebook/capture_appkit.py --paired-returns output/altair-appkit-paired
```

This run adds a 400 ms hold before moving away on **both** returns. With
the axis range selected, Chrome must deliver a trusted drag start, pointer
cancellation and drag end. After a real background click clears the range,
Chrome must deliver a release and click on the mark. A missing branch fails
the run even when both selections agree.

The paired AppKit replay uses the existing focus-loss callback at the first
outbound move to deliver cancellation. It still sends the return movement
and mouse up. This tests the plot's response to cancellation, not whether
AppKit initiates a text drag. The `release-control` replay omits cancellation
and must select key 4 on both returns. Both native runs use the same Chrome
recording. Inspect `referenceEvents`, `referenceTextSelection`, `nativeEvents`
and the nested `release-control` in `results.json`. The primary comparison
requires exact selection agreement at every checkpoint. Pixel differences
are reported separately, with no threshold applied.

To apply this process to another component, use the [reference-matching skill](../../.agents/skills/match-reference-ui/SKILL.md). It includes a portable checkpoint comparison and a replay pattern for capturing both appearance and behavior.
