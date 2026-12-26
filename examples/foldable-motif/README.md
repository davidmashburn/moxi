# Accordion study (V11)

Build the single-file editor from the repository root and open the output in a browser. The build uses a local C++20 compiler, Python 3 and Moxi's existing portable spatial core. The editor runs directly from disk.

```sh
examples/foldable-motif/build.sh /tmp/accordion.html
open /tmp/accordion.html  # macOS
```

The fixture repeats a rigid two-panel pleat three times across a rectangular sheet. Every panel has pitch *p* and depth 40 mm. Number the seven parallel sheet edges from 0 through 6. In millimetres, their cross-section coordinates are `((i−3)p cos θ, (i mod 2)p sin θ)`. The panel length is therefore *p*, the span is *6p cos θ*, and the peak rise is *p sin θ*. Tilt θ measures inclination from the table. Adjacent panels have an interior opening of 180° − 2θ. The model assumes ideal hinges and zero thickness.

Enter **Hinge opening** to set all five hinges together. A 90° opening sets 45° tilt. Only even openings from 30° through 180° correspond to whole-degree samples. Editing either angle updates the other field. Invalid entries clear the paired field and block Apply and handle edits until corrected or cancelled. As with pitch, numeric entry stays a draft until applied or used in a preview. Changing only the angle leaves the flat panel lengths unchanged.

The fixture has one shared fold angle. At 20 mm pitch and 30° tilt, crease 3 sits 10 mm above the table between neighbors 17.32 mm to either side. Moving it 5 mm sideways with those neighbors fixed would require panel lengths of 24.46 and 15.87 mm. Independent joint motion would need a rule for which other creases can move and how to preserve the sheet.

Moxi's `moxi::spatial::project` projects the unit-pitch sections and the two sheet-edge anchors through a fixed orthographic camera at build time. Orthographic displacements scale linearly with pitch. The browser composes the projected vertices for each edit from those samples. Every allowed whole-degree tilt has its own sample. The flat drawing uses the same pitch and panel IDs.

Pick a panel in either view, or use the active-panel control and arrow keys. Sweep the tilt for a preview, then press Escape or apply the edit. Exact pitch and tilt inputs share the same commit and undo history. Compare the starting and current span and rise in millimetres. Measuring crease 3 turns the anchored question into a height readout and overlays the endpoint's sweep on the folded surface. Attaching or undoing the measurement preserves pending inputs and previews. Its readout follows the displayed configuration.

Drag the right corner circle in either representation to change panel pitch (10–30 mm, in tenths). Drag the middle front crease circle up or down in the folded view to change tilt (0–75°, in whole degrees). Pitch in the folded view follows the projected sheet direction; tilt follows the crease endpoint through the same Moxi samples used for drawing. Pointer edits stop at the supported bounds. Flat paper exposes pitch; its unfolded geometry does not show tilt.

Tab to any circle for the same edit using arrows, Home/End for limits, and Enter to apply. Each circle reports its parameter and current value. Both views, the comparison and numeric fields preview together. Release leaves the preview pending; Apply edit or Enter commits one undo step. Escape or Cancel edit restores the committed patch, including during a captured drag. Invalid numeric drafts are rejected before direct editing; correct them or cancel. Valid numeric drafts participate in the next handle edit, as with the tilt slider. Undo is shared across both views, measurement attachment and document import.

## Save and reopen offline

Use **Export document** to download `accordion-v1.json`. In a fresh browser instance, open the built editor and choose **Import document**, then select that file. No server, account or browser storage is required. Reload still starts the fixture; import the file to resume saved work.

Opening is derived from tilt on import. Export includes committed pitch and tilt, the currently selected panel and whether the crease 3 measurement is attached. Numeric drafts, slider/handle previews and undo history are excluded. Export leaves those pending edits and history untouched, including invalid drafts. Import validates the entire file before changing anything. A successful import clears pending edits and creates one whole-document undo step, even for identical geometry. Undo restores the prior committed pitch, tilt, selection and measurement; it does not resurrect the discarded draft. Earlier edit and measurement undo steps remain available, with their existing behavior of preserving selection and preserving drafts when only measurement changes.

If you edit the draft, start dragging a handle, change the active panel, attach a measurement or undo while a valid file is loading, the editor cancels the import and keeps your work. Select the file again to replace it. If file reads overlap, only the most recent selection can take effect.

Version 1 describes this fixed six-panel, 40 mm deep fixture:

```json
{
  "format": "moxi-accordion",
  "version": 1,
  "pitch": 24.5,
  "tilt": 60,
  "selectedPanel": 5,
  "measuring": true
}
```

