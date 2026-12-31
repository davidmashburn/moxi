# Read the demos one at a time

Start with an action, predict what survives the next frame, then check the linked source.
Each heading is a [build ID](README.md#listing-build-targets). To try one in a browser,
run `pixi run bash scripts/build_hosted_web.sh editors` and open
`output/hosted/editors/web/index.html`. Substitute another ID in both places. Ink uses
`vector-editor` and writes to `output/vector/web/index.html`.

The first 28 entries follow the [desktop catalog](../../src/moxi_demo/demo_entry.mojo).
Its source panels quote the linked lessons. A line containing `# …` marks omitted code.
The desktop task and the hosted screen can have different entry points. For instance,
`pixi run authoring-editors`, `authoring-shared` and `authoring-workspace` run
headless examples. Use the hosted screens or `pixi run demo-browser` for interaction.
The last three entries have their own screens outside the catalog.

## `hello-window`

Resize the window. [HelloWindow.build](../../src/moxi_demo/hello.mojo) formats the
integer width and height of the rectangle it receives. In the demo browser that
rectangle belongs to the preview, so the dimensions can be smaller than the window.

## `hello-component`

Find both greetings. [Greeting](../../src/moxi_demo/hello.mojo) assigns local ID 1
to each label. The parent mounts the two built views with offsets 100 and 200,
giving Ada and Lin distinct IDs 101 and 201. These children have no state to route back to.

## `editors`

Pin the first draft, reverse the list and move the pin above it. Type into the pin.
[Workspace](../../src/moxi_demo/authoring_examples/editors.mojo) looks up the original
key, so the last item now mirrors the edit. The pin has its own focus and selection.
Choose **New drafts** to retire those keys and clear the pin.

## `authoring-counter`

Press Increment twice. [Counter](../../src/moxi_demo/authoring_examples/counter.mojo)
stores 2 in the model. The next render reads that field for the label and binds the
same method to the button. The label never has to parse its previous text.

## `form`

Submit “Zoë”, then clear the field. [Form](../../src/moxi_demo/authoring_examples/form.mojo)
still shows the first submission because editing only changes `name`. Submit again
and the empty submission counts. The confirmation now reads “Submissions: 2”.

## `shared`

Change the left title and choose Apply. The untouched right draft becomes dirty
because [Draft.is_dirty](../../src/moxi_demo/authoring_examples/shared.mojo) compares
its local text with the current document. Revert copies the new title into the right
draft. Applying the right draft instead would overwrite the saved title.

## `workspace`

Edit Alpha, reverse the groups and close the first group. Beta disappears.
[Workspace](../../src/moxi_demo/authoring_examples/workspace.mojo) routes by group
key, and each group owns a second keyed collection of drafts. Choose **Reset drafts** to replace
Alpha’s drafts with a fresh one while preserving Alpha itself.

## `nested`

Type a name and press Two. [NestedState](../../src/moxi_demo/nested.mojo) lays out a
column and an action row. A single update method handles both, so selecting the
button changes the caption and leaves the input model intact.

## `composed`

Press Increment inside the child panel. The parent mounts a
[typed counter slot](../../src/moxi_demo/composed.mojo) with an ID offset. The slot
translates the target back into the child’s local IDs. Unlike the two greetings,
this child owns mutable state and can rebuild its part of the parent view.

## `wx-style`

Enter a name, choose Agent reset, then Approve reset. The
[control sampler](../../src/moxi_demo/wxstyle.mojo) stores a pending request ID and
enables approval only while that request exists. A narrow layout puts the two
related controls together on a second row. The desktop host can supply the icon
resource. Hosts without that image can show a placeholder.

## `theme`

Type into the sample field, then switch to Emerald Teal.
[ThemeShowcaseState](../../src/moxi_demo/theme_showcase.mojo) chooses new tokens
when rebuilding the recipes. The same state owns the input, checkbox and switch,
so changing the palette preserves their values.

## `interaction`

Select the next row, move it and sort the table. Follow the stable key in the
[collection lab](../../src/moxi_demo/interaction_showcase.mojo) as its index changes.
Try the nested menu, then the modal dialog. These are layers painted on one canvas.
Dismissing one layer can expose another. The canvas does not give each painted
item its own host focus target.

## `editable-showcase`

In the desktop Playground, change 22 to 8 in
[EditableShowcase.scene](../editable_showcase.mojo) and choose Run. The scene
draws fewer lines. The portable screen has no compiler. To repeat the experiment
there, change the default line count in the [shared scene](../../src/moxi_demo/editable_lesson.mojo)
and rebuild the app.

## `capability-walkthrough`

Advance a step and request an agent reset. Approval uses the pending request ID.
[The walkthrough](../../src/moxi_demo/capability_walkthrough.mojo) changes the step
only after successful execution on a fresh invocation. Replaying a result cannot
advance the lesson twice. Restart resets navigation and pending approval while
keeping the in-process bus and its history.

## `not-implemented`

Choose Use implemented counter, increment it and restore the placeholder. Reveal
the counter again. [The host](../../src/moxi_demo/not_implemented_demo.mojo) kept
the child slot, so the count survives. Report export stays unfinished throughout.
Use this pattern for missing functionality, never for an operation in progress.

## `row`

Choose Previous and then Next. [RowState](../../src/moxi_demo/row.mojo) tracks the
selected button by ID even as its caption changes. Narrow the window. The spacer
stays 32 points wide and the two buttons share the remaining room up to 140 each.

## `alignment`

Choose Start, Center and End at the same window size.
[AlignmentState](../../src/moxi_demo/alignment.mojo) changes the column’s horizontal
cross alignment. Its vertical justification stays centered. At a width of 500,
each 180-point control moves between x positions 24, 160 and 296.

## `wrapped`

Narrow the window until the paragraph takes another line.
[The body label](../../src/moxi_demo/wrapped.mojo) opts into wrapping and intrinsic
height separately. The preferred width sets where to wrap. A deterministic text
estimate determines how much vertical room the label requests. The host uses
its own font metrics to paint the lines, so line breaks can vary by host.

## `animation`

Watch the frame count and press Restart animation.
[The frame handler](../../src/moxi_demo/animation_demo.mojo) counts positive time
steps. A completed animation loops on the next positive tick without clearing the
count. Restart explicitly clears it. The [desktop command](../animation.mojo)
advances four fixed ticks for a repeatable trace.

## `plot-scene`

Resize the static fixture. [PlotSceneDemo](../../src/moxi_demo/plot_catalog.mojo)
builds a scene for the new canvas size and ignores input. The
[scene builder](../../src/moxi_demo/plot_scene_lesson.mojo) starts at local zero
so that the parent’s inset is applied just once.

## `plot-gallery`

Select a telemetry point and choose Next to inspect the linked scatter view.
[PlotGalleryDemo](../../src/moxi_demo/plot_catalog.mojo) marks the link stale
after a telemetry change and copies selection into the linked view when needed.
Editing the linked view does not send selection back. Previous from the first
panel wraps to the sixth. In the desktop component runtime the interactive plots
keep arrow keys even at a series boundary. Tab can leave the plot. Static panels
use the usual directional focus navigation.

## `plot-svg`

Resize, then choose Export SVG. [PlotSvgDemo](../../src/moxi_demo/plot_catalog.mojo)
serializes a fresh scene at the current canvas size. It offers markup through the
host’s file service. Rendering the preview, preparing the bytes and receiving a save
or cancellation result are separate steps.

## `fractal`

Drag a red handle, then increase depth. [FractalState](../../src/moxi_fractal/fractal.mojo)
shows a cheap complete preview while refining the raster in batches. The frame loop
checks elapsed time between batches. A deeper request can look unchanged once
subdivision reaches the pixel limit. Invalid depth text stays editable until Enter.

## `metal-scene`

Read the status beside the image. [The presenter](../../src/moxi_demo/metal_catalog.mojo)
reports readiness, frame count, vertices and a checksum when available. The same
geometry can appear through the vector fallback. Seeing the image alone cannot
establish which renderer ran.

## `ripple`

Drop a wave in the center, then hold a pointer over the basin.
[The screen](../../src/moxi_demo/ripple_app.mojo) requests more frames while a
contact or wave remains active. The [tank](../../src/moxi_demo/ripple_tank.mojo)
limits each step to 50 milliseconds and keeps up to 32 waves. The desktop variant
also responds to hover.

## `coretext`

Compare the sample and the reported run.
[The inspector](../../src/moxi_demo/text_shaping_inspection.mojo) asks the core
for system shaping and shows whether a portable estimate was used. The visible
sample is a separate label. Its appearance alone cannot prove native measurement.

## `harfbuzz`

Read the shaping status for the mixed-script sample.
[The font inspection](../../src/moxi_demo/text_shaping_inspection.mojo) supplies
candidate fonts to the [shared service](../../src/moxi/host_text.mojo). A linked
engine still needs usable fonts. An unavailable result reports an estimate without
guessing why the adapter could not shape the run.

## `formula-editor`

Edit X, switch to Y and return to X. [The axis editor](../../src/moxi_demo/formula_catalog.mojo)
keeps separate documents. On the source-entry fallback, enter `bad(` in X.
The invalid draft remains visible and Y stays intact. Correcting X clears the warning.
Hosts with typesetting support present a structured math editor.

## `spring`

Grab the weight off center. [SpringModel](spring_model.mojo) stores the grab
offset and accepts motion only from that pointer. Cancellation releases the weight
without applying the cancellation coordinates. Physics resumes with at most 1/30
second per tick. The slider sets an absolute value. Accessibility increments and
decrements adjust damping by 0.1 within the range 0 to 1.

## `counter`

Increment twice, then Reset. The [standalone screen](counter/application.mojo)
declares the card and its controls directly. Its [model](counter_model.mojo)
reuses the earlier authored Counter for increments and replaces that value on
reset. The two demos have independent counts.

## `vector-editor`

Draw one mark in Ink, undo it, then redo it. Follow
[the window’s input and document handling](vector-editor/application.mojo) from
a preview to a committed edit. A cancelled gesture must leave the document
unchanged. Compare that with Undo, which acts on a committed edit. The app checks
recovery capacity before admitting edits and uses the core’s document services
for imports and copies.
