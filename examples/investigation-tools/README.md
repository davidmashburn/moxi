# I10 · An investigation becomes a tool

Run a native Moxi sensor workbench, name a cohort, fit an explicit model, inspect
signed residuals, compare alternatives, then save and reopen a fixed panel.
This is the bounded I10 experiment from the deferred implementation master,
implemented on public `bbf8b25`. It reuses I20's `Notebook`, registered
`observations.collect_high.v1` operation, capability policy and native replay
helpers; the shared operation's source is preserved.

## Run

On macOS with the repository's pinned Pixi environment:

```sh
bash examples/investigation-tools/build.sh
dist/investigation-tools/investigation
```

With no arguments the executable opens the actual
`InvestigationScreen` Moxi component, AppKit host and `moxi_plot` plots. The panel
path initially names `panel.json` in the working directory. Change it before
saving if needed. All data is a local eight-observation synthetic fixture; no
network service or external account is used.

1. Edit the cohort name and hypothesis. Click **Collect >= 70** or press **F2**
   with focus outside a text field.
   Both use I20's operation over stable observation IDs. Choose **frozen** IDs or
   a **live** inclusive reading rule.
2. Fit a mean, linear or quadratic polynomial by least squares. Inspect the
   observed/model plot, residual plot and per-observation residuals. Residuals are
   observed minus predicted. Edit c0, c1 and c2, then **Apply coefficients**.
   Linear requires c2=0; mean requires c1=c2=0.
   For a one-observation mean, green dots mark the prediction and residual zero.
   When the prediction matches the reading, each green dot sits inside a blue ring.
   The equation and metrics round to three decimal places for reading; coefficient
   fields and saved values retain full precision. Successful Apply and Save use
   the round-trippable Float64 spelling, removing accepted whitespace padding.
   Focused coefficient editors scroll horizontally to their selected text,
   including numbers entered with long whitespace padding.
   Each coefficient has its own
   labeled editor so its full Float64 value fits at the 980×800 minimum size.
3. **Compare alternatives** lists parameter counts and training SSE for the same
   cohort. Selecting another fit replaces the active model. Editing coefficients
   recomputes active residuals; the independently fitted alternatives stay separate.
4. Filter or reorder the table: neither changes cohort IDs or the fitted data.
   Toggle observation 207 across the threshold to see frozen and live semantics.
   Data or membership changes invalidate the previous fit rather than showing stale
   residuals. Fit again before saving.
5. **Save fixed panel** atomically writes a versioned declarative configuration
   and opens the compact panel. **Reopen panel** restores it from disk, including
   in a new process. Its refit and coefficient controls target the same cohort
   and sensor reading. **Open investigation internals** returns to the workbench.

The panel saves its fixture identity and state, observation IDs, membership mode,
fixed rule, name, hypothesis, explicit model and coefficients, stable target and
the two supported operations. It serializes no view IDs, live components, closures,
native handles, caches or arbitrary code. Unapplied numeric edits block saving.
Invalid, incompatible or missing files leave the current investigation intact;
failed atomic writes leave the existing destination intact.

## Reuse a saved panel without the workbench screen

The headless second consumer exposes the saved panel's refit and coefficient
controls. It loads the same versioned configuration, restores the built-in
synthetic fixture by stable identity, and keeps its frozen observation keys.
Neither the original CSV nor the selected CSV is required after saving. It does
not create an `InvestigationScreen` or a native window.

With the pinned Mojo environment active on macOS:

```sh
bash examples/investigation-tools/build_fixed_panel.sh
dist/investigation-tools/fixed-panel panel.json
dist/investigation-tools/fixed-panel panel.json --refit
dist/investigation-tools/fixed-panel panel.json --coefficients 35 16 0
python3 examples/investigation-tools/check_fixed_panel.py --skip-build
```

The first command prints the restored configuration and SSE. Refit and valid
coefficient edits atomically save to the supplied panel path; invalid edits leave
its bytes unchanged. Refit keeps the saved model kind. The reusable `FixedPanel`
consumer validates a replacement before rebinding, including its target identity.
The focused check saves a four-key selection, removes both working CSVs, then
exercises independent-process reopen, refit, edit/save/reopen, and rejected
replacement. This bounded format restores only its declared built-in synthetic
fixture; it is not a snapshot of arbitrary imported observations.