All six fields are required; extra fields and other formats/versions are rejected. Pitch must be a number from 10–30 mm in tenths, tilt a whole number from 0–75°, selection a whole panel ID from 1–6, and measurement a boolean. Pitch is checked after numeric parsing, without a tolerance for off-grid values such as 20.00000000001. The file limit is 16 KiB. Invalid JSON, invalid values and read failures report an error while preserving the current geometry, selection, measurement, pending inputs/previews and undo history. Correct the file and select it again to recover. Cancelling the picker leaves the editor unchanged.

## Repeat the check

With Node, Playwright and Google Chrome already present locally, run the following from the repository root. If Playwright lives outside the normal Node lookup path, set `NODE_PATH` to the installed package's parent directory. The first three checks use an offline browser context. The navigation check also serves the supplied HTML on loopback to exercise browser caching; it makes no external requests.

```sh
examples/foldable-motif/build.sh /tmp/accordion.html
node examples/foldable-motif/check.cjs /tmp/accordion.html /tmp/accordion-frames
node examples/foldable-motif/editing-check.cjs /tmp/accordion.html /tmp/accordion-editing
node examples/foldable-motif/document-check.cjs /tmp/accordion.html /tmp/accordion-documents
node examples/foldable-motif/navigation-check.cjs /tmp/accordion.html /tmp/accordion-navigation chrome
```

The check compares all 76 geometry samples with the analytic camera and unit-length constraints, exercises both picking directions, keyboard traversal, preview/cancel, edit/undo, range endpoints and invalid inputs, and checks the stacked layout at 390 CSS pixels. Regressions cover measurement attachment/undo during numeric drafts and slider previews, explicit cancellation without an implicit commit, and a pointer click at the center of the neighboring folded panel at 10 mm pitch and 75° tilt. The optional last argument writes six walkthrough screenshots plus four regression screenshots. Open the [offline slideshow](../../artifacts/demo-slideshows/v11-foldable-motif/index.html) for the recorded walkthrough.

`editing-check.cjs` checks shared opening against tilt entry, direct pointer/numeric parity for all three circles, real Tab traversal, arrow steps and endpoints, in-flight cancellation and limits, rejected drafts, every panel's centroid in each view at pitch/tilt bounds, and measurement interleaved with flat/folded edits and undo. It repeats these at 1180 × 900 and 390 × 844 CSS pixels, then checks the original offline deck's images and navigation. Its required output directory receives screenshots and a scenario record with source/build hashes. See the separate [current editing evidence](../../artifacts/demo-slideshows/v11-foldable-motif/flat-folded-editing/README.md); the original deck and captures retain their historical baseline.

`document-check.cjs` exports through the visible button and imports the actual download through the file chooser in a newly launched Chrome process. At 1180, 390 and 320 CSS pixels it checks committed-only exports with valid previews and invalid drafts, imported geometry/selection/measurement, reload/reimport, atomic undo and prior history, identical-geometry imports, schema/type/range/size rejection, synthetic file-read failure, cancellation, same-file correction, delayed reads during edits, overlapping file selections and boundary documents. The check verifies trusted input and change events for file selection. It uses Chrome DevTools Protocol chooser interception with cancellation enabled to verify a trusted cancel event. This requires Chrome support for that option and does not exercise the OS picker. It records exact sources/build hashes, scenarios, exported JSON and screenshots in its required output directory. See [saved-document evidence](../../artifacts/demo-slideshows/v11-foldable-motif/saved-document/README.md). Use temporary output directories to preserve historical captures.

`navigation-check.cjs` compares form controls, active panels, geometry readouts and actual exported JSON after Back and reload, then exercises the next panel selection and handle edit. It covers numeric drafts, handle previews and invalid drafts. Fresh documents restart the fixture; genuine cached documents retain their model, pending edits and history. Chrome must produce a real `pageshow.persisted` return on loopback for the check to pass. Pass `webkit` instead of `chrome` to run the same scenarios there; the evidence reports when that engine does not supply a cached return. Set `PLAYWRIGHT_EXECUTABLE_PATH` only when using an existing browser outside Playwright's default location. The output directory must not already exist; choose a distinct path for each build, engine and repetition. It receives results with the built HTML hash, exports and screenshots.

## Evidence limits

V11 covers the bounded geometric preview and comparison, including direct pitch editing in flat and folded views and direct crease tilt editing in the folded view. I01 is represented by promoting the crease question into a live measurement and undoing it at its original location. Arbitrary sketch-to-linkage formalization remains open. I21 is represented by the single tilt degree of freedom, editable length, endpoint trace, keyboard and pointer routes, preview cancellation and shared undo. Committed geometry, panel selection and measurement round-trip through a validated versioned document for this fixed fixture. Free-form notation and arbitrary joint dragging remain open; this is file export/import, without automatic saving or a general origami document model.

A maker trial is needed to assess prediction and intentional revision. Folding a measured paper sample and comparing it with the preview is still required to assess the influence of thickness, crease placement and material behavior. No physical, fabrication, independent usability or screen-reader assessment was performed.
