# Moxi Ink

Moxi Ink is a drawing prototype with editable vector and pixel layers. The same [portable Mojo workspace](../mobile/vector-editor/application.mojo) and [geometry and document model](../../src/moxi_vector/) run on iPad, iPhone and Apple silicon Macs through UIKit and Mac Catalyst, on [ARM64 Android](web-and-android.md#native-android) through the NDK and native Canvas, and on the [web](web-and-android.md#web) through WebAssembly. The browser host accepts pen input from Wacom and other tablets when the browser exposes pen events. See the [platform test matrix](web-and-android.md#verification) for hardware limits.

The [application](../mobile/vector-editor/) uses portable Mojo throughout.
[Shortcuts](../mobile/vector-editor/shortcuts.mojo), document limits and editable
SVG recognition belong to the portable code. Moxi provides [document services](../../src/moxi/host_documents.mojo),
[tool icons](../../src/moxi/tool_icons.mojo) and [input and drawing APIs](../../src/moxi/app_host.mojo).
The shared host supplies the picker, storage, artwork and native input events.
The checks and benchmarks in this directory run separately from the app.
See the [application boundary](../../ARCHITECTURE.md#application-boundary).

[![A moth drawn and exported on the iPad simulator](fixtures/moth.svg)](fixtures/moth.svg)

The [moth](fixtures/moth.svg) is a real Plain SVG export from the app. Its 19 paths include cubic wings, stroked antennae, two tiny arc-based highlights and a rounded frame. Use it to practice editing, or start with a blank drawing.

## Paint alongside vectors

Open **Layers → + Pixels** to add a transparent pixel layer. Draw with a pen
or pointer. Open **Pixel brush** to adjust the brush or **Sample pixel** to
pick a color from that layer. **Eraser** clears pixels on the active layer.
Select a vector layer again to edit paths. Reorder layers, hide or lock them,
and adjust opacity or blending in the same Layers panel. Undo follows the
order you made edits across both kinds of layer.

On a vector layer, choose **Layers → Zoom → Fit layer** to frame the
objects on that layer. **Fit drawing** includes all visible layers. It
uses the bounds of unerased marks and the frames of bitmaps with stored
tiles, clipped to the page. Masks and clipping paths can leave extra space.
On large drawings these buttons become available as measurement finishes.
You can keep using the other controls while Ink scans the drawing.

On a bitmap, choose **Layers → Zoom → Fit layer** to frame the part of
the layer on the page, including transparent margins. **Fit selection**
frames one rectangle, ellipse, lasso or channel, including the feather
radius. For a color selection or a recalled mask, Ink finds the outermost
nonzero samples. Empty channels, inverted selections and combinations
of shapes have no frame. Both commands keep the current rotation.
**Fit page** restores the upright page. These controls
change the view only. Choose **Pan → Previous** to return to the prior view.

At 25% zoom or below, Ink averages blocks of pixels for display. Transparent
pixels contribute no color. Very fine patterns can still change as you pan,
since the screen samples this smaller preview. Painting, undo and export
continue to use the full-resolution layer.

To see pixel edges, open **Layers → Zoom → Pan** on a pixel layer and
turn on **Pixel grid**. Use **+** to reach 800% or higher. Choose **Done**
to draw with the grid still visible. It follows the page as you pan or
rotate and disappears below 800% or on a vector layer. The grid stays
out of the artwork, undo history and exports.

The diameter slider runs from 1 to 256 pixels, with extra room for small
sizes. Lower **Hardness** to fade the edge of the brush or clone stamp.
Light pressure narrows the stroke and can soften the center of a soft tip.
By default, overlapping passes keep the strongest coverage at each pixel.

Turn on **Pixel brush → Pencil** for crisp edges. The tip snaps to the
pixel grid. Set the diameter to 1 to edit individual pixels. Opacity and
selection coverage still apply. Tap **Pencil** again to restore the round
brush and its previous hardness.

Use **Brush spacing** for dotted strokes. The left end keeps a regular round
stroke continuous. Move the slider to space marks by 1–200% of the chosen diameter,
with a minimum step of one layer pixel. At 200% a full-width gap separates
the marks. Pen pressure changes their size while the distance stays fixed.
The pencil, brush, eraser and mask share this setting. Mirrored copies stay
in step. Turn on spray to let overlapping marks build up.

Choose **Pixel brush → Stroke → Tip** to change the brush footprint.
**Fixed** sets a long axis from 0° (horizontal) to 180°, clockwise on
the page. Lower **Roundness** for a narrower mark. At 20%, the short
axis is one fifth as wide, with a one-pixel minimum. **Pen tilt** turns
the tip with your pen. Hold it upright for a round mark and lean it over
to reach the chosen roundness. A mouse or a pen without tilt draws round
marks in this mode. **Round** restores the default brush.

Choose **Follow** to turn the tip with your stroke. Set **Offset** to
0° to run the long axis along the stroke or 90° to paint across it. A tap
uses the offset from horizontal. Once you move, the tip follows the
direction of the smoothed stroke. Pausing keeps the last angle, including
when spraying. Mirrored strokes reflect the tip as well as its position.
Follow works with a mouse, touch or pen and needs no tilt sensor.

In **Tip**, lower **Min opacity** to shade with pen pressure. At 0%,
half pressure gives half the brush opacity. At 50%, the same pressure
gives three quarters. Set **Min size** to 100% in **Stroke** to vary
opacity without changing width. Size curves only affect width. Return
**Min opacity** to 100% to disable opacity changes.

Raise **Jitter** in **Tip** to scatter marks around your stroke. At 100%,
each center can move up to one brush diameter in any direction. At 200%,
it can move up to two. The distance uses the size you chose, even at light
pressure. Each stroke gets a new pattern. A mirror reflects that pattern,
and Undo and Redo keep the original marks. Return **Jitter** to 0% to
place each mark on the stroke again.

Choose **Tip → Fade** to change **Opacity**, **Size** or **Both** along a
stroke. **Fade in** grows toward the pressure you apply. **Fade out** starts
at that pressure and tapers away. A size-only fade keeps a one-pixel tip.
Include opacity to fade all the way to transparent.

Set **Length** to the distance in layer pixels for one change. **Once**
holds the final value. **Repeat** starts over after each length. **Triangle**
alternates fading in and out. The distance follows the steady stroke before
jitter, so holding an airbrush still keeps its current fade. Each new stroke
or disconnected guide contour starts fresh. Choose **Off** to disable fading.

Fade, jitter, a shaped tip or pressure-sensitive opacity uses **Auto spacing** at the
left end of the spacing slider, with the same interval as spray.
Set a smaller interval for a smoother line at light pressure. A mirror
reflects the angle as well as the position of each mark. The pencil,
eraser and both kinds of mask share the tip. Saved artwork retains
the painted pixels.

Choose **Pixel brush → Stroke → Spray → Airbrush** to build up color by
holding still or passing over the same area. **Flow** sets how much of
the remaining coverage each mark adds. **Rate** adds 1–60 marks per
second at the current tip. Choose **Motion only** to build up with
movement alone. **Off** returns to the regular brush. Tap **Spray** on
the brush bar to reopen Stroke while spray is active without a mirror.

While spraying, **Auto spacing** places a mark every tenth of the
diameter as you drag, with a one-pixel minimum. Move the spacing slider
for a different interval. A paused frame catches up by at most four
timed marks per tip. Holding paints at the last reported position.
Opacity and soft selections still limit the result. Pencil, eraser,
layer masks and Quick Mask share the setting. Lift to finish a single
undo step or press Escape to cancel the stroke.

Choose **Pixel brush → Stroke → Texture** for **Grain**, a woven fabric
(**Weave**), or staggered **Dots**. Raise **Depth** to let more of the
underlying color show through. At 0% the stroke is solid. Use **Scale**
to set the size of each texture sample from 1 to 8 layer pixels. The pattern follows the layer, so
separate strokes line up even when you zoom or move the layer. Mirrored
tips sample the same pattern at their own positions. The pencil, eraser
and mask brush share the texture. Choose **Solid** to turn it off.

For your own texture, make a plain **Rectangle** selection up to
256 × 256 pixels inside a pixel layer. In **Stroke → Texture**, choose
**Capture**. The sample comes from the original pixels, before the
layer mask, effects and opacity. Return with **Done**, then **Deselect**
to paint outside the rectangle. You can switch layers or ink colors.

* **Alpha** repeats the sample's opacity. An opaque shape carries the
  current ink and a transparent gap leaves the canvas untouched at full
  depth.
* **Darkness** also uses brightness. At full depth, opaque black carries
  all the ink, gray carries less and white leaves a gap.

The sample stays fixed when you change the source. Capture a new sample
to replace it. Brush and Fill keep separate samples. You can use a
captured texture while painting a mask, then return to a pixel layer to
capture another. Reloading restores the painted pixels and clears the
temporary sample.

Choose **Stamp** after capturing to carry the shape with each mark.
The preview shows the unrotated tip. For a row of distinct marks, set
**Brush spacing** to 150%, tap **Done**, then **Deselect** and draw.
At automatic spacing, each step is 10% of the brush diameter or one
layer pixel, whichever is larger. Pressure changes the size of each mark.
You can also stamp along a guide or a selection outline.

The longer side of the sample fits the brush diameter. In **Tip**, use
**Fixed** to turn the shape or **Follow** to turn with the stroke.
At 100% roundness the sample keeps its proportions. Lower roundness
squeezes the sample vertically before rotation. **Round** uses the
original proportions and angle. Each side stays at least one layer
pixel wide, so very thin samples can appear thicker at small sizes.
Mirrors reflect the shape too.

Choose **Color** to stamp the original colors, even on another layer.
The preview shows what you captured. A new capture replaces the picture
and keeps Color on. Choose **Alpha** or **Darkness** to paint with the
current ink again. Erasing, layer masks and Quick Mask use only the
shape of a color stamp.

When marks overlap in one stroke, the strongest coverage at each pixel
wins. The first mark wins ties. With **Airbrush**, each new deposit
that raises coverage supplies the color until the pixel reaches its
limit. Increase spacing if you want each copy to stay distinct.

The sample supplies the edges, so hardness is disabled, and **Pencil**
snaps placement without removing intermediate shades. Tap **Stamp** again
to return to the repeating texture with its previous depth and scale.
Leaving Color this way selects Alpha.

Open **Pixel brush → Stroke** and raise **Steady** to smooth out small
wobbles. The tip trails your pointer by up to 32 screen points at any
zoom. Lift to finish at the pointer. Spaced brushes still leave their
usual gaps. The setting also works on masks and erasers. Return the
slider to the left for direct input. The Stroke button shows **Steady**
or the active mirror mode when a setting is on.

The same panel lets you tune how pen pressure changes brush size.
With **Min size** at zero, half pressure produces 75% of the diameter
on **Soft**, 50% on **Linear**, and 25% on **Firm**. Raise the minimum
to protect thin strokes or set it to 100% for a fixed diameter. The
pencil rounds to whole pixels. Pixel brushes, masks and erasers share
these settings. Vector brushes keep their own pressure controls.

Use **Brush speed response** in **Stroke** to change diameter as you
move. Slide right for **Fast · Thin** or left for **Fast · Bold**.
At full strength, a 20 px pencil with full pressure and zero minimum
draws a 4 px or 16 px line at 2,400 screen points per second. At 600
points per second both directions give 10 px. Zoom changes how much
of the page you cross at that speed.

The first tap uses pressure alone. A stationary lift or held spray
keeps the last speed response. Speed leaves opacity, spacing and
**Min size** alone. Choose **Neutral** to switch it off without
changing the other stroke settings.

To reuse a pixel brush, choose **Stroke → Presets → Store**, then tap
one of six slots. Tapping an occupied slot while **Store** is highlighted
replaces it. To recall a brush, tap its slot with **Store** and **Clear**
off. To remove one, choose **Clear** and tap its slot.

Presets keep pencil or brush, diameter, hardness, opacity, spacing,
stabilization, pressure and speed response, tip shape, jitter, fade and
spray. They leave the current color, texture, sampled stamp and symmetry
in place. You can use the same presets when painting a layer mask or
Quick Mask. Recalling one leaves the mask's paint direction unchanged.

These settings stay on this device or in this browser. Clearing local
app data can remove them. **Undo** applies to artwork and cannot recover
a replaced or cleared preset. Clear a **Damaged** slot before saving to
it. Reopen **Presets** to retry **Offline** slots.

Choose **Pixel brush → Stroke** to paint reflected copies on a pixel
layer or its mask. **Flip X** mirrors left and right, **Flip Y** mirrors
top and bottom, and **Both** paints four copies. Use the angle slider
to tilt the axes. **Radial** repeats the stroke around a center with
two to eight spokes. **Pair** adds a reflection to each spoke.

Use **Place** and tap the canvas to move the center. **Reset** restores
the page center for that mode. Tap **Done** to return to the brush.
The highlighted button shows the active mode. Open it and choose **Off**
to stop. Pixel and vector symmetry have independent settings.

The pencil, brush, eraser and mask share the pixel symmetry settings.
Selections clip each copy separately. Crossings keep the strongest coverage
and one Undo removes the whole stroke. Clone, retouch and fill work on
one location at a time. Very wide or fast strokes with many copies can
exceed the work limit. Ink cancels the whole gesture in that case.

Choose **Pixel brush → Retouch** to lighten with **Dodge** or darken with
**Burn**. Tap **Midtones** to cycle through highlights, shadows and back.
The bottom slider sets exposure. The selected range weights the effect by
the original pixel's brightness in encoded sRGB. Midtones peak at middle
gray, highlights at white and shadows at black. The brush moves each color
toward white or black and preserves alpha.

In the same panel, paint with **Blur** to soften edges or **Sharpen** to
increase local contrast. **Strength** mixes in the result of a 5 × 5 filter.
Blur can spread color into transparent areas unless you lock alpha. Sharpen
always preserves alpha. The selection limits where the brush writes, while
the filter can sample neighboring pixels outside it on the same layer.

Choose **Smudge** to pick up color under the tip and drag it across the
active layer. **Rate** sets how far the color travels. At 100% the tip keeps
its starting colors. At 0% it picks up fresh color at each step. Pressure
controls how strongly the tip deposits color. The tip picks up fresh
color when it reenters the selection or layer.

With **Flow** at zero, a tap alone leaves the layer unchanged. Increase
Flow to mix the current foreground color into each deposit, including
a tap. At 50% the mix contains equal parts paint and pickup. At 100%
only the foreground color reaches the layer. Flow is independent of
the normal brush opacity.

Dragging transparency over paint can erase it. Turn on **No erase** to
protect existing opacity while letting color spread into empty areas.
Lock alpha instead to keep the existing silhouette, including holes.

All five tools respect hardness and Pencil settings. Lift and paint again
to build up the effect. Tap **Retouch** again to restore the paint brush
and its previous opacity.

Choose **Layers → Duplicate** on a visible, unlocked pixel layer to
edit a copy. The new layer appears on top, with the same position, opacity,
blend mode and alpha lock. Undo removes the copy and selects its source.
The layers share unchanged tiles in memory. Each counts in full toward
the document limit so a copy saved without history can reopen independently.

Choose **Move layer** and drag anywhere on the page to reposition the
active image. The X and Y values show the top left corner in page pixels.
Negative values move part of the image off the page. The layer keeps all
its pixels, including those outside the page. **Center** aligns the image
bounds with the page center. **Reset** returns the corner to (0, 0).
Press Escape during a drag to cancel it. Tap **Move layer** again to paint.

In **Move layer**, use **Flip X** to swap left and right or **Flip Y** to
swap top and bottom. **Rotate left** and **Rotate right** turn the layer
90° around its center, rounded to whole pixels. Inspect the preview, then
choose **Apply transform** or **Cancel transform**. The operation moves
the entire layer, including pixels beyond the page, without resampling.
To turn just a selection, use **Copy to layer** first.

Use **Move layer → Rotate** for other angles. Drag **Angle** between
−180° and 180°, tap a preset, or step by one degree. Positive angles
turn clockwise. **0°** restores the original preview. Choose **Smooth**
for soft edges or **Nearest** for pixel art. The layer expands around
its center to fit the rotated pixels, including those outside the page.
Its mask rotates with it, even when disabled. **Apply transform** keeps
the preview as one edit. The page and other layers stay in place.

Use **Move layer → Shear** to tilt a pixel layer and its mask together.
**Shear X** shifts the top edge right relative to the bottom for positive
values. **Shear Y** shifts the right edge down relative to the left.
Drag **Shear distance** or step by one pixel. The value is the difference
between the two edges, limited to the layer height for X or width for Y
and the space left before the layer size limit. Switching axes starts
from the original layer and keeps the distance within the new range.
**0 px** resets the preview. Choose **Smooth** or **Nearest**, then
**Apply transform**. Apply twice to shear in both directions.

Choose **Move layer → Warp** to fit a pixel layer to a surface in
perspective. Drag a corner, or select its button and drag anywhere on the
canvas to move it by the same distance. This also works for corners hidden
by the controls or outside the page. Keep the four corners in order around
a convex shape. If the edges cross, Ink keeps the last valid preview.

Release to preview from the original layer. **Smooth** interpolates color
and opacity. **Nearest** keeps each sampled pixel intact. The mask follows
even when disabled. **Reset corners** restores the original shape, and
**Apply transform** commits one undoable edit. Large stretches can exceed
the tile or memory limit. For a smaller area, use **Copy to layer** first.

Use **Move layer → Scale** to resize the whole layer, including off-page
pixels. To change only how large the image looks on screen, use **Zoom**.

Scaling keeps the center fixed by default. Choose **Pin** to hold a corner
or the middle of an edge in place. For example, choose **Top left** to
keep an image aligned with the page margins as you shrink it. The pin
applies to drags, sliders and typed sizes. Change it to reposition the
preview at the same size. **100%** keeps your pin. Each new Scale session
starts at **Center**.

Choose **Drag** to show the resize frame. A square with a cross marks an
off-center pin. Drag one of the round handles on the free edges. Side
handles appear when there’s room between the corners. With **Link** on,
every handle keeps the original proportions. Turn it off to stretch both
dimensions independently with a corner or change just one dimension
with a side handle.

If a corner is hidden, start on the canvas away from the other handles.
Ink moves the nearest free corner on your side of the frame. If you
pinned a corner, dragging anywhere away from the handles moves its
opposite.
The frame and size readout move while the last preview stays in place.
Release to preview the new pixels. Choose **Drag** again to hide the
frame and inspect the edges before applying.

The sliders cover 25% to 400% of the original dimensions. For a smaller
or larger result, type an exact **Width** or **Height** from 1 to 1,048,576
pixels. For example, enter 128 for the width of a 1,024 × 640 layer with
**Link** on to make a 128 × 80 thumbnail. Outside the slider range the
thumb stays at the nearest end. The pixel fields show the exact size.

**Link** keeps the original proportions as closely as whole pixels allow.
Turn it off to stretch one axis. Turning it back on uses the scale set by
the width, capped to fit both sides. **100%** restores the original size.
An incomplete or out-of-range dimension keeps the last preview visible
and disables **Apply transform**. If Ink says **Try a smaller size**, the
original reappears. Enter a smaller size or cancel and crop the layer first.

**Smooth** averages pixels when shrinking and interpolates when enlarging,
accounting for transparency. Choose **Nearest** to preserve sharp pixel
art. Every preview starts with the original pixels. The layer mask follows
even when disabled. Check the dimensions, then choose **Apply transform**.
Undo restores the original samples and position. The page and other layers
keep their size. Earlier versions of Ink can’t replay a recovery journal
that includes an off-center resize.

With no selection, **Move layer → Trim** removes transparent margins from
the active layer. Even a faint pixel counts toward the bounds. Hidden color
in the removed margins returns with Undo. Check the new dimensions in the
preview and choose **Apply transform** to keep them.

To crop one layer, make a selection, open **Move layer** and tap **Crop**.
Ink keeps the rectangular bounds of the selection, rounded outward to whole
pixels and clipped to the layer. This includes the feather radius and
also applies to ellipses, freehand outlines and selection channels. For
example, **By color** keeps the area from the first to the last matching
pixel along each axis, including any gaps. Use **Copy to layer** for a
shaped cutout. Crop is hidden for inverted or combined selections and
empty channels. Check the dimensions and preview before applying. The remaining
pixels stay in place, the page size stays the same, and Undo restores the
original layer and position.

To limit painting, open **Pixel brush**, choose **Rectangle**, **Ellipse**
or **Lasso** and drag across the page. Release to return to the brush or
fill. **Invert** swaps the inside and outside. **Deselect** restores the
whole layer. Escape during a drag keeps the previous selection. With the
panels closed, Escape clears it.

With **Lasso**, trace around what you want to keep. The line from your
pointer back to the start shows where the selection will close. Where
the line crosses itself, alternate regions are selected. Turn on **Mask**
to check the result. Each outline can contain up to 1,024 sampled points,
with 4,096 across the selection. If Ink rejects a long or tangled outline,
the previous selection stays intact. Add smaller sections instead.

For straight edges, choose **Lasso** and then **Polygon**. Tap each corner
or drag to position it before lifting the pen. **Remove point** and Undo
step back one corner while Polygon is active. With three or more corners,
choose **Finish outline** to close the shape. If the outline has no interior,
remove a point and try again. **Cancel outline** or Escape between taps
discards the draft and keeps the previous selection.

To pick matching pixels, choose **By color** in **Pixel brush** (the target
icon on small screens). Tap a pixel on the active layer or drag and release
over it. **By color** reaches every match on that layer. Choose **Contiguous**
to stop at a boundary, following only neighbors to the left, right, above
and below. For example, to recolor just one of two blue eyes, choose
**Contiguous** before tapping it.

Raise **Threshold** to include similar colors. Zero matches exactly.
Ink compares alpha and each color component multiplied by alpha, so fully
transparent pixels match each other. The threshold is independent of Fill.
The mask appears automatically when the search finishes. It stays in place
when you paint over the sampled pixels. **Cancel search** keeps the previous
selection. Large connected searches stop at 8,192 visited tiles of 64 × 64
pixels. **By color** can select blank space without visiting empty tiles.

Choose **By color → Select alpha** to select the contents of a visible,
unlocked pixel layer. A half-transparent pixel gives half coverage. The
threshold and layer opacity have no effect. You can hide that layer and
edit another through the selection, which stays fixed on the page.

Combined selections have 4 MiB for mask pixels. A 64 × 64 tile uses 512
bytes for hard edges or 4,096 bytes if any pixel has partial coverage.
That fits 8,192 hard tiles, 1,024 fractional tiles or a mix of both.

To combine shapes, choose a selection tool again. Four buttons
take the place of Feather until you finish the drag. **Replace** starts
over. **Add** keeps the stronger coverage at each pixel, **Subtract**
reduces it toward zero and **Intersect** keeps the weaker coverage.
The guides show the drawn shapes in order, with green for
additions, coral for cuts and blue for intersections. They stay visible
even where the result is empty. Invert acts on the entire result so far.
The mode stays selected until you change it or deselect. You can combine
up to 32 shapes. Feather adjusts all of them together.

Turn on **Mask** beside Feather to see the result. Red covers protected
pixels, with a lighter tint where the brush applies only partially. The
preview samples the visible page at up to 512 × 512 pixels. Zoom in to
check fine edges. Closing the brush panel clears the preview. It never
affects the exported image or the full-resolution mask used for editing.

Use **Feather** to soften a selection by up to 64 pixels on each side of
the outline. A radius of 4 averages the selected area over a 9 × 9 pixel
square at each pixel. Thin regions can fade throughout. **Invert** preserves
the softness. A new selection keeps the radius until you deselect.

Choose **Edges** to reshape the selection. **Grow** extends it outward
and **Shrink** cuts it back. **Border** selects a band on both sides
of the edge. A radius of 4 makes an 8-pixel band along a straight edge.
The radius ranges from 1 to 32 page pixels. For Shrink and Border,
**Keep page edge** continues the nearest pixel beyond the page instead of
treating the outside as empty.

Each preview starts from the original selection. **Cancel** or Escape
restores it. **Apply** keeps the result as a page-sized mask, including
any existing feathering, and resets Feather to zero. You can soften the
result again or combine it with another shape. Only edits to the drawing
enter undo history. If the result exceeds the mask budget, the original
selection stays in place.

To paint along a path, choose **Edit**, tap a node, then choose
**Path → Copy guide**. Pick a pixel layer or add one. Open **Pixel brush**,
set the color and tip, then choose **Stroke guide**. Check the preview
and choose **Apply** or **Cancel**. Apply makes one undoable edit.
Use **Clear guide** to remove the temporary copy. Moving or deleting
the original path leaves the guide in place. Reopening the document
clears the guide and keeps any applied paint.

The brush follows open ends and lifts between contours. It uses full
pressure, an upright pen and no hand smoothing. Spacing, texture,
mirrors, fixed tip angles and motion spray still apply. The selection
and alpha lock constrain the paint. A guide can have up to 1,024 nodes,
8,192 flattened points and 1,048,576 pixels of total length. A stroke
that exceeds the work or memory limit cancels without changing the layer.

To outline a pixel selection, set the brush first. Make a selection and
choose **Stroke selection** beside **To path**. Preview both sides of
the edge, then choose **Apply** or **Cancel**. The selection stays active.
A copied path guide stays available separately.

Ink follows the page pixels with at least half coverage, including holes.
The brush straddles the edge and respects the layer bounds and alpha lock.
Use a smaller brush or a simpler selection if the preview hits its limits.
The outline can have up to 4,096 corners and uses the same total length
and brush work limits as a copied guide.

To paint inside a vector path, choose **Edit**, tap a node, then choose
**Path → Select pixels**. In Layers, switch to an existing pixel layer
with the arrows and close Layers, or choose **+ Pixels**. The selection
replaces the previous one without changing the drawing. You can move or
edit the path later without moving this selection.

The path’s fill rule determines which areas count, including holes.
Open ends meet along a straight line. Stroke thickness and color have
no effect. Curves are approximated within one eighth of a page pixel.
If a path has no interior, needs more than 1,024 outline points or has
too many crossings, simplify it and try again. A failed conversion
keeps the previous selection.

In **Pixel brush**, choose **To path** to trace a selection with the
current drawing color. To start from an image’s opacity, choose **By
color → Select alpha** first. Adjust **Threshold** from 1 to 255 to
include pixels with at least that much coverage. The default is 128,
about half selected. At 255 only fully selected pixels remain.

**Create path** adds the preview as a filled path on a new vector layer
immediately above the pixel layer. Drag a node to reshape it. Undo removes
the new layer in one step. **Cancel** or Escape leaves the drawing alone.
The original pixels and selection stay intact either way.

The outline follows pixel edges within the page and keeps holes. It
doesn’t smooth curves. If the trace needs more than 4,096 nodes or takes
too much work, try a simpler selection. If no pixels qualify, lower the
threshold to try again.

The selection stays on the page when you move a layer or switch layers.
It limits the pixel brush, eraser and flood fill, including fractional
coverage at the edges. Fill cannot cross unselected pixels. Sampling and
vector edits still work anywhere. The outline is a temporary guide and
disappears when you reopen the drawing. PNG exports the entire page.

To paint a selection, open **Layers** on a pixel layer and choose
**Quick Mask** beside the saved selections. On a phone, tap the brush
icon at the end of the slot row. Red covers excluded areas. With no
selection the entire page starts red. Use **Add** to select and
**Remove** to subtract. The eraser end of a pen reverses the current
brush. Reduce opacity for partial selection or hardness for a soft edge.

**Undo** and **Redo** stay within Quick Mask, with up to 64 recent strokes
depending on the size of the edits. **Cancel** restores the original
selection. **Use** returns to the pixel tools with the new selection.
If you remove everything, the empty selection still blocks painting
until you choose **Deselect**. To keep the result after closing the
drawing, save it in a selection slot.

To keep a selection for later, open **Layers** on a pixel layer and
choose **Save selection**. Tap **Selection 1/8** to cycle through eight
slots shared by the drawing. An occupied slot shows **Overwrite**.
On smaller screens look for **Slot**, **Save** and **Update**. You can
save while a layer is locked. The slot records coverage on the page,
including soft edges, independently of layer positions and masks.

**Recall** shows the selection in red mask view. **Set** replaces the
current selection. To combine with an existing selection, tap **Set**
to cycle through **Add**, **Subtract** and **Intersect** before recalling.
The current Feather setting applies to all shapes in a combination.
**Clear slot** removes the saved copy and leaves the active selection
alone. Saving, overwriting and clearing each take one undo step. Recall
changes only the active selection. Use editable SVG to keep saved slots
across sessions. They never appear in printed or exported artwork.

To hide pixels without erasing them, make a selection and open **Layers**.
In the **Layer mask** row, choose **From selection** (**Selection** on a
phone). Ink keeps the selected part visible and hides the rest. A soft
selection fades the image at the edges. **White** reveals the entire
layer and **Black** hides it. Choose **Replace** to take a new snapshot of
the selection. You can cancel a large conversion while it runs.

The mask moves with the layer. The selection stays on the page, so use
**Deselect** if you want to paint anywhere. Painting and **Select alpha**
still use the original pixels, even in hidden areas. **Disable** shows the
whole image temporarily. **Enable** restores the mask. **To selection**
(**Select** on a phone) replaces the current selection with the mask at
the layer's current position and opens the red preview. This works even
when the mask is disabled.

Choose **Paint mask** (**Paint** on a phone) to brush on an enabled mask.
**Hide** makes pixels less visible and **Reveal** restores them. The pen’s
eraser end temporarily reverses the direction. Set size, opacity and
hardness, or choose **Pencil** for a hard edge. A selection limits both
brushes. Each stroke has its own Undo step and leaves the source colors
and alpha intact. Choose **Done** to return to painting pixels.

**Invert** exchanges hidden and visible areas. A quarter-visible pixel
becomes three-quarters visible. Invert shares the original mask tiles
with Undo and works even when the mask is disabled.

Choose **Apply** to keep the current appearance and remove the mask.
Ink multiplies each pixel’s opacity by its mask coverage, even outside
the selection. Enable the mask and unlock alpha first. **Discard** removes
the mask and reveals the original pixels. Undo restores both the mask
and the previous pixels in one step for either command.

Use **Move layer** to flip, rotate, crop or scale the pixels and their
mask together. The mask stays aligned even while disabled. **Trim** uses
the visible pixels, so disable the mask first to include pixels it hides.
Cancel leaves both unchanged. Undo restores both in one step.

Duplicates and selection copies keep their own mask. Masks use the same
tile sizes and 4 MiB limit as selections. The drawing’s pixel budget
includes masks and past versions retained for Undo.

With a selection active, choose **Copy to layer** beside **To path**
(the overlapping squares on a small screen). The copy appears on top,
aligned with the source, with the same layer settings. It includes only
the selected part of the active pixel layer. Soft edges reduce opacity.
The original stays intact. Move the new layer to use the cutout elsewhere.
**Layers → Duplicate** still copies the entire layer.

Copies share unchanged tiles in memory. The document budget counts the
full size of each layer so saved copies remain within the same limit.
Cancel a large copy before it finishes or use Undo afterward.

Choose **Pixel brush → Fill** and tap a region on the active pixel layer.
Fill spreads across matching pixels that share an edge. Other layers do
not act as boundaries. At threshold 0 the colors must match exactly, with
all fully transparent pixels treated alike. Raise the threshold to include
nearby shades. The comparison uses the largest difference in alpha or in
a color channel multiplied by alpha, on a scale of 0 to 255.

Set the fill opacity with the slider beside the swatches. Choose **Cancel
fill** or press Escape during processing to undo the preview. A finished
fill takes one Undo. Touch **Fill** again to return to the brush.

To repeat part of your artwork, draw a plain **Rectangle** selection
on a pixel layer and choose **Fill → Capture**. Use an unfeathered
rectangle up to 256 × 256 pixels entirely inside the layer. Capture
reads the original pixels before the layer mask and opacity. Transparent
parts leave gaps. **Deselect** or choose the area you want to fill.

Choose **Fill → Pattern** to reuse the sample on another pixel layer.
Tap a connected area. The pattern repeats from that layer’s upper left,
so nearby fills line up. Threshold and fill opacity still apply. Choose
**Solid** to use the current color again. Ink keeps one sample until you
replace it or reopen the document. Filled pixels stay in the artwork.

Choose **Pixel brush → Fill → Gradient** and drag on the layer. The
first color fades to transparent by default. To use two colors, choose
the destination swatch, tap **Set end**, then choose the starting swatch.
The gradient covers the selection or, without a selection, the layer.

Open **Stops** to add up to eight colors between the ends. Pick a
swatch and tap **Add stop**. The first stop goes at 50%. Each new one
splits the gap after the selected stop, or the widest gap if there’s
no room. Use **Prev** and **Next** to select a stop. The top slider
moves it, keeping at least one percentage point between neighbors.
The bottom slider sets its opacity relative to the brush opacity.
Choose a swatch and tap **Set color** to recolor the selected stop,
or tap **Delete** to remove it. Tap **Done**, choose the starting
swatch again and drag. Dots along the guide mark the extra colors.

**Fade** temporarily skips the extra stops. Turn it off to restore
them. Adding, recoloring or adjusting a stop also turns off **Fade**.
The stop settings belong to the tool. Applying the gradient saves
the resulting pixels.

To color a photo by brightness, choose **Pixel brush → Fill → Gradient**
and tap **Map** instead of dragging. Try **Blue → Set end → Stops →
Gold → Add stop → Done → Red → Map**. Shadows turn red, middle tones
turn gold and highlights turn blue. **Reverse** swaps the ends. **Map
strength** controls how much of the original color shows through,
independently of brush opacity. **Fade** leaves the far end unchanged.

As in [GIMP Gradient Map](https://docs.gimp.org/3.0/en/plug-in-gradmap.html),
Ink looks up each pixel in the gradient from dark to light. Ink uses
rounded Rec. 709 luma on encoded RGB. Midpoint, transition, color space
and stop opacity apply. Shape, spread and canvas zoom have no effect.
Transparent areas stay transparent. **Apply** changes pixels inside
the selection or across the layer if nothing is selected. **Cancel**
returns to the gradient controls. Tap **Gradient** again to reach **Clone**.

Tap the shape name to cycle through six ways to shade the image.

- **Linear** changes color along the drag.
- **Radial** draws rings around the start point.
- **Bilinear** mirrors the linear gradient on both sides of the start.
- **Square** draws squares parallel to the layer edges. The larger of
  the horizontal and vertical drag distances sets the half-width.
- **Cone** starts along the handle and shades equally around both sides
  to the opposite direction.
- **Sweep** changes color counterclockwise through a full turn, with
  the first and last colors meeting along the handle.

Drag a dot along the guide to move a stop. The title shows its
position in the editor’s original order, even with **Reverse** on.
Lift to update the preview. Drag the line between dots or just
beside them to move the gradient. Drag either end to change its
length or direction.

**Reverse** mirrors every stop along the line. **Midpoint** shifts
the transition between each pair of stops and stays at the same
percentage when you reverse the gradient. **Center** restores 50%.

Tap **Straight** next to **Center** to cycle through six transitions.
The same transition applies to color and opacity.

- **Straight** mixes evenly on each side of the midpoint. At 25%, the
  first quarter of the gradient covers half the change.
- **Curved** follows a smooth power curve through the halfway mix.
  Move the midpoint away from 50% to see the curve.
- **Sine** softens both ends and changes fastest near the midpoint.
- **Fast start** and **Slow start** use opposite circular arcs. At
  the midpoint about 87% or 13% of the change is complete.
- **Step** switches directly to the next stop at each midpoint.

Turn on **Linear RGB** to mix light intensities. For example, black
and white meet at a lighter gray (188 instead of 128 on a scale of
0–255). Opacity stays the same. A fade to transparent uses a single
color, so switching color spaces has no effect on it.

Tap **HSV** to travel around the color wheel. With red at the start
and blue at the end, **HSV CCW** (counterclockwise) goes through green.
Tap again for **HSV CW** (clockwise) to go through magenta. One more
tap restores the default RGB mix. **Reverse** follows the same colors
in the opposite direction. To make a rainbow, use **Set end** with
the starting color, then choose either HSV direction. Equal hues
make a full turn. Gray stops use red’s angle on the wheel.
**Fade** keeps a single color in every mode.

Tap **Extend** to repeat the ramp,
then **Repeat** to reflect each alternate copy. The angular shapes
already cover the full turn. Choose **Apply** for a single undo step.
The saved layer contains the painted pixels. Choose **Cancel** to
discard the preview.

Choose **Pixel brush → Clone** and tap a source point on the active layer.
Paint elsewhere to copy pixels from around the crosshair. By default each
stroke restarts at the source. Turn on **Aligned** to keep the same offset
from the first stroke that changes pixels. A canceled or empty stroke
leaves the offset unset. **Source** lets you pick another point.
Tap **Clone** again to return to painting.

To retouch on a separate layer, add **+ Pixels** above the image, then
choose **Pixel brush → Clone → Exact**. Tap **From this layer** to cycle
through other visible pixel layers, starting below the destination. A
locked layer can supply a sample. **Raw layer** reads the original pixels
before masks, effects and layer opacity. Tap the source point and paint,
or choose **Registered** to copy the same spot on the page even when
the layers have moved. **Source** returns to picking a point. Changing
the source layer clears the offset.

Choose **Clone → Heal** to copy texture while matching the light around
the tip. For example, tap a clean patch of fabric and paint over a stain.
To borrow texture from another image, tap **From this layer** until its
layer number appears, then pick the patch. **Aligned** lets you continue
the same repair across several strokes.

Heal keeps the destination opacity. It needs visible pixels in both
images around the brush edge. Work on an existing image or a duplicate.
For a blank layer, use **Exact** to lay down pixels first.

Choose **Clone → Fixed** to stamp the same patch all along a stroke.
To stamp on a separate layer, use **From this layer** to choose the
original image, then tap the detail to repeat. If you switch from
**Registered** to **Fixed**, pick a point on the same source layer.
The crosshair stays put. Drag **Brush spacing** toward 200% for separate
copies. At zero, Ink places a stamp every tenth of the brush diameter,
at least one pixel apart. Spacing is shared with the paintbrush. Overlapping
copies build up opacity. **Fixed** clears the aligned offset. Choose
**Exact** to follow the pointer again.

Choose **Clone → Perspective** to copy a texture along a receding surface.
Tap four corners of a rectangle as it appears in the picture, going
around its edges in either direction. Tap a source, then paint on
the same side of the horizon. The crosshair tracks the
projected source as you draw. A row of bricks, for example, narrows as
you copy it toward the vanishing point.

To keep the original texture intact, paint on a new pixel layer above
it. In **Perspective**, tap **From this layer** until the original image
appears as **Raw layer** with its layer number. Pick the source on the
image. Switching source layers keeps the four corners and asks for a
new sample. **Registered** is available only in **Exact**.

**Aligned** carries the first placement across strokes. **Source** picks
a new sample on the same plane. **Redraw** starts the four corners over.
Switch to **Exact** for ordinary copying or **Heal** to match surrounding
light. The plane is a drawing guide. Only painted pixels enter history
and the saved document.

The brush reads the layer as it was at the start of each stroke, even
where the stroke overlaps the source. Transparent or out-of-bounds samples
leave the destination alone. Pressure changes the brush size. Opacity and
the selection affect the destination, so you can sample outside a selection
and paint inside it.

Choose **Layers → Effects** on a pixel layer to keep up to eight color
changes editable. Try **Invert RGB**, then **+ Add → Levels → Edit**.
The histogram shows the colors entering Levels, including the inversion.
It counts the whole layer by pixel opacity, even outside the selection
or behind the layer mask. You can move the sliders while Ink reads the
layer. **Stretch** and **Auto** use the finished histogram.

Use **Prev** and **Next** to select an effect, then drag **Effect opacity**
to mix its result with the colors entering that step. For example, set
**Invert RGB** to 50% opacity to turn every visible color gray. A later
effect sees that gray. The layer and its mask keep their own opacity.

Tap **Blend · Normal** to choose one of the 16 layer blend modes for
just this effect. **Multiply** darkens the image, while **Screen**
lightens it. For example, try **Invert RGB** with each mode. Use **Back**
to leave the choice unchanged. Each effect blends its result with the
colors entering that step, so moving the effect can change the result.

Ink applies the blend mode first, then mixes the blended color back into
the input at the chosen opacity. It rounds that mix to bytes before the
next effect and leaves pixel alpha unchanged. At 0% the effect keeps its settings
and contributes no color. Normal at 100% keeps the original file encoding.
To share with an older version of Ink that lacks blend modes or effect
opacity, bake the effects in a copy of your drawing.

For a targeted change, add **Curves**, choose **Edit**, and tap the
graph to add a point. Drag it to change the tone and lift to preview.
The histogram shows the input to that effect. Switch between **RGB**
and the three color channels to edit each curve independently. Turn
**Smooth** off to connect points with straight lines.

You can also add **Hue**, **Saturation**, **Grayscale** and **Threshold**
as editable effects. Try moving **Hue** before **Threshold** to see how
color changes affect the black and white result. A hue shift after
Threshold leaves black and white unchanged.

Choose **Grayscale → Edit** to compare five ways of converting colors to
gray. For a permanent edit, use **Pixel brush → Adjust → Grayscale →
Method**. Make a selection first to limit the change. The amount slider
mixes the gray back into the original color and keeps opacity intact.

| Method | How Ink chooses the gray | Pure red becomes |
| --- | --- | --- |
| Luma (default) | Rec. 709 weights on encoded RGB | 54 |
| Luminance | The same weights on linear light, converted back to sRGB | 127 |
| Lightness | Halfway between the darkest and brightest channels | 128 |
| Average | Mean of the three channels | 85 |
| Value | Brightest channel | 255 |

These are the five methods in [GIMP Desaturate](https://docs.gimp.org/3.0/en/gimp-filter-desaturate.html).
Ink works in 8-bit sRGB. Profiles and rounding can affect comparisons.
Bake the effect on a copy before opening a non-default method in older Ink.

Choose **Threshold → Edit** to isolate a range. Set **Cutoff** and **High**
to the same number to isolate one value. For example, choose **Green**
and set both ends to 64. Pixels with a green component of 64 turn white
and the rest turn black. Adjust the effect opacity to mix that result
with the original colors.

Choose **Colorize → Edit** for a single tint. Try **Sepia** for a warm
print or **Blue** for a cool wash. Drag **Hue** to choose the color,
**Sat** to change its strength and **Light** to move toward black or
white. Tap **−** or **+** for one degree or percentage point at a time.
**Gray** removes the tint and **Reset** restores cyan at 50% saturation
and zero lightness adjustment. Use effect opacity to bring some of the
original colors back.

To tint part of the image, make a selection and choose **Pixel brush →
Adjust → Colorize**. **Apply** changes pixels inside the selection and
preserves alpha. With no selection, even a 4K tint uses just [seven bytes
in the recovery journal](performance.md#saving-large-rgb-adjustments).
Both versions start from the same gray as **Grayscale → Luma**
and use it as HSL lightness. Ink weights encoded RGB, so the result
can differ from [GIMP Colorize](https://docs.gimp.org/3.0/en/gimp-tool-colorize.html).

Choose **Posterize → Edit** for broad bands of color. Drag the slider
or tap **−1** and **+1** to set the number of levels per RGB channel.
Try four levels for a print-like effect. Each channel rounds to 0, 85,
170 or 255, giving up to 64 colors before blending. Two levels give up
to eight colors. At 256 levels, Normal leaves the image unchanged.
To share with an older version of Ink that lacks Posterize, bake the
effect in a copy of the drawing.

For a channel swap, choose **Mixer → Edit**. In the **Red** output,
set Red to 0% and Blue to 100%. In **Blue**, set Blue to 0% and Red to
100%. Each output reads the same input colors. **Reset** restores one
output, while **Reset all** clears the mixer and its luminosity setting.

Use **Done** to return to the stack. **Earlier** and **Later** change
the order, **Hide** bypasses one effect, and **Original** previews
the source. **Apply** keeps the settings in the editable drawing. To
replace the source pixels with the visible result, reopen **Effects**
and confirm **Bake**. Baking removes hidden effects too.

To repeat an effect, select it and choose **Reuse → Duplicate**. The copy
goes immediately after the selected effect and starts with the same blend
mode, opacity, visibility and settings. You can edit either one independently.

To use the look on another pixel layer, choose **Reuse → Copy one** or
**Copy all**. Ink remembers one set of settings for the open drawing, even
if you cancel the preview. It copies no image pixels. Open **Effects** on
the destination layer. Tap **Paste** with the copied count on an empty
stack, or choose **Reuse → Append** to add the effects after existing ones.
Append stays disabled if the result would exceed eight effects.
**Replace all** previews the copied stack alone. Tap **Apply** to
keep the result as one undoable change. Reopening the drawing clears the
temporary copy.

Choose **Pixel brush → Adjust** to preview a change on the active layer.
With no selection, the preview covers the whole layer. **Brightness** moves
colors toward black or white. **Contrast** adjusts their distance from
middle gray. **Invert RGB** reverses each color channel. **Hue** rotates
colors up to 180° in either direction. **Saturation** moves colors toward
gray or full saturation while keeping HSL lightness fixed. Neutral colors
stay neutral.

While using **Adjust** or **Gradient → Map**, tap **Original** in the top
bar to see the layer before this edit, including its existing effects.
**Preview** brings back the result. Changing the adjustment also restores
the preview. **Apply** is disabled while you are looking at the original.

To compare both at once, tap **Split** or drag **Split position** in the
top bar. Like [GIMP’s split preview](https://docs.gimp.org/3.0/en/gimp-filters-common.html),
this shows the change on one side of the divider. The original starts on
the left and the result on the right. Tap **Turn** to compare top and
bottom, or **Swap** to put the result on the other side.

The divider follows the visible part of the page as you zoom. Drag the line
directly with a pen, finger or mouse to inspect different details. If the
system cancels the gesture, the line returns to its starting point. Tap **Split**
again to see the full preview. **Apply** still edits the whole selection
or layer. **Cancel** discards the change.

For large changes to the whole layer, Ink can [save a table of color
values](performance.md#saving-large-rgb-adjustments) for **Brightness**,
**Contrast**, **Invert RGB**, **Posterize**, **Equalize**, **Exposure**, **Levels**, **Curves** and
**Kelvin**. This lets a detailed 4K image survive edits that would
exceed the recovery record limit. Clear the selection first to use
this option. The change is still one undo step. Use **Effects** if you
want to adjust the settings again later.

To simplify colors in just part of an image, select it and choose
**Adjust → Posterize**. Set 2–256 levels per channel. The preview starts
at four. **Apply** changes the selected pixels and keeps alpha intact.

**Threshold** starts with Rec. 709 luma and turns values at or above the
cutoff white. Tap **Range** and lower **High** to narrow the white range.
Both endpoints count.
Values outside the range turn black. Choose **Red**, **Green** or **Blue**
to test one channel, **Value** for the largest RGB component, or **Alpha**
for opacity. Even when testing alpha, Ink keeps the original opacity
and leaves fully transparent pixels untouched.

Grayscale and Threshold use seven recovery bytes when applied to the whole
layer. With a selection, Ink saves the changed pixels. **Clear** reduces
alpha while retaining the hidden color and requires unlocked alpha.

Choose **To alpha** to lift a drawing off colored paper. Put a colored
vector shape beneath a scan, unlock the pixel layer’s alpha and try
**White**. White areas reveal the shape. A gray edge becomes translucent
black instead of leaving a pale rim. For light lettering on a dark page,
try **Black**. For colored paper, pick its color as the current ink before
opening **Adjust**, then choose **Ink color**. The swatch shows the RGB
values Ink will remove.

Start with **Transparent** at 0 and **Opaque** at 255. Raise Transparent
a little to lose faint paper texture. Lower Opaque to keep more of the
ink solid. **Reset** restores white and both defaults. **Cancel** keeps
the original pixels. **Apply** commits one undoable edit on this layer.

The controls follow [GIMP’s Color to Alpha](https://docs.gimp.org/3.0/en/gimp-filter-color-to-alpha.html).
Ink works in encoded sRGB bytes. Each channel measures distance from the
chosen color toward 0 or 255. The channel that needs the most opacity
sets the result. At the defaults, putting the drawing back over the same
paper color reproduces its appearance to within rounding. The adjustment
respects existing transparency and the selection, including feathered
edges. It leaves the RGB values of fully transparent pixels intact.

On a large scan, clear the selection first if you want to change the
whole layer. Ink can then [save the settings](performance.md#removing-a-paper-color-from-a-4k-scan)
in the recovery log. Selected edits save changed pixels and can hit
the record size limit.

In **Pixel brush → Adjust → Blur**, choose a radius up to 16 image pixels.
By default every pixel in the square has equal weight. Turn on **Gaussian**
to give nearby pixels more weight and soften the transition toward the edge.
Try 4 px on a high-contrast edge and switch **Gaussian** off and on to compare
at the same radius. Zoom changes the view while the radius stays in image
pixels. Both modes soften the outline unless alpha is locked.

**Sharpen** keeps alpha intact. Set **Radius** from 1 to 16 image pixels.
Try 1 px for fine lines and a wider radius for broad edges. **Strength**
adds up to 200% of the difference between each pixel and the average
in the surrounding square. The default 2 px radius gives a 5×5 square.
Turn on **Gaussian** for an unsharp mask. It gives nearby pixels more
weight in that average, concentrating the contrast boost closer to edges.
Toggle it to compare at the same radius and strength. Switching to
another adjustment resets the choice.
On narrow screens the percentage controls strength and the px value
controls radius.

Blur and Sharpen sample the active layer across selection edges
and change only the selected area. They weight colors by opacity and
repeat edge pixels at the layer boundary.

For a whole-layer blur or sharpen, Ink saves the filter settings in seven
bytes and recalculates the result when reopening the drawing. Clear any
selection first to use this on large images. With a selection, Ink saves
the changed pixels, which can exceed the 16 MiB recovery record limit.
Older builds cannot replay the new filter commands.

Choose **Kelvin** to adjust the color of the light. Tap **Original**
or **Intended**, then pick a preset or move the slider. The buttons
beside it change the selected temperature by 50 K. Try 6500 K to 3200 K
to cool an image, or **Swap** to warm it. **Reset** restores both to
6500 K. Equal temperatures leave the image unchanged.

Ink follows the [GIMP temperature controls](https://docs.gimp.org/3.0/en/gimp-filter-color-temperature.html).
It scales each linear sRGB channel by the original white point divided
by the intended one. The [Krystek approximation](https://doi.org/10.1002/col.5080100109)
can differ slightly from GIMP’s estimate. Ink accepts 2000–12000 K to
keep the blue divisor safely above zero. Results clip to 8-bit sRGB.

Choose **Mixer** to build each output color from the original red,
green and blue inputs. Pick **Red**, **Green** or **Blue** at the top.
For a red/blue swap, set Red output to 0% red and 100% blue, then
Blue output to 100% red and 0% blue. Each gain runs from −200% to
+200%. The buttons beside the sliders change a gain by one percentage
point. **Reset** restores the current row. **Reset all** restores all
three rows and turns off **Preserve luminosity**.

As in [GIMP’s Channel Mixer](https://docs.gimp.org/3.0/en/gimp-filter-channel-mixer.html),
the adjustments work together. Ink mixes in linear light, then clips to
8-bit sRGB. **Preserve luminosity** divides each row by the absolute
sum of its gains, expressed as factors. Two 100% inputs then average
instead of adding. A zero sum leaves the gains unchanged. This setting
can still change the brightness of individual colors. **Apply** edits the
selected pixels and keeps alpha and the separate layer mask intact.

Choose **Exposure** for a correction in stops (−10.00 to +10.00 EV).
With **Black level** at zero, +1 EV doubles the light reaching each
channel and −1 EV halves it. Use **+0.01** or **−0.01** for fine changes.
Raising the black level darkens shadows. Lowering it lifts them.
**Reset** returns both values to zero.

Ink follows the [GIMP exposure controls](https://docs.gimp.org/3.0/en/gimp-filter-exposure.html)
and [GEGL exposure operation](https://gegl.org/operations/gegl-exposure.html).
It subtracts the black level in linear light and scales the remaining
range so that 2 raised to the negative EV maps to white. A black level
at or above that white point leaves a near-binary result. The preview
clips to 8-bit sRGB and blends the selection once. **Apply** writes the
result to the layer, preserving alpha, hidden colors and any separate
mask. You can undo the edit, but cannot reopen its settings after applying.

To bring out detail in a narrow range of tones, choose **Pixel brush →
Adjust → Equalize**. Ink measures the selected pixels, then maps each
red, green and blue value to the fraction of samples at or below it.
Translucent pixels and feathered edges contribute less. Clear the
selection to measure the whole layer.

Like [GIMP Equalize](https://docs.gimp.org/3.0/en/gimp-layer-equalize.html),
this can shift colors. At 100%, a channel with only one value becomes
255 and a solid fill turns white. Reduce the amount to blend in the
original colors. Changing the amount reuses the completed scan.
**Cancel** restores the original. **Apply** writes the selected pixels
as one undo step and preserves transparency.

Choose **Levels** to set the darkest and lightest input values and their
output colors. Use **RGB** for a common correction or **Red**, **Green**
and **Blue** to correct a color cast. Raising **Gamma** above 1.00 lightens
midtones. Lowering it darkens them. Values at or beyond **Input black**
and **Input white** map to **Output black** and **Output white**. Reverse
the output values to make a negative. **Reset** clears the selected channel
only. Ink applies each channel first and the shared RGB curve second in
encoded sRGB, rounding once. Levels leaves alpha and hidden colors intact.

Levels shows the range of input values next to the histogram. The bars
count pixels in the active layer before the adjustment. Translucent and
partially selected pixels contribute proportionally. Transparent pixels
are ignored. **RGB** counts all three components together. The height
scale is logarithmic so small peaks stay visible. Curves shows the same
distribution behind the graph.

Use **Pick** to set all three color channels from the canvas. Choose
**Black** for a shadow, **White** for a highlight or **Gray** for a
neutral midtone, then tap the reference pixel. Like the all-channel
[Levels eyedroppers in GIMP](https://docs.gimp.org/3.0/en/gimp-tool-levels.html),
each pick sets red, green and blue separately. Gray adjusts each gamma
to aim for 128 before output scaling and the shared RGB curve. The master
and output settings stay unchanged.

Pick reads the active layer before this adjustment, even outside a
selection or on the preview side of **Split**. For an editable effect,
it includes earlier effects and ignores the layer mask. If the sample
is transparent, would cross an endpoint or needs a gamma outside
0.10–10.00, Ink keeps the old values so you can try again. **Back** or
Escape leaves the picker without applying the adjustment.

Use **Stretch** in Levels to set the input black and white points to the
darkest and lightest occupied values of the selected channel. Gamma and
output settings stay as you set them. Stretch is unavailable when there
are fewer than two distinct values.

Use **Auto** in Levels for automatic white balance. It sets input black
and white separately for red, green and blue. Like [GIMP’s White Balance](https://docs.gimp.org/3.0/en/gimp-layer-white-balance.html),
it ignores rare extremes. Ink skips up to 0.05% of the weighted samples
at each end. A channel with no remaining contrast stays as you set it.
The RGB master, gamma and output ranges also stay unchanged. Select any
channel to refine the preview before you apply it.

Choose **Curves** to adjust a particular range of tones. The graph runs
from dark on the left to light on the right. Tap the graph to add a point,
then drag it up to lighten those tones or down to darken them. Release to
update the image. Dragging the endpoints changes the output for black or
white. **Smooth** rounds the bends without overshooting adjacent points.
Turn it off for straight segments.

To make one sharp bend, select an interior point and tap **Corner**.
A diamond marks the point, as in [GIMP Curves](https://docs.gimp.org/3.0/en/gimp-tool-curves.html).
The lines on either side can meet at different angles. The rest of the
curve stays unchanged. Tap **Corner** again to round that bend. Turning
**Smooth** off straightens every segment and keeps your corner choices
for when you turn smoothing back on.

**Layer Effects → Curves** saves these choices with the layer. An editable
drawing or recovery record with corner points requires a build that
understands them. Ordinary curves keep their previous format.

Use **Pick** in Curves to choose a tone directly from the canvas. Tap
**Red**, **Green** or **Blue** and then a pixel to select its input on that
channel. **RGB** uses the brightest component after the three channel
curves. As with [GIMP’s Curves picker](https://docs.gimp.org/3.0/en/gimp-tool-curves.html),
you can add a point without estimating its position on the graph.

Ink selects an existing point at that input or adds one at the current
output, rounded to a whole step. Adding a point can change the smooth
bend nearby. Drag the point or adjust **Output** to change the tone.
Pick reads the same source as the Levels picker, including earlier layer
effects. Tap **Back** or press Escape to leave without picking.

Use **Prev** and **Next** to select a point and the **Input** and **Output**
sliders to position it precisely. **Add point** splits the widest gap.
**Delete point** removes an interior point. Each channel accepts up to
17 points, including both endpoints. **Reset** restores the current channel.
As in Levels, the master RGB curve follows the individual channel curves.
Curves preserves transparency and respects selection edges. Apply stores
the adjusted pixels. To try different settings afterward, undo the edit.

For other adjustments, use the slider to change the amount. Switching effects starts again from
the original pixels. **Cancel** or Escape discards the preview. **Apply**
writes the resulting pixels as one undoable edit. To keep an editable
original alongside the result, duplicate the layer before adjusting it.

To recolor existing pixels, choose **Layers → Lock alpha** (**Alpha** on
compact screens). Brush color and opacity change the tint without changing
how much of the background shows through. Transparent areas stay untouched.
Unlock alpha to extend the silhouette or erase. Each pixel layer remembers
its own setting, including in copies without history.

Ink saves the drawing in its library. **Files → Save a copy without history**
creates a separate editable drawing with the current layer contents, including
hidden layers. The original keeps its undo history. PNG exports a flattened
image of visible artwork. **Plain SVG** keeps visible vectors as paths
and embeds visible pixel layers as PNG images. Ink crops the images to
the page and removes color under fully transparent pixels. A layer with
large gaps or oversized artwork can contain several embedded images.
Other editors can change the paths and move the images independently.

**Open artwork** turns each embedded PNG or JPEG in a supported SVG into
a pixel layer. Select it in **Layers** to paint. Ink applies the JPEG’s
Exif orientation before fitting it to the page. If the SVG scales the image, Ink
uses **Smooth** to make pixels at the displayed size. Keep the source file
if you need the original resolution. Ink accepts images that land on whole
pixels after fitting and scaling. Linked files, rotation, clipping and shared
opacity groups have [import limits](svg_import.md).

Use **Save editable SVG** to keep the original strokes and pixel layers together.
Reopen it in Ink to keep painting anywhere in the original layer, even outside
the visible image. Each layer keeps its position, dimensions, alpha lock
and layer mask. PNG and plain SVG include the visible effect of enabled
masks. Editable SVG includes **masked pixels, hidden layers, pixels outside
the page and color under fully transparent pixels**. Choose **Plain SVG**
or **PNG** to leave that pixel data out of a shared file. Keep your library
drawing if you need undo history.

Pixel layers use 64 × 64 tiles of 8-bit straight-alpha sRGB. Transparent space
starts empty. Pixel data, paint masks and pixel undo buffers share a 64 MiB
budget per drawing. This excludes vector data, tile indexes, history metadata,
rendering surfaces and file buffers. Fill also tracks visited and waiting rows
for up to 8,192 tiles in temporary memory. A stroke or fill that exceeds a
limit is cancelled.

A stroke needs room for a working copy of each tile it touches. After the
first edit on a layer, small changes to occupied tiles can keep just the
differences for undo. For edits of up to 64 tiles, Ink stores runs of
changed pixels or a bitmap for each row, up to 4 KiB per tile. Identical
changes in a row share one color difference.

Denser changes to a single channel can use 4,097 bytes per tile. A stroke
in one color over clear pixels can use 4,613 bytes when pressure varies.
This includes a bitmap so undo preserves gaps and invisible colors.
If two or three channels change, Ink can keep just those channels at
4,097 bytes each. For example, adjusting RGB on an opaque photograph
can use 12,291 bytes per tile instead of 16,384. Undo and redo take
[extra time](performance.md#dense-color-edits) to rebuild one tile
at a time with 16 KiB of scratch space. Edits that do not fit these
formats keep whole tiles.

For [long strokes](performance.md#long-thin-strokes) that change 65 to
256 tiles, Ink can still keep differences on tiles where up to 256
pixels changed. A one-pixel line across 256 solid tiles can add as
little as 1,792 bytes to Undo. Longer strokes normally keep whole tiles.

For changes spanning more than 64 tiles, Ink can also store a
[reversible RGB change](performance.md#inverting-a-4k-image) in four
bytes per tile. For example, apply **Invert RGB** twice to an imported
3840 × 2160 photograph, then apply **Grayscale**. All three edits fit
in one drawing with no other pixel data. The first edit on a duplicated
layer still keeps the original tiles so Undo can restore shared storage.

Saving a copy can free room for edits when history occupies most of the
budget. Older versions of Ink may run out of room replaying a long history.

## Exchange layered artwork with GIMP

Choose **Files → Open artwork** and select an OpenRaster (`.ora`) file.
Ink creates a drawing with separate pixel layers above an empty vector
layer. It keeps the layer order, names, offsets, visibility, edit locks,
opacity, supported blend modes and selected layer. The active layer's
name appears in the Layers panel. Long captions are shortened, and
the Layers control keeps the full name for accessibility. Named layers
require a version of Ink that reads pixel table version 7.

Use a flat stack of up to 63 embedded PNG layers with whole percentages
of opacity from 1 to 100 and names up to 255 UTF-8 bytes. Convert groups,
unsupported blend modes and filters in a separate copy first. Ink reads
the source layers directly and ignores the viewer previews after checking
their archive integrity. It rejects an unsupported stack without replacing
your current drawing. The file, its unpacked entries combined, and the
decoded layers combined must each fit 64 MiB. The decoded limit counts
each 64 × 64 tile in full, including transparent areas.

To send edited layers back to GIMP, select a pixel layer and choose
**Files → OpenRaster**. Open the resulting `Drawing.ora` in GIMP.
It includes **hidden layers, pixels outside the page and color values
under full transparency**. Use **PNG** for a single rendered page when
sharing the original layer data would be inappropriate.

Ink also writes a merged image and a thumbnail for viewers. **Stop**
discards a running export before the save dialog opens. The page needs
whole pixel dimensions, at most 32,768 per side and 16,777,216 pixels
in total. The archive, including previews, must fit 64 MiB. Ink compresses
flat areas and uses the preceding row to compress repeated colors
across the full range of supported widths. This helps with vertical
stripes and horizontal color ramps. Detailed photographs can still
take more space than the original file and exceed the export limit.

Keep a **Save editable SVG** copy for work with vector artwork, extra
vector layers, masks, alpha locks, saved selections, adjustments or
Exclusion blending. Ink declines to write ORA when these features would
be lost. Neither export includes the undo history.

## Open or place a PNG or JPEG

Choose **Files → Open artwork**. A PNG or JPEG opens as a new drawing with one
editable pixel layer over an empty vector layer. Its page size matches the
image in pixels. Paint directly, add another transparent layer or select
the vector layer and raise it above the image to draw on top. Your changes
stay in the drawing library. They never overwrite the chosen file.

To add an image to the current drawing, choose **Layers → + Image**.
Each image becomes a separate layer at the top left at its original
resolution. The page stays the same size, so it can clip a larger image.
Undo removes the whole placement in one step. Choose **+ Pixels** for a
blank layer. All pixel layers and their undo history share 64 MiB of tile
storage. Each placement must also fit one 16 MiB recovery record, which
can rule out detailed images even when the compressed file is small.
For recovery, Ink splits rows where sharing colors or opacity saves space.
A fully opaque 2048 × 2048 photograph fits the record limit. Ink can also
store identical consecutive rows once when each row has a single run of
changed pixels. A solid 64 × 64 tile then takes 14 bytes in the journal.
For full opaque tiles, Ink also tries storing color differences between
rows. This can make a [detailed 4K gradient](performance.md#placing-a-detailed-4k-layer)
fit, though a noisy image of the same size can still exceed the limit.
All three methods preserve pixel values, including RGB under transparent
pixels. If placement is too large, **Open artwork** can load the image
as a separate drawing using smaller recovery blocks. The 64 MiB tile
budget still applies.

Ink reads earlier recovery records. Older builds cannot replay records
that use color differences, repeated rows or other encodings they predate. Save an editable
SVG before switching builds. Its pixel encoding is unchanged.

The [PNG reader](../../src/moxi/png.mojo) accepts still, non-interlaced
PNG with 8-bit RGB, RGBA or grayscale with alpha. Grayscale and indexed
images can also use 1, 2 or 4 bits per sample. Palette transparency, color
keys and RGB under zero alpha survive import. Ink assumes untagged color
is sRGB. RGB, RGBA and indexed PNGs can carry the same ICC v4 sRGB
display profile supported for JPEG below. The compressed and decompressed
profile must each fit in 64 KiB. Ink rejects animation, 16-bit samples,
EXIF, conflicting profiles and unsupported color metadata. Convert those
files to non-interlaced 8-bit sRGB first.

The [JPEG reader](../../src/moxi/jpeg.mojo) opens baseline and progressive
8-bit grayscale and YCbCr images with 8-bit quantization tables. Grayscale
uses 1×1 sampling. Color images need Y, Cb and Cr in that order (IDs 1, 2,
3), with 1×1 chroma and 1×1, 2×1, 1×2 or 2×2 luma sampling. Ink applies all
eight Exif orientations, including reflections. It uses nearest chroma
samples, so fine color edges can look different from viewers that smooth
the chroma channels. A color JPEG can include a single-segment ICC v4
display profile with the [supported sRGB matrix and parametric curves](../../src/moxi/srgb_profile.mojo).
Other profiles, CMYK and non-sRGB Exif color spaces are unsupported.
For those images, export a baseline sRGB copy with standard 4:2:0 sampling
and no embedded profile, or convert to a supported PNG.

Baseline JPEGs must use a single scan. Ink decodes one group of blocks
at a time directly into the final orientation. Progressive JPEGs can use
up to 64 Huffman scans with all quantization tables and metadata before
the first scan. Ink stores two bytes per coefficient, including padded
edge blocks, and releases each row of blocks as it writes the final tiles.
This temporary store must fit within the available image budget, up to
64 MiB. For example, a 4096 × 4096 progressive color image needs 48 MiB
with 4:2:0 sampling and exceeds the limit at 96 MiB with 4:4:4 sampling.

Input is limited to 64 MiB and 32,768 pixels on either axis. The image must
fit the 64 MiB pixel budget after rounding each dimension up to a multiple
of 64. A fully populated 4096 × 4096 image fits but leaves no space for a
paint stroke. Each reader validates its data stream through the end of
the file before staging a new drawing. Native hosts stream from a file.
The browser keeps the chosen file in memory during import.

## Run

On an Apple silicon Mac with Xcode, the appropriate SDKs and the repository's Pixi environment, follow the [locked setup](../../README.md#quick-start), then run these commands from the repository root.

```sh
pixi run bash scripts/ios_build.sh vector-editor mac
open output/mac-catalyst/vector-editor/MoxiHost.app
```

For a booted simulator, use its UDID in place of `$DEVICE`. The drawing library belongs to the app installation. Removing the app can remove the library.

```sh
pixi run bash scripts/ios_build.sh vector-editor simulator
xcrun simctl install "$DEVICE" output/ios-host-sim/vector-editor/MoxiHost.app
xcrun simctl launch "$DEVICE" org.moxi.vector-editor
```

`pixi run bash scripts/ios_build.sh vector-editor device` produces an unsigned generic iOS device build. Installing on physical hardware requires provisioning and signing.

See [Editing artwork](editing.md) for freehand Pencil curves and closed loops, color sampling, path repair, simplification, pressure profiles, paint, alignment, transforms, repeat patterns and operation limits.

## Draw the moth

1. **Sketch.** Tap the brush at the top, choose Sketch and draw a guide. Try the five colors or the native color well. The bottom slider sets diameter. Open the brush panel to adjust smoothing or hide the tools. The corner arrow brings them back. Each preset remembers its last color, size and smoothing during this session. Use **Tune → Store** on a pressure brush to save up to four favorites across drawings.
2. **Ink.** To build a solid silhouette from overlapping strokes, try [Blob → Merge](editing.md#paint-an-editable-silhouette). In Layers reduce the sketch opacity to 50%, lock the layer and add a layer above it. Use Ink for a round line, Taper for a variable profile or Angle for a broad nib. Tilt changes line width with the direction of a leaning Apple Pencil. Vertical Pencil, finger and mouse strokes use the Angle profile. Caps stay round. Use [Snapping → Ruler](editing.md#draw-parallel-strokes) to hatch shadows at a fixed angle or [Point](editing.md#draw-toward-a-vanishing-point) for converging lines. Choose [Point → Rings](editing.md#draw-concentric-arcs) to trace nested arcs. Choose **Tune** for minimum width and speed response. Try **Tune → Curve → Soft** for broader strokes under light pressure. In [Tune → Ends](editing.md#tune-a-pressure-brush), taper either end by length on lift. Use **Layers → Draw behind** to paint beneath an outline. Widths remain editable after saving. Use Fill to draw a solid freehand silhouette. Choose **Blob → Tune** for an elliptical nib that leaves editable outlines. Use **Width → Trim** to cut a gap in a pressure line. Choose **Eraser → Whole** for entire intersected marks or **Cut ink** to rub through pressure strokes. Undo restores one sweep. Large drawings show the cursor while hits accumulate. Use Cancel or Escape during processing to keep the original marks.
3. **Construct.** The target icon in Brushes toggles snapping for Pen anchors, shape corners and node moves. Choose Artwork for nearby anchors and centers, Grid for visible intersections or Guides to place your own horizontal and vertical references. A purple sight marks the snap. Choose Pen. Tap to place corners and drag to pull a pair of handles. Back removes the last anchor. Finish keeps the path open, Close joins its ends and Fill makes a solid closed shape. A pair of dragged anchors can describe an entire wing. On closed paths, choose **Path → Paint** and drag across the drawing with **Linear gradient** or **Radial gradient**. Shape a radial highlight with its second rim handle. Use **Eyedropper → Style** in Paint to fit the same shading and border to another path. Use Shape for ellipses, arcs, pie slices, chords, rectangles, rounded rectangles, polygons or stars. Toggle equal sides and fill or line before dragging. Choose **Shape → Type** for [lettering as outlines](shapes.md#lettering-as-outlines), or **Edit → Path → Type** to [slide a caption along a curve or around a badge](shapes.md#follow-a-path).
4. **Color line art.** Select crossing strokes with Edit → Box or Lasso. Choose [Bucket](editing.md#fill-spaces-between-strokes) and tap the spaces to fill. Check the pink links before filling across gaps. Apply keeps the original lines selected.
5. **Refine.** Choose Edit → Nodes and touch the artwork. Move an anchor or a cubic control, tap a segment to insert a node, or adjust a freehand stroke's width with its offset grip. Choose [Path → Points](editing.md#move-several-anchors) to lasso corners, sculpt a bend with pen pressure, insert points at curve extrema or rotate a selection around a pivot. Use **Outline** on a Pen stroke to try square ends, a bevel or a sharp miter before expanding it to editable curves. Use **Outline → Arrows** for arrowheads, round terminals and dimension bars at either end. Use **Path → Offset** for an inset or a sticker border around a closed shape, including holes. Use [Path → Knife](editing.md#slice-a-shape) to cut a filled shape into editable pieces. Turn on **Erase** to punch a hole or carve away a strip instead. **Path → Dash → Pairs** alternates long strokes, short strokes and dots, then expands them into editable outlines. **Path → Width → To ink** gives an open Pen path a pressure profile and converts it to editable samples. Undo restores the original handles. **Pen copy** fits the selected freehand line to editable curves. It keeps the original and places a copy 16 screen points down and right. The selected sample becomes an anchor and sets one constant width for the copy. Use Cancel during a long fit. Tight details can change below the half-screen-point centerline tolerance at the current zoom.
6. **Select.** Box and Lasso select artwork touched by the region on the current visible, unlocked layer. Drag the selection to move it. **Select same** (eyedropper on compact screens) uses the first selected mark on this layer. Choose **Same RGB** to ignore alpha, or match by fill, stroke, weight, opacity, kind or combined paint. Tap Cancel or press Escape to keep the previous selection during a scan. Stage a color in the well and tap Apply to recolor in one step. Each object's alpha survives.
   To reuse shading in another drawing, open **Paint → Eyedropper → Style → Saved styles**. **Store** saves the current appearance, including the border and gradient. Select a slot on another path to preview it before applying.
7. **Repeat.** [Reflect a finished selection](editing.md#reflect-a-finished-selection) across an edge or a line you place with **Transform → Mirror**. Use **Edit → Box or Lasso → Stamps** to save a selection locally and place editable copies in other drawings. Choose **Spray** to paint repeated copies or [Art brush](editing.md#bend-a-stamp-along-a-stroke) to stretch the artwork along a stroke. For a border use **Art brush → Pattern**. For an area select a closed shape and use [Pattern fill](editing.md#fill-a-shape-with-a-pattern). Duplicate offsets a copy. Mirror L/R and Mirror T/B place a reflected copy across the page centerline. **Transform** rotates and resizes artwork around the selection center or a pivot you tap on the page. Use the sliders for an arbitrary angle and 25–200% size, or tap the quarter-turn and half/double buttons. Choose whether to scale stroke widths. The blue preview shows centerlines for small selections and a bounding box for larger ones. Tap Apply to change the originals, Copy for duplicates or Cancel to discard the preview. Apply can [transform up to 65,536 dots in place](editing.md#arrange-and-repeat-the-motif). Copy allows up to 4,096 objects. Both share a 65,536-point limit that includes knots and derived curve samples. The copies become the new selection. After rotating, stretching or reflecting a copy, press **T** or tap **Copy again** to [repeat the transform](editing.md#repeat-a-transform). For a border or stitch line, select a guide path and the motif together, then use **Transform → Along**. Turn **Follow** off to keep the copies upright. Trash deletes the selection in one step.
8. **Inspect.** Pinch to zoom above or below fit, drag two fingers to pan and twist to turn the canvas. For a precise view, choose **Layers → Zoom**, enter a percentage from 0.1 to 6400 with up to two decimal places, then choose **Apply**. **1:1** (100%) maps one bitmap pixel to one logical canvas unit. The entered scale stays fixed when you resize the window. Zooming leaves the original pixels and brush diameter unchanged. Choose **Layers → Zoom → Pan** to drag the canvas with a mouse, pen or finger. **+** and **−** double and halve the view around its center. Choose **Done** or press Escape to return to your drawing tool. For a mouse or pen, open Layers and use the View angle slider or either quarter-turn button. Fit returns to an upright centered page. The view stays out of undo, SVG and PNG. Two- and three-finger taps undo and redo. Use the layer arrows to return to the guide, hide it, then reselect the ink layer.
9. **Save.** Open Files to choose a drawing or create a new one. Use editable SVG for a vector drawing. **Open artwork** creates a separate drawing from a supported file. Try selecting a wing in the supplied moth and pulling one of its handles. Quit and relaunch, then undo the edit.

Try a different color scheme in **Edit → Box → Select all → Palette**. Pin a color you want to keep, then [adjust the others together](editing.md#shift-several-colors-together) and compare with the original before committing.

Use [compound paths](editing.md#make-a-hole-or-group-separate-outlines) to cut a window in a silhouette, keep several islands under one gradient, or separate their outlines again.

In **Layers**, use ↑ and ↓ to select a neighbor or [arrange whole layers](editing.md#arrange-layers) with Raise, Lower, Top and Bottom.

For a closer look at a detail, open **Pan** and choose **Box zoom**.
Drag in either direction to frame the detail, or tap to double the zoom
around that point. The rectangle stays upright when you rotate the canvas.
Releasing returns to Pan. Press Escape to cancel the box, or start a
two-finger pinch to navigate freely instead.

In **Pan**, choose **Previous** to go back to the view before your last
pan, zoom or rotation. Changes with the angle slider count as one adjustment
until you leave the angle controls. Choose **Previous** again to switch back.
You can compare a detail with the whole page even after painting. Undo and Redo
still apply to the drawing. Opening a document starts a fresh view history.

With the page fitted, select a path in **Nodes** or a group with **Box**
or **Lasso**. **Fit selection** takes the place of **2×**. It leaves room
for the editing controls and keeps the selection active. Choose **Fit**
to return to the page. Press **3** on the canvas to frame a selection at
any zoom, including a simple pixel selection.

For keyboard navigation, press **H** to enter Pan and **H** again to
return to your tool. Use **=** to zoom in, **−** (the minus key) to zoom
out or **1** for actual size. These zoom keys also work directly on the
drawing canvas. Finish typing in any text field first.

With a hardware keyboard, focus the canvas. Use B for the brush, E for the eraser, P for Pen, V for Box, N for nodes, ⌘D to duplicate, Delete to remove the selection, Escape to cancel a draft or dismiss editing, L for layers, Tab for focus mode, ⌘0 for Fit, ⌘Z and ⇧⌘Z for history and ⇧⌘E for Plain SVG. Commands depend on the current tool, focus and document state.

## Draw the marigold

[![Ten petals and a ring of green dots created with Radial repeat](fixtures/marigold.svg)](fixtures/marigold.svg)

1. Open a new portrait page. In the top half, layer three narrow filled ellipses in gold, red and black. Place their lower tips just above the page center. Add a small green circle beside the top.
2. Use **Edit → Box** to select the four shapes. Choose **Transform → Radial** and set the count to **10 total**. The original counts as one. The outlines show where the other petals will land.
3. Tap **Copy**. The nine rotations add 36 independently editable shapes. Undo removes them together, including after a relaunch. Add three concentric dots at the center to complete the [43-path drawing](fixtures/marigold.svg).
4. Try 3–16 repeats. Tap to move the center, or tap **Page center** to restore it. Shorten the sweep to make a fan. Anything beyond the page is clipped. The copy limits apply to all new objects together, including derived curve samples. Cancel or Escape discards the preview or an unfinished repeat.

Open [the editable Marigold](fixtures/marigold.ink.svg) with **Files → Open artwork** to try changing individual petals. This copy has all 43 shapes. It starts a new undo history.

## Choose a file

| Operation | What it keeps | What to watch for |
| --- | --- | --- |
| Local drawing | Journal of edits, including undo and redo across launches | Let pending writes settle. Treat a recovery or unsaved warning as a reason to export before leaving. |
| Save a copy without history | Current document with editable marks and layer state | Starts a separate history. The original still occupies disk space. It can take more space to copy a pristine drawing. |
| Save editable SVG | Visible artwork and editable vector and pixel layers, including hidden and off-page data | Reopening starts a new history. External editors may change or remove the private data. Keep a separate original. |
| Plain SVG | Visible vector outlines and embedded PNGs | Freehand widths become geometry. Opening an arbitrary SVG is limited to the [import subset](svg_import.md). |
| PNG | Visible artwork on a transparent background | Raster output has a fixed resolution. Choose the scale in Files. |

On wider screens, Files shows the mark and layer counts, including artwork on hidden layers. Erased marks are excluded. **Journal** shows the space left in this drawing’s 128 MiB edit history after queued writes. It rounds down and does not measure device storage. Saving without history creates a separate drawing and leaves the original on disk.

A local drawing can be too large for interchange. Editable SVG allows a 110 MiB model and a 256 MiB file. Plain SVG has the same file limit, and the ordinary importer reads up to 32 MiB. On a large drawing you may see **Sizing data**, **Sizing tiles** or **Sizing art** before writing starts. Tap **Stop** to cancel. If editable SVG is unavailable, try a copy without history for continued editing or Plain SVG for visual exchange. Test a saved copy before deleting the original.

If **Stroke full** appears, lift to finish the current line before drawing more. If **Drawing nearly full** appears, open Files and save a copy without history. The app opens the new copy. Confirm the artwork is intact and check Files for remaining space before continuing. **Edit too large** means the latest operation was skipped. The previous artwork and redo history remain available. If saving is busy, wait for earlier edits to finish and retry. A disk-full or unsaved warning is different. Keep the window open and export the current artwork to storage with space available.

If a file contains an unsupported SVG feature, opening should fail as a unit. A local edit to an imported drawing does not overwrite the source. Use the [library notes](library.md), [editable format](drawing_svg.md) and [PNG notes](raster.md) for implementation details.

## Verify

```sh
pixi run bash scripts/test_vector_editor.sh
pixi run bash scripts/test_mobile_apps.sh
pixi run python3 scripts/apple_boundary.py
pixi run mojo run -I src -I examples/mobile/vector-editor examples/vector_editor/color_check.mojo --million
```

Set `MOXI_VECTOR_INKSCAPE=1` for the optional Inkscape round-trip checks. The Python running the validation script needs Pillow. For a manual regression, repeat the drawing steps, then force a fresh launch after a move, recolor and multi-object deletion. Undo each in reverse and check that the layer order, opacity and anchors return. Compare Plain SVG in Inkscape and inspect PNG over a checkerboard. Repeat in portrait, landscape and a narrow window.

## Scope

This prototype covers freehand illustration, editable paths, selection and interchange. It has no full SVG DOM, text layout, mesh gradients, live Pathfinder stacks, Illustrator file reader or print workflow. A million simple objects in a benchmark does not establish a million arbitrary paths on iPad. Read the [performance notes](performance.md) for what was measured and which limits can be reached first. Physical Pencil latency, palm rejection, memory pressure and sustained frame pacing require hardware measurements.