## Start from a Data Workbench selection

This opt-in route uses the same eight observations as the investigation.
Copy [sensors.csv](sensors.csv) to a writable directory and import that copy
in the Data Workbench (`pixi run data-workbench`). Set the filter field to
**reading**, enter **69** (the workbench uses strict greater-than), and
select some visible rows. For example, sort descending and select keys
863, 641, 530 and 318. Export the selected CSV, then run from the repo root:

```sh
dist/investigation-tools/investigation --selection /path/to/sensors.csv.selected.csv
```

Name the frozen cohort and click **Fit linear** directly. **Collect**, F2
and switching to **live** replace the subset with all qualifying observations.
The four example keys give 34 + 16x and signed residuals 6, −6, −6, 6 in
sample order. Save and reopen as usual. The v1 panel resolves those keys
against the built-in sensor fixture and needs neither CSV to refit.

The public `WorkbenchData` exporter includes hidden selections in source
order. Clear unwanted selections first. The file carries no filter history.
[The adapter](selection.mojo) accepts an unmodified export up to 1 KiB
with explicit keys and matching baseline sample indices and readings ≥ 70.
It checks the tuples against sensor-curve-v1, then orders by original sample
index. This protects the fit from reordered rows, gaps and stale values.
It cannot identify a different export of equally valid tuples or recover
precision already lost during workbench import.

Run `python3 examples/investigation-tools/check_selection.py` on macOS
to replay native import, invalid threshold and recovery, sorting, selection,
export, fits, an edited coefficient, save and fresh-process reopen and refit.
Use `--dest DIRECTORY` to retain captures, selected CSV and panel. The driver
uses the workbench component and render function with AppKit callbacks in a
temporary directory. It does not require the packaged app.

### Relocated local app on Apple silicon

Build both normal executables, then opt into a separate, ad-hoc signed bundle.
The default Workbench bundle stays unchanged. Run from the repository root
with the pinned Mojo environment and its installed compiler notices available.

```sh
pixi run data-workbench-build
bash examples/investigation-tools/build.sh
bash scripts/package_workbench_app.sh --with-investigation
app="$PWD/dist/investigation-tools/Moxi Data Workbench.app"
data="$(mktemp -d)"
cp "$app/Contents/Resources/sensors.csv" "$data/"
echo "$data/sensors.csv"
(cd "$data" && "$app/Contents/MacOS/moxi-data-workbench")
```

Import the printed path, select and export as above, then quit Workbench.
Keep the data directory for the saved panel. Run the bundled helper from it:

```sh
(cd "$data" && "$app/Contents/Helpers/investigation" --selection sensors.csv.selected.csv)
# In another process, click Reopen panel and then Refit.
(cd "$data" && "$app/Contents/Helpers/investigation")
```

The helper is a command-line entry point to the investigation window. The app
has no new menu item or file association. Always import a writable copy since
Workbench places exports beside its input. The bundle includes three Mojo
runtime libraries and their installed notices for this local trial only.

`python3 examples/investigation-tools/check_selection.py --packaged` builds
offscreen AppKit replay binaries, packages them through the same script and
moves the sealed app to a private directory before running the checks. It
verifies the signature again after the run. This exercises replay callbacks,
not Finder launch or physical input.

## Retaining the plots

The observation table owns its display filter and direction. The observed fit
and residual plots depend on the fixture, the cohort's stable observation IDs,
the fitted coefficients, and their individual canvas bounds. Both plots read
the cohort in source order. Sorting or filtering the table and editing a
coefficient field leave the fitted inputs unchanged until an edit is applied.

Each plot uses the existing `PlotView` scene cache. The app submits a combined
scene when either plot changes or when the fit clears, and presents after
preparing controls and plot output. AppKit can then reuse the fitted plot
raster on table and text updates. The screen still declares which model fields
affect its plots, and its label layout still owns the minimum tick-label spacing.

On the eight-observation native replay, fitting built two scenes and one
AppKit raster. A table filter, a reverse sort, and a rejected coefficient edit
used the existing scenes and raster. Resizing rebuilt both scenes at their new
bounds. The table replay also checks that low rows are hidden, the visible
order reverses, and the saved cohort and fit are identical.

All 17 native captures and the saved panel matched a fresh-build reference
from `4da1a96` with the AppKit raster cache enabled for fitted plots. That
reference still built and submitted both scenes on every fitted frame.
Against the original uncached path, the largest color difference was 4 out
of 255 in a channel and was confined to the plot area. These checks measure
rendering work and output on the synthetic fixture.

## Reproduce and inspect

```sh
python3 examples/investigation-tools/check.py
```

To reuse a matching installed environment, set `MOXI_PIXI_MANIFEST` to its
`pixi.toml`. The build still compiles the Mojo, Moxi source and native host in this
checkout. To keep draft captures outside tracked source, pass `--dest /tmp/moxi-i10`.

The check builds both executables; tests known OLS coefficients, residual signs,
training errors, edits, live/frozen semantics, Unicode persistence and the
inclusive boundary; checks malformed and unsupported JSON configurations; then
launches the replay build in five separate processes. The replay adapter
supplies AppKit mouse, text, key and resize callbacks. It performs no direct
mutation of the investigation model. Interaction assertions and independent
saved-file checks establish behavior; screenshots establish recorded appearance.

The [offline slideshow](../../artifacts/demo-slideshows/investigation-tools/index.html),
[capture manifest](../../artifacts/demo-slideshows/investigation-tools/manifest.json)
and [verification record](../../artifacts/demo-slideshows/investigation-tools/REVIEW.md)
retain steps, expectations, observed outcomes, source hashes, executable hash,
capture time, native environment, viewport sizes and the exact reproduction command.
The published walkthrough includes the original seventeen PNGs, offline HTML, short replay logs and saved JSON configuration. A second build of the integrated consumer reproduced all seventeen PNGs byte for byte.

Saved panels wrap the full accepted name and hypothesis, with membership mode
on its own line. Their height follows the native painter's line-fragment layout
with the actual font and column width, including fallback fonts and Unicode line
separators. Text taller than the column remains reachable with its native scrollbar.
The workbench keeps its normal single-line native editors and end navigation.

The scoped layout regression additionally exercises negative and scientific
notation in all three editors, native last-digit navigation/deletion/insertion,
no-op Apply without precision loss, invalid and pending edits, saving and
fresh-process reopening at 980×800 and 1140×860. It also saves and reopens the
accepted 64-character name and 140-character hypothesis and checks both frozen
and live mode remain independently visible:

```sh
python3 examples/investigation-tools/check_layout.py --dest /tmp/moxi-i10-layout
```

It retains native PNGs, source and executable hashes, exact saved JSON and short
assertion logs. The [layout verification](../../artifacts/demo-slideshows/investigation-tools/long-coefficients/REVIEW.md)
records the original clipping and the repaired layout.

The Unicode paint regression runs the same executable in four processes: create
and fresh reopen for frozen and live membership, at both supported sizes. It
compares the actual native label painter's complete raster with a tall reference,
with a deliberately shortened frame as a negative control. The checks include
63/139 `😀` followed by `Z`, maximum ASCII and CJK runs, Unicode line separators,
combining marks, mixed RTL text and emoji sequences, and an empty hypothesis.
They also check actual foreground pixels while editing a whitespace-padded
coefficient, native End/delete/reinsert, Apply, scrolling, and exact saved JSON:

```sh
python3 examples/investigation-tools/check_unicode.py --dest /tmp/moxi-i10-unicode
```

The output directory retains native captures, assertion logs, source/executable
hashes and each membership mode's saved panel. This is representative Unicode
coverage, not an exhaustive test of every accepted sequence or font/scale.

## Scope and limits

This delivers the staged cohort → explicit fit/residuals → alternatives → fixed
panel experiment. It is a separate consumer using existing Moxi workbench/plot
and I20 mechanisms. It does not add arbitrary import, an editable symbolic model,
a canvas/3D specimen link, or general panel authoring to the original data workbench.
The known synthetic curve is a numerical regression fixture. A better training
fit does not establish a scientific explanation, causation, or generalization.

Verification covers normal entry-point callbacks and actual local persistence,
including fresh-process reopen and failed file operations. Physical mouse/keyboard,
human repeated use, other operating systems, VoiceOver and the full repository
suite are outside this check. The parent owns the shared delivery ledger and index.
