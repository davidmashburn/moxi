# Editing artwork in Moxi Ink

Try this with the [editable marigold](fixtures/marigold.ink.svg) or draw a leaf with Pen. **Edit → Nodes** works on one object. **Box** and **Lasso** work on a set of objects on the visible, unlocked current layer. Keep a copy in editable SVG to retain the pressure samples, author paths, hidden artwork and layer settings. A newly opened SVG starts its own undo history.

## Arrange layers

Open **Layers**. The arrows select a neighboring layer. **Raise** and **Lower** move the current layer by one level. **Top** and **Bottom** move it to either end. The second number in **L2 · 1/3** means layer 2 is at the bottom of three. New layers start on top. Lock protects marks from editing. You can still move a locked layer, hide it or change its opacity. Undo restores its previous position. Plain SVG writes only visible layers in paint order. Editable SVG retains the full stack.

Select marks with **Edit → Box** or **Lasso**. Choose **Align → Layer** to move the selection to the layer **Above** or **Below**, or collect it on a **New layer** at the top. The numbers identify neighbors in the current stack. Hidden and locked destinations are disabled. The selection stays in place on the page, in order above existing artwork on the destination. Its appearance can change with layer opacity. Undo restores the old positions and removes a newly created layer in one step.

Each move uses one additional history slot per selected mark, up to 65,536 per action within the 1,048,576-slot drawing limit. **Files → Save a copy without history** reclaims vacated slots in the copy. Keep the original if you need its undo history.

### Draw inside a shape

Draw a closed shape, then choose **Edit → Box** or **Lasso** and select just that path. Open **Align → Layer → Inside**. Ink adds a layer immediately above the shape and returns to drawing. Try crossing the edge with a wide stroke. Only the part inside the boundary appears. A hole in a compound shape stays open. The original path remains visible below the new work. Move or edit it independently.

Use **Layers → Outline** to inspect the full paths. Selection, snapping and erasure operate on those full paths. The eyedropper samples visible artwork through the holes. Moving an object to or from this layer changes which parts appear. **Layers → Release** reveals everything on the layer, including the hidden ends of strokes. Undo restores the boundary.

Inside accepts a closed path with at most 1,024 anchors on an editable layer that has no clip. Convert freehand fills to paths first. The boundary is a fixed copy, independent of the original paint, thickness and later edits. It travels with its layer when reordering. Use editable SVG to preserve all of this information, including hidden layers.

## Line up artwork with guides

In **Brushes**, turn on **Snapping** and choose **Guides**. Choose **Vertical** or **Horizontal** (**+ V** or **+ H** on phones), then tap or drag on the page. Use **Move** to drag a line or **Remove** to tap one away. Tap close to the line, preferably away from intersections. Escape cancels a drag. **Back** returns to Artwork snapping.

Each axis snaps independently within ten screen points. Use a pair of guides to place a Pen anchor, a shape corner or an existing node at their intersection. Freehand strokes ignore guides. The 32 available lines stay in page coordinates as you zoom. Turning off snapping hides them. They work on locked layers, leave undo and exports alone and disappear when you reopen the drawing.

## Place points on a grid

Open **Brushes**, enable **Snapping** with the target and switch **Artwork** to **Grid**. Use the arrows to set spacing from 4 to 256 document units. Zooming out can double the displayed spacing repeatedly to keep lines legible. Only visible intersections within ten screen points attract a Pen anchor, a Shape corner or a moved node. The purple sight shows where the point will land. Freehand strokes keep their original motion. Guides stay out of saved artwork and exports.

## Draw parallel strokes

In **Brushes**, choose Ink, Sketch, Taper, Angle, Tilt or Blob. Turn on **Snapping** with the target icon. Choose **Artwork → Ruler**. Five blue lines show the direction. Start anywhere and draw in either direction. The single line through your contact point stays fixed until you lift. Change pressure or double back along it to vary the width. Mirroring copies the constrained stroke.

Use **−15°** and **+15°** for quick changes or drag the slider for individual degrees. Positive angles run clockwise on the page. Tap the angle to return to horizontal. Rotating the view keeps the same direction on the page. The line can extend past the page edge. Speed response follows motion along the ruler and ignores motion across it.

Turn off **Snapping** to draw freely without losing the setting. Node drags and erasing stay free while the ruler is selected. **Back** returns to artwork snapping. Choosing Pen, Pencil, Shape or Fill also leaves the ruler. The angle and guide lines stay in this session and never enter undo or exports.

## Draw toward a vanishing point

In **Brushes**, turn on **Snapping** and choose **Point** beside Ruler. The blue crosshair starts at page center. Draw from anywhere on the page toward the crosshair or away from it. Each stroke follows its own line through the same vanishing point. You can continue past the crosshair or reverse direction. Starting less than two screen points from the center leaves that stroke freehand.

Choose **Move point** (**Move** on smaller screens). Tap or drag to position the purple crosshair anywhere on the page, even over a painted object. Lift to set the point. **Cancel** or Escape leaves it where it was. **Center** returns the point to the middle of the page. **Ruler** recalls the parallel angle and **Back** returns to artwork snapping.

Point on its own guides pressure brushes toward one target. It leaves existing artwork unchanged. The point and its reference lines disappear when you reopen the drawing. The strokes remain editable.

## Draw in two-point perspective

For a street corner, open **Brushes → Snapping → Point → 2-pt**. Start at the corner and draw a roofline toward the **Left** crosshair. Switch to **Right** for the other roofline and **Up** for a vertical edge. Draw in either direction. You can leave the controls open while sketching. Up stays vertical on the page when you rotate the view.

Select **Left** or **Right**, tap **Move** and drag the point. Both points follow the horizon up or down. You can drag beyond the page edge. The handles stop short of crossing. Use **Cancel** or Escape to keep the old horizon. **Reset** restores the two points halfway up the page and selects Left. **Back** returns to the separate single point. Only the strokes are saved.

## Look up at a tower or down into a street

From **2-pt**, choose **Up → 3-pt**. Draw from the base of a tower toward the **Third** crosshair. The two wall directions still use **Left** and **Right**. To look down instead, select **Third → Move** and drag below the horizon. The third point and horizon can cross but stop short of landing on each other. If you start a stroke directly on a crosshair, the brush moves freely for that stroke.

**2-pt** returns to parallel verticals. **3-pt** recalls the third point unless the horizon now runs exactly through it, in which case the crosshair shifts clear. **Reset** restores the default points for the current mode and selects Left. The guides disappear when you reopen the drawing.

## Draw a pinwheel or flower

Choose **Brushes → Shape → Star**. Set the tip count with **−** and **+**.
The slider next to the tip count changes the inner radius. Turn on
**Equal sides** to keep the tips on a circle as you drag.

- For a pinwheel, try five tips, 50% inner radius and 45% **Twist**.
  Twist moves the valleys clockwise toward the next tip. Move left of
  center to reverse the direction. The center snaps to zero.
- For petals, raise **Round** to 100%. The tips and valleys stay in place
  and each edge becomes a curve. Return to 0% for sharp edges.
- Switch to **Polygon** for a separate Round setting. Try four sides and
  50% for a soft diamond. At 100% the sides follow an ellipse.

Drag to preview, then lift to keep the shape. Change the sliders before
drawing the next one. To reshape an existing star, use **Edit → Path**
and move its points or handles.

## Draw an editable spiral

Choose **Brushes → Shape → Spiral**. Drag from the center to the outer tip. Move farther out to increase the radius. The tip stays under the pointer, subject to snapping. Adjust the number of turns with the slider or change it by a quarter turn with **−** and **+**. Tap **CW** or **CCW** to change direction, measured from the inside out.

* **Even** leaves equal space between windings. **Opening** (**Gap** on a phone) sets the inner radius from zero to 90% of the outer radius.
* **Coil** draws a tightening curl. **Keep** sets the radius retained each full turn inward. At 50%, successive turns have half, then a quarter, then an eighth of the outer radius.

Spirals use the stroke color and width. Equal sides and fill become available again on supported shapes. Lift to finish, then use **Edit → Path** to adjust individual nodes. The finished object is an open cubic path. Changing spiral settings affects future drags. The tool allows a quarter turn through twelve turns and targets 0.1 point of interpolation error at creation zoom. If it would need more than 1,024 cubic segments, try a smaller radius or fewer turns.

## Draw concentric arcs

With a pressure brush, open **Brushes → Snapping → Point → Rings**. The five blue circles show the center and scale. Start anywhere between them or beyond them. The single circle that appears under your pen passes through the spot where you touched down. Draw part of a circle, reverse direction or bring the pen back to the start. Lift and touch down at another distance to change the radius. Use **Move point** or **Center** to move the shared center for both Rings and Point.

Start within two screen points of the center for freehand. During a guided stroke, moving into that zone or jumping more than a quarter turn in a single event holds the last position. Pressure can still change. Turn off **Snapping** for ordinary drawing, or choose **Back** to snap to artwork.

Rings temporarily bypasses position smoothing and Steady so the sampled positions stay on the circle. For pressure strokes, Ink adds points between widely spaced contacts and blends the two widths along the arc. Predictions disappear when the pen lifts. Blob keeps its own outline fitting.

Ink aims for a quarter point of error at drawing zoom. It uses at most 16 segments per gap and 2,048 extra points per stroke. Very large sweeps can still show straight edges. If a stroke runs up against editing, symmetry or recovery limits, Ink drops extra detail to keep the original contacts. Use the Ellipse shape for a complete geometric circle. Only the brush marks appear in the saved drawing.

## Trace nested ellipses

Open **Rings → Oval**. Tap **100%** to start at half height, or drag the slider to set the short axis from 25% to 100% of the long axis. Tap the percentage again for circles. **Wide** switches to **Tall** and vice versa. You can draw directly with the settings open. **Done** brings back the center and guide controls.

To tilt the ellipses, choose **Ruler**, change the angle, then choose **Back → Point → Rings**. Both tools share this angle. Tap the degree value in Oval to level them. The center, proportions and angle stay fixed as you lift and draw another arc. They reset when you reopen the document.

The two-point center zone stays circular. The quarter-turn limit applies after stretching the ellipse into a circle. Blue outlines use one rotated ellipse per ring at any zoom. Saved pressure, taper and tilt work as on a circular guide.

## Tune a pressure brush

Choose **Ink**, **Sketch**, **Taper**, **Angle**, **Tilt** or **Blob** and tap **Tune** next to the smoothing slider. Raise **Min** to thicken faint marks. Move the speed slider right to make quick strokes thinner, or left to make quick strokes bolder than slow ones. Center turns the effect off. **Reset** restores the 10% minimum and linear pressure, turns off speed, Steady and pressure smoothing and resets Blob’s nib to a circle with a stored angle of −30°. Try a slow turn followed by a flick. The brush remembers these settings until you reopen Ink. The drawing saves each actual width.

For broad and fine strokes with the same pen, choose **Angle → Tune**. Set **Angle** to 0° and **Roundness** to 25%. At the same pressure a horizontal line is now a quarter as wide as a vertical one. Rotate the nib to 90° to swap them. Positive angles turn clockwise on the page. **Reset** restores −30° and 20%, the settings used by earlier Angle favorites.

Angle records editable widths along the stroke. Its dots, caps and joins stay round. Choose **Blob** for an elliptical footprint at the ends as well. Each tool remembers its own nib, and **Store** saves it with the other brush settings.

Open **Tune → Curve** to change how hard you need to press. The graph shows pressure from left to right and the fraction of available width from bottom to top. At half pressure, **Soft** gives you 75% of the range from Min to full width, **Linear** gives 50% and **Firm** gives 25%. Drag the slider to choose any midpoint from 10% to 90%. For a 10-unit brush with Min at 20%, half pressure gives 8 units with Soft, 6 with Linear or 4 with Firm. All three still reach 2 units at zero pressure and 10 at full pressure, before speed, tilt or taper. At Min 100% the curve has no effect. Tap **Tune** to return or **Done** to draw.

If a line follows your pen but its weight flickers, try **Tune → Curve → Smooth pressure** (**Smooth** on a small screen). Each interior reading gets half its weight from the pen at that point and a quarter from each neighbor. The tip stays under the pen. The previous width settles as the next reading arrives. The first and last pressure readings stay intact. Turn this off for quick accents. A single spike in pressure loses half its height before the curve is applied.

For slow inking with a shaky hand, turn on **Steady**. It softens tiny side-to-side movements while you draw. The tip stays under the pen. The smoothing slider adjusts the strength, and the last few points settle as the next samples arrive. Turn Steady off to keep very small corners and deliberate texture. **Reset** also turns it off.

To finish a strand of hair or a pointed leaf, tap **Tune → Ends**. Start and End each control up to half the stroke length. For a long flick, set Start to 0% and End to 40%. The small silhouette previews constant pressure from left to right.

Choose **Tips** to set how much of the pressure width to keep at each end, from 10% to 90%. Try 70% at the start and 30% at the end for a broad entry and a fine exit. **Lengths** (**Ends** on narrow screens) switches back. A tip has no effect while its length is zero. **Off** clears both lengths and restores the two 10% tips. **Tune** returns to the pressure controls, where **Reset** also resets the taper.

While you draw you see the pressure stroke. On lift, Ink narrows each end gradually to the chosen width, keeping dots intact. Ink measures distance along the finished stroke. On sparse input it can insert up to two points so the middle stays wide, subject to the stroke and recovery limits. The **Taper** preset uses its original sample-based ends whenever both lengths are zero. Set either length to replace that behavior. Edit a finished ink stroke with Width, or use Nodes on a finished Blob. The saved marks already include the taper.

To keep a favorite, tap **Store** in Tune, then a number from 1 to 4. Storing into an occupied slot replaces it. **Back** cancels that choice. Tap an occupied number directly to recall the tool, color, opacity, diameter, smoothing, Steady, pressure curve, pressure smoothing, minimum, speed, end lengths, tip widths and nib. You can keep two versions of Blob and switch between them. **Clear** followed by a number frees that slot. These actions leave existing marks and undo history alone.

Favorites are local to the app on this device or browser origin. You can use them in another drawing. Neither the SVG nor the recovery log carries them. Removing app or browser data can remove favorites. A question mark means a slot could not be read. Try reopening Tune before replacing it.

The response uses screen travel before smoothing. At 600 screen points per second it reaches half its range. The pressure minimum limits the response before taper and nib angle take effect. A 100% minimum leaves no range for speed. Mouse and touch use event delivery times. Pen input uses sample timestamps. A sample with no timing interval keeps its pressure width.

## Paint around a center

In **Brushes**, turn on **Mirror**, then choose **Radial**. Four guides meet at the middle of the page. Use **−** or **+** for two through eight copies including your own stroke. Tap **Place**, then touch the drawing to move the center. **Reset** restores the page center. Close Brushes and paint a petal between two guides. Each copy keeps your pressure changes. After lift you can reshape one petal separately. Undo removes the group. Use **Stop** to return to ordinary drawing.

For snowflakes and rosettes, tap **Pair 4×** between the minus and plus buttons. The count changes to **Pair 8×**. The highlighted button shows the total images. Each dark blue spoke now has a reflected twin of your stroke on the other side. Try drawing a curve between a dark spoke and a pale one. Adjust the spoke count for two through eight pairs. Tap the count again to return to rotations. The center stays where you placed it.

The guides, count and center are session settings. Each gesture records its own rotation, so reopening retains the artwork. Large gestures can exceed the copy budget. In that case Ink tries to keep just your own stroke and shows **Kept original only**.

## Paint underneath a sketch

Open **Layers** and enable **Draw behind** (**Below** on phones). Each new brush gesture goes beneath all existing artwork on the active layer. This includes freehand Fill, Pencil, Blob and mirrored gestures. Lower layers stay underneath it. Pen and Shape still draw at the front. The mode lasts until you turn it off or reopen the drawing.

## Draw editable curves freehand

In **Brushes**, choose **Pencil** and set smoothing, then close the brush panel. Pencil keeps the chosen width as pressure varies. On lift it fits the actual stroke to a path. Try a smooth arc, tap **Edit**, then move one handle. With Shapes off and smoothing at zero, distinct consecutive positions become straight segments. Higher smoothing filters the live stroke and allows more fitting error, up to three screen points at full strength. The stored result contains the fitted path. Use a pressure brush when you want to keep the original widths.

Choose **Open** to keep the ends separate, **Loop** to close a stroke or **Fill loop** to make a solid shape. In either loop mode, start a stroke, leave the blue ring and return until its center turns green. Lift there to close. Moving away opens the preview again. A retrace stays open if it strays less than one screen point from the line to the farthest contact. Tap the distance to cycle through 12, 24 and 4 screen points. Zoom in for a smaller target on the drawing. The ring stays off the artwork. The setting lasts for this session.

Turn on **Shapes** beside **Open** to straighten a nearly straight stroke on lift. Choose **Loop** or **Fill loop** and return to the green target to sketch a triangle, rectangle or oval. Try starting midway along a side. A tilted rectangle keeps its angle. An oval gets eight editable curve points. To keep a deliberate wobble, switch Shapes off before drawing.

For a regular polygon, turn on **Shapes**, choose **Loop** or **Fill loop** and sketch five to eight straight sides of roughly equal length. Pause at each corner if needed and return to the green target. Ink evens out the sides and angles on lift. You can start partway along a side and draw in either direction. Tap **Edit** to adjust individual corners. Draw larger or zoom in if the sides are shorter than 10 screen points.

To draw a star, trace its outline in either loop mode with **Shapes** on. Draw four to eight evenly spaced tips, alternating each tip with a valley about halfway to the center. Return to the green target and lift. Ink evens out the tips and valleys while keeping their relative depth. Use **Edit** to pull one point farther out. A five-line star that crosses itself keeps the ordinary Pencil fit.

To straighten an elbow or a zigzag, turn on **Shapes** and draw two to eight straight sides in one open stroke. Make each side at least 16 screen points long and move through the middle of each one. Ink keeps the positions of the sharp turns and both ends. Tap **Edit** to move a corner. Shallow turns, tight reversals and crossings can keep the freehand fit.

With **Shapes** on, sketch an open circular arc in either direction and lift. Try a broad arch or a letter C. Ink keeps both ends where you drew them and fits the bend with editable curves. Tap **Edit** and select the arc to pull an anchor or a round handle.

For a good fit, draw about an eighth to five sixths of a circle in one sweep. Leave at least 16 screen points between the ends. Very shallow curves, wide gaps between samples, sharp bends and retraced edges can miss. Ink checks the entire stroke and uses ordinary Pencil fitting when it cannot recognize a shape. Draw larger or zoom in for small shapes. **Shapes** starts off each time you open a drawing. The saved artwork contains only the finished nodes. Use Undo and redraw to try a different fit.

Ink fits up to 4,096 positions. A difficult short stroke can keep its line segments. Dots, longer strokes and failed path publication fall back to ordinary ink, subject to document capacity.

## Paint an editable silhouette

Choose **Brushes → Blob** to paint the area swept by a pressure nib. Open **Tune** and lower roundness from 100% to as little as 5% to flatten the tip. Set the angle between −90° and 90°. Try a dot, a downstroke and a sideways stroke. The tip keeps its angle through each turn, so the two strokes differ in thickness and the dot shows the shape of the nib.

On lift a tap becomes a small closed path and a short stroke becomes a shape with independently editable edges. By default each gesture stays separate. Use **Fill** to trace around an area instead.

Turn on **Merge** in the Blob panel and draw a cross in two passes. The second stroke joins the first into one silhouette. Add a dot across an edge to give it a bump. **Merged fill** confirms the edit. **Already filled** means the whole stroke was inside the fill, so Undo and Redo are unchanged. Undo removes just the last change. This works on the top object of the active layer, including a shape you made with Pen. Its fill must match exactly and be opaque, with no gradient and no stroke. You can join two islands or close the top of a U to make a hole. Paint another bar through the hole to split it in two. Start and finish well inside the paint or extend past the edge. A tip that just grazes a boundary can leave the stroke separate. Mirror, Draw behind and translucent brush colors keep separate marks. Merge is a session setting and does not travel with a stored brush.

**Separate fill** means Ink kept your new outline independently. Ink never looks through an intervening object. A dab inside a hole, uncertain contacts, more than 256 combined input nodes or too much detail during curve subdivision also keep the new shape separate.

Draw a loop in one gesture, ending inside the start of the stroke. Its middle stays transparent. Try a figure eight for two openings. With **Merge** on, drag through the loop to add a crossbar. **Outline** on a pressure stroke can also keep these openings. The inside and outside edges belong to one editable shape.

Blob uses the same limits as Outline. If a gesture has a difficult contact or exceeds the limit, Ink tries to keep it as pressure ink with round caps. Look for **Kept freehand ink**. Both shapes and fallback strokes work with Mirror, subject to the drawing and journal limits.

## Draw with symmetry

To draw a face at a tilt, open **Brushes** and tap **Mirror**. Tap **Place** and touch a point on the bridge of the nose. Slide **Mirror angle** until the blue line follows the face. Positive angles turn clockwise. Close Brushes and draw one eye. **Flip X** starts with a vertical guide, **Flip Y** with a horizontal one. **Both** turns the two perpendicular guides together. **Reset** recenters and straightens them. Radial keeps a separate center. Moving a guide affects only future strokes and takes no undo step.

Open **Brushes** and tap **Mirror** to cycle through **Flip X**, **Flip Y**, **Both** and off. Try **Both** with Pencil in a corner of the page. The guides and reflected preview follow the gesture. On lift each reflection becomes an independent object. Undo removes the whole gesture. Symmetry applies to brushes, freehand Fill and Pencil. Pen, Shape and erasing work normally. When the reflections exceed capacity Ink tries to keep the source alone.

## Reflect a finished selection

Draw one wing, then use **Edit → Box → Transform → Mirror**. Ink places a blue line at the right edge of the whole selection, including the strokes. **Left** and **Right** set a vertical axis. **Top** and **Bottom** set a horizontal one. Tap on the page to move the line to the body of the butterfly. **Center** runs it through the middle of the selection and **Page** through the middle of the sheet. Neither changes its angle.

Use a preset, drag the angle slider or tap **−** and **+** for one-degree steps. Angles run clockwise from horizontal. At 45° the line slopes down to the right. **Copy** adds the other wing. **Apply** replaces the first. Each command takes one undo step. The halves stay independently editable, so a spot added later appears only on the wing you edit. Ink reflects everything you selected, including parts across the line. For a reflection as you draw, use **Brushes → Mirror** instead.

## Turn a stroke into a shape

In **Edit → Nodes**, tap a short Pen or Pencil stroke and choose **Outline**. A flat **Butt** end stops on the anchor. **Round cap** and **Square** extend half the stroke width beyond it. Choose **Round join**, **Bevel** or **Miter** at corners. Miter switches to bevel where the tip would exceed the selected limit, initially four times the stroke width measured across the join. A closed stroke makes a ring with a transparent center. Choose **Inside** to preserve the outside dimensions of a badge or **Outside** to leave the whole interior clear. **Center** puts half the width on each side. Inside and Outside accept widths through 128 page units. Reversing the path preserves the selected side.

On an open uniform stroke, choose **Arrows**. Try **Bar** at the **Start** and **Arrow** at the **End**. Each end has its own size from 50% to 300% of the preset, relative to the stroke width. **At tip** keeps the tip on the original anchor and shortens the shaft. **Extend** keeps the shaft and places the tip beyond it. If the arrow would cover a corner or fold across the stroke, try a smaller size or **Extend**. **Swap** exchanges both settings. **None** returns that end to its plain cap. Tap **Stroke** to adjust the caps and joins without losing your arrowheads.

Expansion makes a single painted shape, so a translucent arrow stays the same color at the join. You can edit its nodes afterward. To change the arrow settings again, undo the expansion and reopen **Outline**.

Compare **Original** and **Preview**, then **Expand**. Move one edge without moving the opposite edge, or change its paint. Undo restores the centerline with its controls. On a pressure stroke **Outline** converts immediately. **Pen copy** adds a separate centerline.

On a freehand **Fill**, tap **To path** to edit the silhouette with the same tools as a Pen shape. Each distinct consecutive position becomes a corner. The seam closes automatically. Try **Path → Simplify** before mixing a dense shape. Undo returns to the exact original samples.

Pressure outlines follow the round nib and strips between samples. On vector strokes Ink fits cubic sides and checks for collapsed edges and touching boundaries. A sharp turn between curves can require trimming. Try round ends and joins on an open stroke to allow a sampled silhouette. Compound sources and strokes above 256 anchors or pressure samples are unavailable. Refusal leaves the original editable.

## Reuse a color

To keep an appearance for other drawings, select a path and open **Path → Paint → Eyedropper → Style → Saved styles**. The circle beside **Store** shows your pending paint. Tap **Store**, then one of six slots to save or replace it. The thumbnails show the color sequence and border on a standard circle. A saved style includes exact stroke weight, opacity, gradient direction, stop positions and transparency. **Clear** removes a slot. If Ink reports a damaged slot, clear it before reuse.

On another path, open **Saved styles** and tap a numbered button. Ink fits the gradient to the new curve bounds, keeps the target's geometry and fill rule and returns to Paint. Check the preview and tap **Apply** or **Cancel**. An open path can take a stroke. Close it before applying a fill. To reuse a single RGB color, choose **Swatches**. Use brush favorites for pen response and stamps for whole shapes.

Styles are local preferences. Saving survives cancelling the paint edit. Clearing a style has no effect on artwork, Undo or saved SVGs. Devices and browser profiles have separate libraries. Keep an editable drawing of important styles in case local preferences are cleared.

To copy a complete appearance, choose **Path → Paint → Eyedropper → Style**. Tap the border or interior of another vector path. Its fill or stroke, opacity, border and gradient replace the pending paints together. The gradient fits the new shape’s bounds, even when one shape is much wider. Stroke width stays in page units. Tap **Apply** once to keep it. The two paths remain independent.

A filled style needs a closed target. An ink stroke can supply a color only. Switch to **RGB** or **With alpha** for those cases, or cancel the sampler to keep your pending edits.

In **Brushes** or **Path → Paint**, tap **Eyedropper**, choose **RGB** or **With alpha**, then tap the artwork. RGB leaves your current opacity alone. With alpha copies the source object's own opacity. Ink samples the foremost painted object, even on a locked reference layer. Paper, layer opacity and the blended appearance of several objects are excluded. A miss lets you try again. Paint temporarily shows the saved colors while sampling. Apply to commit the new color or cancel to discard the draft.

### Keep colors across drawings

Open **Brushes → Eyedropper → Swatches** or **Path → Paint → Eyedropper → Swatches**. On narrow screens the button reads **Colors**. The circle beside **Store** shows the current color. Tap **Store**, then one of the twelve slots to save there, replacing its previous color. Tap a saved color to use it. To remove one, tap **Clear** and then the color.

A swatch changes only the red, green and blue channels of your brush or the active fill, stroke or gradient stop. Opacity, stop fades and brush settings stay as they were. In Paint, tap **Apply** to keep the edit or **Cancel** to discard it. Saved colors stay on this device or in this browser across documents, even if you cancel the edit. Undo affects the drawing. Changing or clearing a swatch leaves existing artwork alone.

## Recolor a selection

Drag a **Box** or **Lasso** around the artwork and tap **Palette** (**RGB** on a narrow screen). Each row groups the same RGB across different opacities. The left swatch shows the original, the right well changes its replacement and the title counts uses. Move between rows with **Previous** and **Next**. **Pin** protects a replacement from edits and from **Cycle colors**, which rotates the remaining assignments. **Reset** restores the source colors and clears pins. Compare **Original** with **Preview**, then **Apply** to commit all assignments in one edit. Colors outside the selection stay unchanged.

By default Palette changes each mark’s main color, including the first stop of a gradient. If the selection has borders or gradients, tap **All paints** (**Paints** on narrow screens) to include every border and stop. Each use counts, even a transparent stop. A red fill with a red border counts twice. The new rows follow the main colors. Tap again to leave the extra paints out. Switching back brings back their edits and pins. If including them would exceed 32 colors, the switch shows **Over 32** and your main-color changes stay intact.

### Use colors from another drawing

Select artwork in the first drawing and open **Palette → Swatches**. Choose **Store** and a slot to save the row’s pending replacement. Use **Back** and **Next** to collect other colors. You can save from a pinned row. **Cancel** leaves the saved colors intact.

In the second drawing, open **Palette** on the selection. Turn on **All paints** to include borders and gradient stops. Pin any rows to protect. In **Swatches**, tap a saved color to replace just the current unlocked row, or choose **Match all** to find the nearest saved color for each unlocked row. Ink compares the pending replacements in Oklab. Several colors can end up the same. Use **Original** to compare, then refine individual rows or **Apply**.

Match all needs at least one saved color, an unlocked row and a readable set. If a slot is damaged, use **Clear** and tap the numbered **?** slot. If another window changes a color, check the refreshed set before trying again.

### Limit the selection to fewer colors

Pin any colors you need to keep. Choose **Limit** to try one fewer color. Drag **Color count** or tap **Fewer** and **More** to see different palettes. The strip shows the colors you’ll keep. Each distinct pinned color reserves one place, and other rows can use it too. **Limit** is disabled when every remaining color is required or only one is left.

Ink chooses from your pending replacements. At each step it adds the color that most reduces the total squared distance in Oklab. Repeated uses count more, regardless of shape size or opacity. **All paints** includes border and stop colors in that calculation. A gradient still blends between the resulting stops, so the number of colors on screen can exceed the setting.

**Reset** inside Limit restores the replacements you had when you entered. **Back** keeps the new assignments and lets you refine individual rows. **Apply** commits one edit. **Cancel** discards the whole palette preview.

### Shift several colors together

Choose **Adjust** to change all unpinned replacements. **Hue** rotates them up to 180° in either direction. Increasing **Saturation** moves each chromatic color toward full saturation. Decreasing it moves toward gray. **Lightness** moves toward white or black. For example, halfway to white takes a 20% lightness to 60%. Grays stay neutral. These are relative HSL adjustments in display RGB.

Tap **All colors** to work on just the current row. Tap **One color** to bring the others back into the adjustment. Pick an unpinned row first. The switch is disabled when fewer than two colors can change. **Reset** here restores the replacements you had when you entered Adjust. **Back** keeps the preview, so you can choose another row or apply another adjustment. The strip shows the pending replacements even when **Original** shows the saved artwork.

**Apply** commits all replacements together. Ink keeps the opacity of each object and stop, gradient positions and stroke widths. **Cancel** discards the entire pending palette edit.

## Pick through a stack

Tap in **Edit → Nodes**, then choose **Behind** to reach objects under that point on the current editable layer. Repeat to wrap to the front. The picked object stays available through its cover while you tap its body, drag anchors or bend edges. Tap outside its hit area to resume ordinary picking. Cycling itself leaves paint order and history untouched.

## Fill spaces between strokes

Draw two vertical and two horizontal strokes that cross like a number sign. In **Edit → Box** or **Lasso**, select all four strokes and choose **Bucket**. Pick a swatch or a custom color, then tap the center. Add a line across the middle before opening Bucket to make two areas you can paint separately. An enclosed loop leaves a hole until you tap inside it.

To color several areas, sweep across them with the pen or a finger. Once you move more than four screen points, Bucket fills the spaces you cross, even between pen samples. Drag through the middle of a space. Following a divider or touching a corner will not fill either side. If you leave the page or cancel the gesture, the colors return to how they looked before the sweep. The counter shows how many of the enclosed areas you have painted. In an eight-by-eight grid, sweep across each row until it reads **64 / 64**. You can still change the colors before applying.

Open **Swatches** (**Colors** on a narrow screen) to reuse one of the twelve colors on this device. Choose **Store** and a slot to save the current paint, or **Clear** and a slot to forget it. Opening the library turns off **Remove**. **Back** returns to the preview. Picking a saved color leaves your custom well intact and changes the paint for your next gesture. The library stays on the device when you share the drawing.

To turn all the red panes blue, choose blue, turn on **Same** and tap one red pane. A sweep can replace several colors at once. Empty panes stay empty. Combine **Same** with **Remove** to clear matching panes. These controls affect only the pending fills. Tap **Same** again to paint individual panes.

If a corner is open, try **Gap 2**, **Gap 6** or **Gap 12**. Pink links show where Bucket will span up to that many screen points at the current zoom. A link can meet another endpoint or land partway along an edge. Competing targets can keep a gap open. The links only affect the fill. Choose **Gaps off** to leave every opening alone. Once you have painted an area, apply or reset the pending colors before changing the gap setting.

**Remove** clears pending fills with a tap or a sweep. **Reset** clears all pending fills. **Apply** adds up to 64 independent paths immediately below the lowest selected stroke as one undo step. The lines stay selected so you can paint another batch. A background lower on the same layer stays behind the colors. The new paths keep their shape if you move the original strokes. Edit them with Nodes. A curved edge becomes short straight segments at the zoom where you opened Bucket. Bucket refines shallow curves near other lines. If it cannot tell which side you tapped, move farther inside the area or zoom in and open Bucket again.

Before going back to an older version of Ink, save an **editable SVG** to keep the layers and paths. Earlier versions can reject a large group of fills when replaying the local recovery journal. Neither SVG format includes undo history. Use **Plain SVG** to share only the visible drawing.

Select up to 64 unfilled Pen paths or pressure strokes. The tool follows the centers of the strokes. It accepts 384 segments, 512 distinct vertices after splitting, and 64 enclosed areas. The insertion can shift at most 65,536 objects above it, regardless of how many are below. Zoom out or simplify dense paths before opening Bucket.

## Build a shape from selected regions

Draw two filled rectangles crossing like a plus. Select both with **Edit → Box → Select all**, then choose **Mix → Shape Builder**. Sweep through the left arm and center. The blue outline shows what you will get. A tap exactly on an edge leaves the selection alone. Use **Remove** to drop a region, **Add** to include it again, or **Clear** to start over. **Copy** adds the outlined shape above both sources. **Keep only** replaces the front shape and removes the back one. Both actions use the front paint and take one undo step.

For a ring, place a smaller shape inside a larger one. Pick the band between them and choose **Keep only**. To fill the center too, sweep across both regions before saving. If neither original paints a gap, tapping it does nothing. Two separate shapes can also be picked together.

The result can include disconnected regions. Opposite arms of a cross work. Adjacent arms that share just a single point need the center selected too. In **Curves** mode the colored hit regions use short straight segments. Lift the pen to inspect the blue outline with the original handles restored. **To lines** warns that the new outline will use short lines if Ink could only build a polygonal map. Zoom in before starting for a finer map. **Copy** always leaves both originals intact.

## Blend two paths

Select two single paths with **Box** or **Lasso**, open **Align → Blend**, then choose 1 to 32 intermediate objects. Use two open paths or two closed ones. Match the paint mode (solid fill, stroke or both) and fill rule. Gradients and compound paths are unsupported.

Try a triangle and a rectangle. Each side of the triangle takes one third of the trip around its outline. Each side of the rectangle takes one quarter. Ink splits both at the combined boundaries, so each intermediate gets six anchors. Curves keep their Bézier handles through subdivision. Each segment gets equal time regardless of length. Paths with the same anchor count still pair up point for point.

If the preview twists, use **Reverse** or step through the front loop’s original anchors with **Previous** and **Next**. Ink interpolates position, handles, sRGB, opacity and stroke width. The step limit drops for complex paths to keep the set within 4,096 anchors. If the preview is empty, try fewer steps or another pairing. **Apply** adds separate editable paths above the originals. They stay put when you move a source. One undo removes the whole set.

Tap **Spacing** to change where the steps fall. **Start** clusters them near the back path, **End** near the front, **Ends** near both and **Center** toward the middle. Drag **Cluster strength** to soften the effect. Zero and **Even** restore equal spacing. With just one intermediate, **Ends** and **Center** keep it halfway.

Color and opacity normally follow each shape’s position. Drag **Color bias** toward **Back** or **Front** to favor that source’s fill and stroke colors without moving the paths or changing their widths. **Neutral** restores the original color progression. Tap **Steps** to change the count without losing the spacing settings.

### Blend along a spine

Select three paths and tap **Align → Blend**. Ink uses one as a guide, called the spine, and blends the other two in stacking order. Try two filled shapes and an open curve. Ink prefers an open guide when several paths qualify. Tap **Spine** to cycle through the choices. Each switch resets the anchor pairing.

Ink adds a copy of each source and the steps between them. The copies start and end at the tips of an open guide. On a closed guide Ink leaves one interval for the return to the start, so the last copy stays clear of the seam. **Spacing** controls the distribution along the guide and the progression between shapes.

**Backwards** changes the direction of travel. **Reverse** changes which anchors match. Turn on **Follow** to rotate copies with the tangent. Each copy pivots around the center of its unrotated bounds, even for an asymmetric shape. If the guide doubles back sharply, try turning off **Follow**.

**Apply** keeps the guide and both originals. The copies are independent paths. Editing the spine later leaves them in place. Undo once to remove the whole set.

## Reshape a leaf

1. Select the leaf and tap on an edge away from an anchor. Drag the edge to bend it while keeping both anchors fixed. A straight edge becomes a cubic. Presses near an anchor or active handle move that point instead. A tap without dragging leaves a small cross at the proposed insertion. **Insert here** splits that segment at the projected position. Use **Insert midpoint** with a node selected to bisect the next segment. At the last node of an open path the preceding segment is used.
2. Tap an anchor and open **Path**. **Smooth** makes the handles collinear. Dragging one preserves the other's length. **Symmetric** gives them equal lengths too. **Free** releases the constraint. **Corner** retracts both handles. Selecting another node releases the constraint. Saving preserves the resulting geometry.
3. **Line** straightens the outgoing edge. **Curve** reuses dormant controls or creates handles along a straight line. **Reverse** swaps the direction of the path, leaving the selected anchor under your finger.
4. **Smart delete** tries to replace the two neighboring edges with one. Ink checks the deviation along both spans against half a screen point at the current zoom. Zoom in for stricter cleanup. A tight corner may be refused. **Delete node** removes an anchor even when the shape changes.
5. **Open** removes the closing edge of a stroked loop. **Cut** at a node keeps that edge and opens a seam there. Cutting an open outline at an interior node puts its second piece at the top of the same layer. Select two open outlines of matching color and weight with Box or Lasso, then tap **Join**. The nearest ends merge or connect with a line. The combined path occupies the upper object's place in the stack. Undo recovers both originals.

### Move several anchors

Select a node and open **Path → Points**. The solid square is selected. Tap other anchors to toggle them or drag a **Box** around the corners you want. **Lasso** follows your pen and closes back to its starting point. Both include anchors on the boundary and replace the selection unless **Add** is on. Selecting across a hole works on both outlines. Handles and line crossings do not count. For a dense path, check the count in the title. The canvas shows at most 256 selected and 256 unselected markers.

To work along a narrow outline, tap one of its points and choose **Align → Select**. **Grow** adds a neighbor at each end of every selected run. **Shrink** drops points touching an unselected neighbor. A fully selected contour stays selected. **Previous** and **Next** shift the selection by one point in drawing order. They wrap around a loop and stop at an open end.

**Contour** selects the rest of every outline you touched. **Invert** swaps selected and unselected points on just those outlines. **Invert all** also includes untouched outlines. On a phone look for **Prev**, **Path** and **Inv all**. Tap **Align** to return, then move or sculpt. Selection alone leaves the artwork and undo history unchanged.

Choose **Move** and drag anywhere on the canvas to shift the selected points and their handles together. If the canvas changes size mid-drag, Ink cancels that drag and keeps your earlier edits in Points. To straighten a tilted row of windows, select its top corners and tap **Average Y**. **Average X** puts the points in a column. **Average both** brings them to a common location while keeping them as separate anchors. A change that would flatten a required fill is refused. The last valid preview remains available.

Use **Sculpt** to lift the middle of a row while keeping its ends pinned. Drag a solid square. Ink tapers the motion along the selected run, including across a closed seam. An unselected anchor breaks the run. Nearby holes stay put. Press harder with a pressure pen to widen the bend. A mouse or finger gives a medium bend. The farthest point along the run stays fixed, so for a gradual curve include several points on each side. The handles move with their anchors. Sculpt does not add points.

Tap **Align** to replace the selection buttons with edge and spacing controls. **Left** and **Right** move the selection to its smallest or largest X coordinate. **Top** and **Bottom** use Y. For three or more points, **Space X** and **Space Y** (**Gap X** and **Gap Y** on compact screens) distribute points evenly between the two extremes along that axis. Ties follow drawing order. To level a row of uneven spikes and space them equally, select the tips and choose **Align → Top → Space X**. Tap **Align** again to switch back.

To round just the top two corners of a box, select those points and choose **Align → Handles → Corners** (**Align → Nodes → Round** on a phone). Drag a blue circle or use the slider to adjust both corners. The small buttons change the size by one unit. **Round** curves the corner, **Invert** cuts a scoop and **Bevel** cuts straight across. Short edges limit the size. The title counts affected corners and tells you how many reached that limit.

Only corners between two straight segments qualify. Open ends and points on a straight run stay put. Ink shows up to 64 grips, each controlling the entire set. **Back** restores your selection and earlier edits. **Set** replaces each corner with two selected points you can move or reshape. **Apply** saves the whole point edit as one undo step. Reopen the drawing to edit the resulting points and handles directly.

For handle alignment, choose **Align → Handles** (**Nodes** on a phone). **Smooth** lines up each selected point’s two handles, preserving their individual lengths where possible. **Symmetric** (**Equal**) makes both the same length. **Corner** retracts them. These commands reshape the current drawing once. They do not constrain future handle drags.

Choose **Auto** to replace uneven or misdirected handles. Ink fits a tangent through each selected anchor using the distance and direction to its neighbors on the same contour. On an open end, the handle points one third of the way to the next anchor. At a reversal or a repeated point, the handles retract. Try **All → Align → Handles → Auto** on a polygon to curve every edge while keeping the corners’ positions. Drag any grip to refine the result, then choose **Apply**. **Reset** discards all pending point edits.

To switch from fitting handles to transforming the selection, tap **Handles** again, then **Transform** (**Nodes**, then **Turn** on a phone).

Drag a round grip to pull a handle. The button labeled **Single** cycles through three ways to move them. **Single** pulls one grip. **Side** turns and stretches the incoming handles together if you grab an incoming handle, or the outgoing ones if you grab an outgoing handle. **Both** applies the same rotation and length ratio to both sides. Each point stays in place. Try this on a row of waves to steepen every crest together.

The panel shows grips for up to 64 selected anchors. It skips straight edges and handles shorter than ten screen pixels. Zoom in or select fewer points to reach a short or hidden grip. A square takes priority over a grip at the same location. **Side** and **Both** affect the entire selection, including grips omitted from the preview.

To straighten the top of an arch while leaving its sides curved, select both ends and choose **Line**. **Curve** gives a straight segment handles one third of the way in from each end. The segment stays straight until you pull a handle. Both commands act only where two selected points share an edge, including the closing edge of a hole. Use Undo to recover the original bend after applying Line.

To give a curve more points to pull, select both ends of each segment and choose **Align → Insert**. **Half length** (**Half** on narrow screens) puts a point halfway along each selected segment. Use **More parts** and **Fewer parts** to choose between 2 and 32 equal lengths per segment. These buttons change the count without adding points. For thirds, tap **More parts** once, then **3 parts**. On a narrow screen, tap **+ part** and then **÷ 3**. Each selected segment gets two new anchors, even when the segments have different lengths.

**New only** selects just the added anchors. For example, divide the top of a rectangle into thirds with **New only** on. Tap **Align → Move** and lift both new anchors together to make a flat roof with sloping sides. **Reset** restores the original path and returns the count to two.

**Midpoint** (**Mid**) splits at Bézier parameter 0.5. With two parts, the two commands agree on lines. On a curve with uneven handles, **Midpoint** can put the new point much closer to one end. Both commands preserve the curve and skip segments with no length. The parts count only affects the equal-length command.

**Top**, **Bottom**, **Left** and **Right** insert at the furthest bend of each selected segment in that direction. A bend must reach past both ends. Ink skips straight edges for these four commands.

For example, select the two ends of an arch. Turn on **New only** (**New** on compact screens) before tapping **Top**. Then tap **Align** to return to the selection tools and use **Move** to lift the new point and its handles. With New only off you can use **Sculpt** on the enlarged selection. Inserting preserves the curve, including the closing edge of a hole. The limit is 4,096 points on the path. A failed insertion leaves earlier adjustments in the draft.

To turn a petal around the stem, select just the petal’s anchors and choose **Align → Transform** (**Turn** on narrow screens). Ink shows an orange pivot halfway between the selected extremes. Drag it to the stem or tap anywhere on the paper. **Center** moves it back. The sliders rotate by up to 180° and scale from 25% to 200%. Use the arrows for quarter turns, **Half** or **Twice** for quick sizing, and **Flip X** or **Flip Y** to reflect across the pivot. Flips act before rotation.

Ink turns each selected point and both its handles. Rotate one curved point about itself to change its tangent in place. **Back** drops just this transform. **Set** keeps it in the draft so you can keep moving points before you apply. The original paint and stroke width stay fixed. Reflecting a single ring reverses its winding and can fill a hole when the path uses the nonzero fill rule.

Change the selection and keep editing. **Clear** deselects the points. **Reset** restores the original shape and first point. **Cancel** exits without saving. **Apply** records the whole adjustment in one undo step. Work on one path at a time. To edit a freehand pressure line as a path first make a **Pen copy**.

### Redraw or extend a line

Choose **Path → Redraw** (**Draw** on a narrow screen) to repair part of a path with Pencil. Start on the edge, draw the replacement in either direction and lift on the edge again. On a loop Ink first tries the shorter route, estimated from the control polygons. Toggle **Other side** for the other route. Compare with **Original** and tap **Apply**. The new span uses the current smoothing setting. The rest of the path keeps its shape and paint.

To continue an open Pen or Pencil line, choose **Path → Redraw → Extend**. Drag from a blue ring, then lift to preview. **Nearest** chooses the closer end and favors the last in a tie. Tap it to cycle through **Start** and **End** when the ends overlap. Changing ends clears the preview. **Straight** lets you compare a straight line with the fitted continuation. Tap **Apply** to leave the new endpoint selected. The extension shares one anchor with the old path, so moving it later keeps the line connected.

Choose **Edit → Width → Simplify** on a stroke with at least four samples. Start before changing widths. Compare the old and new sample counts, then try Fine, Soft or Bold in the same view. Zoom in first to keep more detail. **Original** shows the unmodified stroke and **Preview** returns to the proposed edit. **Apply** keeps a subset of the original samples. A long straight line retains at least one interior control for **Both tips**. A steep taper or a pressure change without movement can make a straight line worth keeping intact.

To simplify locally, choose **Brush** in the same panel. Sweep over the centerline or tap a few places. The dots show the sampled region while you draw. Each pass adds to the selection. A pass cancelled by the device leaves the earlier selection alone. Unbrushed samples keep their position and width. **Clear** empties the selection. **All** returns to the whole stroke.

For a pressure stroke, choose **Edit → Width → Warp** before changing its width or trimming. Drag near the stroke to bend the centerline. The same four brushes work on a stroke and a path. The brush keeps the diameter of every original sample, adding intermediate widths where a long span bends. Apply, then use Width or Trim as usual. A dot can move too.

Switch on **Pressure** next to **Force** for lighter pen gestures. The highest measured pen pressure during the drag scales the force you set. Lifting gently keeps the result. The next drag measures pressure afresh. Toggle Pressure after lifting to compare at full force. Mouse, touch and pens without pressure data use the slider alone.

Choose **Edit → Path → Redraw → Warp** to bend an outline without finding its nodes. For a compound path, use **Edit → Path → Warp**. A brush that overlaps two outlines bends both. This lets you reshape letters with holes without breaking them apart. Drag from the edge in the direction you want to push. Adjust the radius in screen points and the force after lifting the pen. Moving the brush away from the edge softens its effect. Another drag starts over from the original. Tap **Original** to compare, **Apply** to keep the new nodes or **Cancel** to discard them. Choose **Twirl** and drag horizontally to twist in either direction. **Pinch** pulls toward the brush center and **Swell** pushes outward. Both use drag distance in any direction. A drag near the end of an open path can move the endpoint.

### Fit a sign to four corners

Select a path in **Edit → Path → Redraw → Distort** (**Draw** on narrow screens). For a path with holes, choose **Path → Distort**. Drag the blue rings to line up your artwork with four points in the drawing. The box fits the geometry inside the stroke.

- **Perspective** keeps straight lines straight. Try pulling the bottom two corners of a sign toward each other to make it recede.
- **Envelope** interpolates between opposite edges. A diagonal can bow while the top and bottom stay straight. Switch between the two modes to try both with the same corners.

Keep the frame convex. If it turns red, move the last ring back or tap **Reset**. If a green Apply button stays disabled on a blue frame, try a smaller change or simplify the path. **Original** hides the handles for comparison. **Back** discards the frame. **Apply** saves editable nodes in one undo step. All loops move together. Stroke width, paint coordinates and layer clipping stay fixed. The corner handles are temporary.

### Add a zigzag, wave or rough edge

Select a line or shape in **Edit**. Choose **Path → Redraw → Edges** (**Draw** on narrow screens). For a shape with holes, choose **Path → Warp → Edges**. Start with a straight Pen line for evenly spaced peaks. Use **Pen copy** first if you want to decorate a pressure stroke.

- **Zig Zag** adds a pair of peaks per cycle, one on each side of the path. **Size** is the distance from the original edge in page units. **Flip** swaps sides. Turn on **Smooth** for a wave that follows the original tangents at the peaks.
- **Roughen** varies each peak from 15% to 100% of the chosen size. Adjusting size keeps the same pattern. **Shuffle** chooses another one.
- **Cycles** applies to each original segment, including the closing edge of every loop. Short edges and tight bends can crowd the peaks or cause crossings. Reduce the size or cycle count to open them up.
- On a path with curves, turn on **Even** to space peaks by distance along each original segment. Leave it off to follow the spacing set by the Bézier handles. Straight edges already use equal distances. Each segment keeps its own cycle count, so longer segments still have wider waves.

**Zig Zag** and **Roughen** keep the original anchors in place. For a different silhouette, try **Pucker** or **Bloat** on a rectangle. Drag the percentage slider or use **−1%** and **+1%** for fine adjustments. **Reset** restores 30%.

- **Bloat** draws the corners toward the center and bows the sides outward. At 100% all anchors meet at the center.
- **Pucker** pushes the corners outward and pulls the handles toward the center, creating concave sides.

The center comes from the bounds of the whole path, including any holes and islands, without the stroke. Straight edges become curves. These two effects keep the node count fixed. High amounts can cause crossings.

Try **Twist** on a long straight line. The middle turns more than the ends.
Set **Turn** from 1° to 180° clockwise or tap **Flip** for counterclockwise.
**Reach** sets how far the twist extends from the center. At 100% the circle
touches the corners of the path’s bounding box. Reduce it to leave the ends
straight or increase it to turn them too. The rotation fades to zero at the
rim. **Reset** returns to 90° clockwise and 100% reach.

Twist fits editable curves to the result at a fixed page tolerance. All
loops share a center. If the circle misses the shape, try a larger reach.
If the preview needs more than 4,096 nodes, simplify the path first.

Use **Original** to compare and **Back** to discard the preview and return to the previous tool. **Apply** replaces the path with editable nodes in one undo step. The drawing stores the resulting geometry. To change the effect settings after applying, undo and open Edges again.

For a straight-sided shape, try **Path → Corners** (**Trim** on a narrow screen). Use **Round** for a tangent cubic, **Invert** for a curved notch or **Bevel** for a straight cut. Choose **One** for the selected vertex or **All** for every corner between two lines, including corners of holes and separate islands. If the selected node is ineligible, the panel starts in **All**. Drag the blue dot away from the small anchor to enlarge the radius or bevel inset. The dot is offset for touch. The size shown is in page units. Dragging the dot keeps **All** active if selected. Tap a different original corner to target only that one. Use the slider when the dot overlaps nearby artwork or falls off screen. A “limited” count means the shorter edge constrained the size. Compare against **Original** before applying. The result is editable geometry, with no persistent radius parameter.

Use **Path → Offset** to add a border or make an inset. For a sticker, pick a closed shape, choose **Outset → Round**, adjust the distance, then **Copy**. The copy starts above the original on the same layer. Recolor it and send it behind the original. For a sharp tip use **Miter**. For a straight cut across the tip use **Bevel**. **Original** toggles the comparison and **Apply** replaces the selected path in place.

**Inset** shrinks the painted area and enlarges holes. **Outset** shrinks holes. Both preserve the fill rule. If a hole disappears, islands meet, or the offset folds back on itself, try a smaller distance. A cusp, an overlapping loop, a hidden boundary in a nonzero fill or an inside turn that needs trimming a curved segment can also make the preview unavailable. The result is an editable path independent of its source.

To clean up just one edge, open **Path → Simplify → Brush**. Tap or sweep across the nodes you want to consider. Blue dots mark candidates during each stroke. Lift to preview, brush another section to add to it or adjust the tolerance. **Clear** starts a new region. **All nodes** returns to fitting the entire path. Radius is in screen points and affects your next stroke. Unbrushed nodes stay in place. A changed curve can extend to the neighboring retained node on either side.

Use **Path → Simplify** (**Reduce** on narrow screens) to remove redundant anchors. Choose **Fine**, **Soft** or **Bold** for a maximum deviation of 0.25, 1 or 3 screen points at the current zoom. Zoom in for closer work. Toggle **Original** and **Preview** to compare at the same location, especially near crossings and tight corners. Check the node count and choose **Apply** or **Cancel**. Both end anchors stay in place, including the closing edge of a loop. Small features can disappear even within tolerance.

On small screens look for **Mirror**, **Smart** and **Remove** in Path. Smart delete and Join can change the number of anchors. Check the result before continuing. Each command takes one undo step.

## Paint the leaf and draw a vein

- Choose **Path → Paint**. On a closed path with area, choose **Fill** or **Stroke**. Use the color well and the bottom opacity slider. Stroke weight has quarter-unit steps and a slider from 0.25 to 64 page units. Switching to Fill retains the weight for later. Apply commits these changes together.
- Choose **Fill → Linear gradient** on a closed path. Drag across the page to set the direction and length, or drag just the square start or circular end. Ink extends the end colors beyond the handles. Choose **Start** or **End** to change that color with the well or eyedropper. Use **Stop opacity** to fade a single color. For a soft edge, set the end to the same color as the start and lower its stop opacity to zero. The bottom slider scales the whole fill independently. **Reverse** mirrors the colors, positions and stop opacities. **Solid** keeps the selected RGB and overall fill opacity. Apply to commit or cancel to restore the previous paint.
- Choose **Radial gradient** for a highlight. Drag in empty space to draw a circle, then drag the square center to move it. Drag the large round handle to scale and rotate both axes together. Drag the other round handle to change the ellipse independently. The colors run from center to rim. To switch between radial and linear, tap **Solid** and choose the other type.
- Tap the gradient line between handles to add a color there. On a radial gradient, tap either radius. Both show the same stops. Dragging from an empty part of the line draws a new gradient, so lift your pen before moving it. To split an interval exactly in half, select the color before it (or the end for the last interval) and tap **Add stop**.
- The new color and its opacity start at the current blend. Drag its small square along either visible axis, or use **Stop position** and the color well. **Stops** selects the first interior color. Tap the numbered stop button to cycle when handles are close together. **Remove** deletes the selected interior color. Both gradient shapes support four interior colors, for six total.
- The eyedropper reads the gradient at the point you tap. On a shaded path **Swap** trades the start paint (including fill opacity) with the border. Palette edits change the start paint by default. **All paints** includes the other stops. Copies, stretches and shears preserve the shading relative to the path. Blend requires solid paints.
- Tap **Both** to add a contrasting border to a filled leaf. Now **Fill** and **Stroke** switch the active paint. Each has its own color and opacity. **Swap** exchanges them. Tap **Both** again to keep only the active paint. A single node edit moves the two paints together. The eyedropper picks the stroke where it overlaps the fill. Selection-wide recolor affects the fill on a bordered path. Use **Palette → All paints** to edit both.
- Draw the vein with a brush. In **Edit → Nodes**, select the line and drag its offset grip to change one width, or choose **Width** to preview the entire stroke. **Pressure** scales its current profile. **Uniform** starts from its widest sample. **Grow**, **Fade** and **Both tips** taper along distance traveled. The scale runs from 25% to 400% and tip thickness is relative to that sample's width. Cancel leaves every sample intact. Applying a second profile works on the first result. Undo first to start again.
- **Layers → Adjust opacity** changes the whole layer in one-percent steps. Overlapping artwork on that layer composites together. Object opacity affects just the selected path.
- In **Adjust opacity**, cycle through the blend modes above the slider. Try **Multiply** for shadows on a new layer and **Screen** for highlights. The whole layer blends once against the artwork underneath. Paper and grid stay out of the calculation. Tap the mode name to reset to **Normal**. **Apply** records mode and opacity together. **Cancel** restores both.
- **Shape** creates ordinary editable paths. Choose 3–64 polygon sides or star tips, change the inner radius of a star, or choose a rounded corner radius up to half the short side. Enable equal sides before dragging to make regular polygons.

For a precise centerline, start with Pen. Select the open stroke in **Edit → Path → Width**. The preview starts with both tips tapered. You can use any width profile, including a borrowed one. **To ink** replaces the Bézier stroke with editable pressure samples in the same place. Corners stay put, curves flatten to a 0.005 page-unit tolerance, and even a straight line gets 128 intervals for shaping the width. Cancel keeps the handles. Undo restores the exact original after conversion. Saving the result as editable SVG keeps the samples.

In **Width → Local**, tap on the line to move the blue ring, even between samples. Pull directly away from the line to thicken it. To thin it, drag either blue dot toward the ring. Drag outward to thicken it again. If a dot is off the page or under a control, use the other dot or the scale slider.

**Reach** sets the distance on each side as a fraction of the entire stroke length. The scale changes pressure most at the ring and fades to the original width along the line. A crossing farther along can stay untouched. Tap a different spot to move the same adjustment. To keep two swells, apply the first before starting the second.

Ink snaps to nearby samples. Between them, a width change adds a point under the ring and up to two more where the adjustment ends. A tap at 100% adds nothing. If the stroke reaches the 32,768-point limit, tap an existing sample or zoom out to make snapping easier. **Undo** restores the original samples in one step.

On a long edge, **Local → Detail** adds a sample at each missing reach limit. Try it on the first point of a two-point line with Reach at 25%. Only the first quarter changes. Turn Detail off to spread that change to the next existing sample instead. Between samples Detail stays on. Move back to a sample to restore your choice.

**Both tips** can also add detail. The stroke returns to its original pressure a quarter of the way along the line and starts thinning again at three quarters. The scale still applies to the whole stroke. With no interior sample, Detail stays on to keep the middle wide. Setting Tip to 100% removes the extra points. For **Trim**, switch back to **Pressure** (or **Ink** on a small screen) at 100% scale.

In **Width**, use **Copy width** to remember the visible taper and leave the original untouched. Select another line, open **Width** again, then try **Recall** or **Reverse**. Ink matches distance along the line, starts from the destination’s widest nib and scales by the percentage shown. Repeated positions use the largest source nib. Ink keeps one profile in memory until you replace it or reopen the app. The applied widths survive reopening without the profile.

### Reuse a pressure profile across drawings

1. Open **Width** on a stroke. Try **Grow**, adjust the tip, or shape the line with **Local**. You can also start from an open Pen path.
2. Choose **Profiles → Store** and tap one of the four slots. Tapping an occupied slot replaces it. **Back → Cancel** leaves the drawing unchanged and keeps the saved profile.
3. On a different stroke, choose **Width → Profiles** and tap a saved slot beside its miniature. Try **Reverse**, tap the profile number to return to the forward direction, and set the scale. **Apply** writes the widths into the drawing. Use **To ink** on an open Pen path.
4. To use the session copy again, choose **Pressure** (**Ink** on a phone) and **Recall**. In **Profiles**, choose **Clear** and tap a slot to remove a saved profile. This leaves applied widths and Undo intact.

Slots are local to this app on this device and may be evicted. Each stores the shape of the stroke’s width along its length, independent of size, color or location. If a detailed profile cannot fit within 0.5% of the widest sample, the slot stays unchanged. Use **Copy width** to keep that profile at full precision for this session. By default both methods sample at the destination’s existing vertices.

### Keep the peaks on a sparse line

Try copying **Both tips** from a stroke with a broad middle onto a line drawn with only two samples. Ordinary **Recall** reads just the thin ends. Tap **Detail** to see the middle swell again. The same switch works with saved profiles and **Reverse**. Try changing the scale or switching Detail off before applying. Each preview starts from the original line.

Detail keeps your existing samples and adds points along the line where the borrowed profile changes. The new points are editable after **Apply** or **To ink**. Undo restores the whole stroke in one step. If the result needs more than 32,768 points or two points would land together, turn Detail off or try a simpler profile.

## Make a dotted or dashed outline

Select an unfilled Pen path, then **Path → Dash**. Drag **Dash length** and **Dash gap** to change the repeat, or turn on **Dots**. Choose **Butt** for ends flush with the interval. **Round cap** and **Square** reach half the stroke width beyond each end, so increase the gap beyond the stroke width to show space. Dots can be round or square. A square turns with the line. Choose **Round join**, **Miter** (limit four) or **Bevel** where a dash crosses a corner. **Phase** slides the start along one repeat. **Fit** centers a mark at both ends or across the seam. On a line-only path, Fit adjusts each side independently to center marks on corners. Curves use one interval along the entire path.

To alternate long strokes, short strokes and dots, choose **Pairs → Add pair**. The new dash starts at a third of the selected dash length and uses the same gap. Select **Pair 1**, **Pair 2** or **Pair 3** to adjust just that part of the repeat. **Remove pair** deletes the selected pair. Choose **Ends** to change the cap and join for the entire row. If any pair uses dots, choose a round or square cap. Phase moves the whole pattern. Fit centers the first pair’s mark on each corner or endpoint.

Use **Original** to compare, then **Preview → Expand** to replace the stroke with one filled path. In **Path → Break apart** you can then move the dashes individually, within the separation limit. Undo recovers the original stroke. The pattern itself is no longer adjustable once expanded.

The tool accepts one contour, 0.001–256 units wide. It measures a flattened guide with at most 16,384 points, 0.03 page-unit tolerance, up to 256 dashes, 256 samples per dash and 4,096 total outline knots. Empty patterns, oversized shapes and ambiguous loops can prevent expansion. Try a different interval or split the path.

## Cut a gap in a pressure stroke

Choose **Edit → Nodes**, select the stroke and tap **Width → Trim**. Tap twice along the centerline in either order. Choose **Point A** or **Point B** to move a cut, then tap again or use **Start** or **End**. Preview **Erase span** to remove the middle, or **Keep span** to crop both ends. Apply commits the cut. Cancel leaves the original stroke unchanged, including its widths.

Ink interpolates pressure where a cut falls between samples. Short cuts can leave round caps touching. Erasing an interior span gives two independently editable strokes next to each other in paint order. At a crossing with translucent ink, two independent strokes can darken the overlap. Use the ordinary eraser to remove a whole mark.

## Cut through hatching

Open **Eraser** and choose **Cut ink**. Set the diameter from 4 to 64 screen points. A translucent trail shows where the tip has been. Cross several lines, double back and lift to cut them together. The new round ends preserve the local pressure. Dots inside the sweep disappear. Strokes beneath another mark can be cut too. Only freehand pressure ink on the current editable layer participates. Pen paths, Blob outlines and fills stay intact. **Whole** removes entire marks, including paths.

One Undo restores all the original strokes. Use Escape during a sweep, or **Cancel** during processing, to discard the pending edit. Inverted pens follow the chosen eraser mode. The diameter is separate from brush width. Zoom in to make a finer cut.

The complete cut must fit. One gesture accepts 2,048 positions, 512 separate intervals, 65,536 original samples across affected strokes and a span of 65,536 layer positions from the first split through the last original mark, including extra pieces before it. A very deep stroke may exceed that last limit. Insufficient geometry history, storage or capacity leaves the drawing untouched. Translucent pieces which cross can darken the overlap.

## Combine two shapes

### Make a hole or group separate outlines

Choose two closed fills on the same layer and tap **Mix → Compound**. All the outlines now share the back object's fill rule, paint and position in the stack. Either object can already have several loops. A path may contain several islands or a hole. **Flip & combine** reverses each front loop first. This keeps cubic handles intact and is useful for punching a window through two nested shapes drawn in the same direction.

**Path → Even-odd** makes a hole anywhere an even number of boundaries overlap, including the center of a five-pointed star traced in a single loop. Choose **Nonzero** to switch back. These commands change the selected fill and its hit area in one undo step. They preserve the nodes, border, and gradient. The button shows the rule you can switch to.

Ink starts with nonzero winding. Nested loops drawn in opposite directions cancel inside the smaller one. If the center still has paint, tap a node on that loop and choose **Path → Reverse loop**. For partially overlapping outlines a reversed loop can leave both outer lobes visible. Use **Minus Front** for subtraction.

Drag a node to reshape its own loop. **Path → Break apart** gives each loop its own copy of the shared paint, so a former hole becomes filled. Pieces stay together at the same depth. Use Undo to recover the original compound. Breaking apart is limited to 65,536 affected positions in that layer. Break apart before using single-outline tools such as Cut or Blend.

### Combine overlapping areas

Draw two overlapping filled rectangles or polygons on one layer. Select both using **Edit → Box**. Choose **Mix**. **Union** keeps their combined area and **Intersect** keeps their overlap. **Exclude** keeps only areas covered by one shape. All three use the front object's paint. **Minus Front** cuts the front silhouette out of the back object and keeps the back paint. **Minus Back** does the reverse. Each result opens in Nodes at its previous depth. Undo restores both originals.

**Divide** cuts both paths into separate objects. For example, a narrow bar crossing a square makes five independently editable pieces. The overlap gets the front paint. Every piece keeps its source gradient in place and inherits its outline, including on new edges. Translucent overlaps now show only the front paint. An enclosed hole stays with its surrounding ring. The first overlap opens in Nodes. Identical shapes or a pair with no overlapping area stay unchanged. The limit is 64 pieces and 65,536 affected layer positions.

Straight edges combine immediately. If either path has curves, **Curves** opens a preview. Try subtracting a rectangle halfway across an arch. After **Apply curves**, the surviving half of the arch has a handle at the cut. You can bend it again in Nodes. **Original** and **Preview** let you compare both versions before committing. The same controls work for Divide.

If a crossing lands on a knot, edges touch, or Ink cannot separate close cuts, the curved preview can be unavailable. Move one object slightly or choose **0.1 pt**, **0.25 pt** or **1 pt**. **Apply lines** (**To lines** on narrow screens) replaces curves with short lines, including along untouched edges. Zoom in or choose a finer precision to reduce the error. Undo recovers the original handles.

To cut two windows in a panel, select the panel and the first window and tap **Minus Front**. Select the result together with the second window and repeat. Either object may already contain holes or separate islands. An even-odd object keeps its alternating areas. A nonzero loop with paint on both sides drops out of the resolved outline. Divide keeps a hole attached to the piece around it. The Curves preview works across all these loops. For example, cut down the middle of two arched windows. Nodes gives you half an arch on each outside piece, with the original tangent at each cut. Untouched curves keep their handles. Separate pieces can show a faint seam when a viewer smooths each edge independently.

Use up to 256 nodes across both objects, including samples when converting to lines. Within one object the loops must be simple and must not touch or cross each other. Exclude can produce islands that touch at a single point. Separate those before the next cut. Use **Path → Break apart** to move individual pieces. An empty result, ambiguous point contacts or a cut with no area leave the selection unchanged. Exclude also refuses a pair that both overlaps and shares an opposite-facing edge elsewhere. Raw brush samples need conversion to a path first.

## Select objects with a shared appearance

In **Edit**, tap a path or select a group with Box or Lasso. Open **Select same**. For a set, Ink uses the first selected object in paint order. Back, Escape or a tap on the canvas closes the picker without changing the set. Cancel a scan to keep your previous selection.

* **Same RGB** compares the primary color, even between a fill and a line. **Opacity** compares just that color’s alpha. For gradients both use the first stop.
* **Fill color** matches solid fills by RGB. Gradients must also share the same kind, remaining colors, stop positions and fades. You can move or rotate the gradient without breaking the match.
* **Stroke color** finds both borders and standalone lines of that RGB. **Stroke weight** matches fixed widths regardless of color.
* **Object kind** distinguishes editable paths, filled marks and freehand lines. **Fill & stroke** checks the fill and stroke together, including alpha and fixed stroke width. It ignores dash pattern and cap style. Freehand lines can vary in width, so neither fixed weight nor combined paint is available for them.

For example, select one outlined shape and choose **Stroke color** to move every matching border and line together while leaving solid fills of that color alone. Only editable artwork on the active layer participates.

### Match several properties at once

To find thin blue outlines, select one and tap **Select same → Combine**. Tap **Stroke color** and **Stroke weight**, then **Select matches**. Ink checks both properties on each object in a single pass. A thicker blue outline and a thin red line both stay outside the selection.

Tap a highlighted property again to remove it. To include nearby shades and widths, adjust **Tolerance** and **Weight** before selecting matches. Color and opacity share the first slider. **Opacity** always checks the primary color, which is the fill on an outlined shape. **Fill & stroke** still requires an exact match. Tap **Combine** again to clear the choices and return to one-tap selection.

### Select everything else on this layer

To protect a logo while moving the rest of a drawing, select the logo with **Box** or **Lasso**, then tap **Invert** (**Inv** on narrow screens). Drag inside the new bounds to move the other objects. To keep all blue objects in place, use **Select same → Same RGB** before inverting.

Like [Inkscape’s current-layer command](https://wiki.inkscape.org/wiki/ReleaseNotes041), Invert exchanges selected and unselected objects on the active layer. Ink skips erased objects and leaves other layers alone. Inverting an empty set selects the entire editable layer. Inverting the entire layer clears the set. On a long scan, tap **Cancel** or press Escape to keep the previous selection.

The large blue frame shows where you can drag the group. Small blue corners identify the selected objects inside it, following [Inkscape’s individual selection boxes](https://inkscape-manuals.readthedocs.io/en/1.3/selector-tool.html). A shape inside the large frame can still be outside the selection. Check the count above the canvas.

Ink draws individual corners for two to 64 objects. If rebuilding missing bounds would require reading more than 4,096 freehand samples, or the group is larger, Ink shows just the group frame and count. It never shows corners for only part of a group.

### Pick up nearby shades

Select a blue object, open **Select same** and raise **Tolerance** to 3. Choose **Similar fill** (**± Fill** on narrow screens) to include fills within three steps of the reference in **each** red, green and blue channel. The slider goes from 0 to 255. Use the minus and plus buttons to change one step at a time. Reopening the picker resets it to zero for exact matches.

For example, a fill of `#204080` picks up `#23437d` but leaves `#244080` alone. The comparison always starts from the reference color. With a gradient, every corresponding stop must be close enough, with the same gradient kind, stop positions and fades. A gradient never matches a solid by fill. Use **Similar RGB** to compare just the primary color across fills and lines.

**Similar stroke** checks the border or line color. **Similar opacity** checks the primary alpha byte on the same 0–255 scale. Object kind and combined paint always match exactly.

### Select lines of similar thickness

Select a line or outlined shape and open **Select same**. Leave **Weight** at zero for an exact match. To find borders and lines from 4 to 12 units wide, start with an 8-unit stroke, set **Weight** to ±4 and tap **Similar weight** (**± Weight** on narrow screens). Ink includes both endpoints and skips pressure strokes and shapes without a border.

As in [Illustrator’s Magic Wand panel](https://helpx.adobe.com/uk/illustrator/desktop/manage-objects/select-objects/select-objects-magic-wand-tool.html), stroke weight has its own tolerance. Ink uses page units regardless of zoom. Drag the slider from 0 to 64 or tap minus and plus for quarter-unit steps. Color tolerance has no effect on width. Reopening the picker resets both sliders.

## Arrange and repeat the motif

1. Drag a Box or Lasso. Use **Add** or **Subtract** for the next gesture. The tool then returns to **Replace**, so you can drag the result. **Select all** scans the editable layer. **Select same** finds related objects on that layer. The previous set remains available until the scan finishes. **Clear** drops the selection.
   To change which object covers another, open **Align** and use **Lower** or **Raise** for one step, **Back** or **Front** for an extreme. Adjacent selected marks move together. The selection follows them. These controls stay within the current layer. Exit **Key object** by choosing **Selection** or **Page** to see them again.

   **Lower** and **Raise** work even when the selected objects are far apart in a large layer. Ink counts the selection, the neighbors it crosses and any erased marks it has to skip toward those neighbors. The limit is 65,536 positions per step. **Back** and **Front** count the entire range to the edge. Older builds that count the full range for every command cannot replay steps across wider gaps.

2. Choose **Align**, an axis and a reference. **Selection** uses the set's painted bounds. **Page** uses the sheet. **Key object** lets you tap a selected mark that must stay fixed. Align an edge or center, space centers evenly or equalize gaps. With a key object, set a gap in page units and tap the gap button. Neighbors spread in both directions. Objects can land outside the page. Extremely overlapping selections that would reverse center order are refused.
3. **Transform** starts around the selection center. Tap a point on the page to choose a pivot. **Recenter** restores the original pivot. Set angle, size and whether to scale stroke widths. **Apply** replaces the artwork at the same depth. **Copy** leaves the originals behind. The blue preview shows centerlines for small sets and bounds for larger ones.
   In **Stretch**, change the horizontal and vertical scales independently from 25% to 200%, flip either axis and shear horizontally or vertically by up to 60°. The pivot stays fixed. **Keep widths** leaves strokes alone. **Scale strokes** multiplies circular widths by the geometric mean of both scales. Use Outline first if you want to stretch the nib shape itself.

   To rotate a row of leaves without moving their centers, select them and turn on **Each object** in **Rotate** or **Stretch**. Tap **X · Center** to cycle through left, right and center. Tap **Y · Middle** to cycle through top, bottom and middle. Together they choose one of nine points on each object's painted bounds, including its stroke. For example, choose bottom middle to grow each leaf from its base. **Recenter** resets both axes. Turn **Each object** off to return to the shared pivot you set earlier.

   For one selected object, **Anchor** gives you the same nine choices. Turn it off to pick a point on the page.

   With **Each object** on and more than 128 objects selected, the blue preview samples the selection and shows the count in the title. When available, **Copy** and **Apply** transform the whole selection in one undo step.

   To rotate thousands of dots in place, use **Apply**. It can change up to 65,536 dots at once. Longer strokes and curves use that allowance faster. If the selection exceeds the copy limits, **Copy**, **Grid** and **Radial** are disabled. Use a smaller selection to duplicate the artwork. Older builds that restrict **Apply** to the copy limits cannot replay larger edits.
4. Choose **Grid** for up to eight rows by eight columns. The original occupies the first cell. Each gap is a percentage of the motif's painted width or height, from −50% to 150%. Choose **Radial** for 3–16 positions around a center. Tap **Copy** to create individually editable objects. Undo removes all new copies together. There is no persistent link between copies.

   For a textile layout, tap **Straight** to cycle to **Brick rows** or **Brick cols**. Every second row shifts right by half a column pitch, or every second column shifts down by half a row pitch. Pitch includes the gap. Ink leaves the original in the first cell. The last row or column can extend beyond the page.

   Tap **Flip rows** or **Flip cols** to cycle through X (left to right), Y (top to bottom), XY (both), and off. Each flip applies to every second row or column. The entire motif flips around its painted center, including the spaces between objects. Two X flips at the same cell cancel. X and Y together give a half turn. Reducing the count to one clears the flips and offset for that dimension.

   In **Radial**, tap the drawing to set the center. **R** shows the distance to the painted center of your selection, rounded to drawing units. **Page center** restores the original pivot. The upper slider sets a sweep of 1–360°. A fan includes its first and last angle. **Full circle** closes the gap without doubling the first copy. Tap **Clockwise** to reverse direction. New copies stack in sweep order above the original.

   Tap **Turn copies** to keep each motif **Upright**, for example to put upright digits or icons around a dial. Pick a center away from the motif first. With zero radius all the upright copies would coincide, so Copy is disabled. The pivot used for Rotate and Stretch stays separate.

5. Use **Along** to make a border, string of beads or row of stitches. Select a single continuous path and the artwork to repeat with Box or Lasso, then open **Transform → Along**. The first open path in selection order serves as the guide. If all are closed, the first eligible loop wins. Use **Guide** to cycle through the candidates. Ink treats all other selected objects as one motif and initially centers its painted bounds on each placement.

   Adjust the count, size and extra angle. **Follow** turns each motif along the path. Switch it off for upright copies or when a sharp reversal makes the direction ambiguous. At full spacing, open paths include both ends. Loops visit the start once.

   Tap **Placement** to change how the motif sits on the guide. Tap **X** to cycle through center, left and right, and **Y** for middle, top and bottom. Size and angle changes keep that point on the guide. Tap **Placement** again to return to count, size and angle.

   **Spacing** sets the distance between copies to 10–100% of the normal step. **Shift** moves the first copy by a percentage of the entire path. To slide a row along an open path, reduce spacing first. For example, 60% spacing with 20% shift centers the row. Ink limits the shift to keep the last copy on the path. On a loop the row can wrap around the start.

   **Add copies** selects the new objects and leaves both the original motif and the guide in place. The copies are independent. Undo removes the batch.

## Repeat a transform

To arrange petals around a flower, select one petal and choose **Transform**. Tap the flower’s center on the page, choose the angle and tap **Copy**. The new petal is selected. Tap **Copy again** or press **T** to add the next petal. Undo removes one petal at a time.

After you tap **Apply** in **Rotate**, **Stretch** or **Mirror**, **T** or **Apply again** changes the selected artwork in place. You can select different artwork first. When space is tight the button reads **Again** or disappears. For a preview on any screen, use **Transform → Recall** and choose **Apply** or **Copy**.

Ink remembers the last successful rotation, stretch or reflection from this panel during the session. A centered pivot follows the current selection. **Each object** and **Anchor** recalculate positions from the new painted bounds. A point you tapped and a mirror line stay fixed on the page, even if you placed the line with an edge button. Mirroring twice across that line restores the original orientation.

Canceling a preview leaves the previous settings available. Undo and redo change the drawing without changing the remembered settings. Reopening the drawing clears them. The regular Duplicate shortcut still makes an offset copy.

## Budgets and recovery

| Work | Bound or storage choice |
| --- | --- |
| Radial brush | 2–8 rotations or 2–8 mirrored pairs including the original. At most 16,384 source pressure samples, with at most 65,536 across all images. Eight images allow 8,192 per stroke. Sixteen allow 4,096. The journal stores the original plus 19 bytes for mode, count, layer and center. |
| Mirror | Up to 16,384 input points or 65,536 derived path samples across the copies. Recovery stores the source once plus the page dimensions and axes. A placed or tilted mirror stores a pivot instead of dimensions and adds one byte for the angle (−90° to 90°). |
| To path | 3–4,096 freehand Fill samples. The five-byte command identifies the original mark. The points and path share the contour history budget. |
| Outline | Up to 256 samples after subdivision at 0.05 page units, 1,536 boundary fragments and 65,536 separation checks after bounding box rejection. Recovery stores the resulting path. Alternate samples or controls share the contour history budget. |
| Edge targeting | 14 screen points, up to 16,384 subdivision visits. A failed search offers no custom split. |
| Local curve edit | At most 4,096 nodes and 32,768 derived samples per path. The journal stores adjacent controls or a structural command. Smart delete stores the fitted result. |
| Simplify | At most 128 fit attempts per update and 12 passes. Each pass charges its worst fit against the remaining tolerance. Final tessellation and publication are synchronous. The journal saves the chosen curve and Undo shares the contour history budget. |
| Distort | One path with both width and height. Use **Pen copy** first for pressure ink. The result must fit in 4,096 nodes. |
| Edges | One open, closed or compound path. Size 1–128 page units. Up to 32 cycles per original segment. Two new nodes per cycle must fit within 4,096 nodes in total. Simplify first if even one cycle would exceed the limit. |
| Warp | One open, closed or compound path. Radius 12–256 screen points. Push moves by at most four radii. Twirl reaches a half turn at the center, Pinch and Swell change the local scale there by up to 90%. Paths allow up to 16,384 subdivision visits and 4,096 output nodes. Pressure strokes allow 32,768 samples including inserted points. Strong bends can cross another edge. |
| Extend | Start within 14 screen points of the chosen end. Move at least two points from the contact and endpoint. Up to 4,096 samples and 4,096 total knots after joining. Recovery stores only the new section with its shared anchor. |
| Redraw | Up to 4,096 samples. Endpoints must land within 14 screen points of the path, at least two screen points apart. Recovery stores the replacement path. |
| Shape Builder | Same input and intersection limits as Mix. Up to 64 regions. Region picking uses 0.25 screen point tolerance. Recovery stores a 10-byte header and the accepted path. |
| Compound | 4,096 total knots across all loops. Break apart reuses local coordinates and shared placement. The 10-byte recovery command stores only the operation, slot and operand. |
| Mix | 256 input anchors total after subdivision, 512 vertices including intersections. Coordinates relative to the survivor must be within ±1,000,000. Tiny features and unstable crossings may be refused. The operation shares contour history with Join. Recovery uses 10 bytes for polygons, 18 for line conversion, or a 10-byte header and the accepted path for Curves. Curved Divide stores two more count bytes and up to 2,048 knots across all pieces. |
| Offset | 1–128 page units, up to 256 anchors. A miter can reach up to eight times the distance. Up to 12 disjoint or nested loops and 512 output anchors. A simple polygon with Miter needs eight journal bytes. Other edits store a six-byte header and the accepted Bézier frame. |
| Blend | Up to 4,096 interpolated knots total and 32,768 samples. A group record stores the new objects together. |
| Corners | Size 1–128 page units. Trims stop at 49% of the shorter edge on either side. One extra node per corner. Nine journal bytes per command, same history budget as Cut and Join. |
| Stack | Up to 65,536 layer positions in the affected range, including erased marks. The journal uses six bytes plus four per selected mark. History stores cycles of changed positions within 4,194,304 Int32 words including capacity and entry overhead. No stroke buffers are duplicated. |
| Palette | Up to 32 distinct RGB values. Scan about 16,384 simple marks or 2,341 shaded or bordered paths per slice. Allow one byte per slot through the last selected position. History reserves a pair of words per color and entry overhead. For main colors, a continuous selection can store 6–32 row indices per 32-bit word plus the first slot when that beats one word per changed mark. All paints uses one word per changed mark and a second for each mark with several changes. Journal size depends on the selection ranges. |
| Paint | 18 bytes per command, up to 65,536 paint changes in the active history. |
| Trim | 32,768 source samples, up to 65,536 later positions on the layer for a split. Shares the transform history budget. Recovery stores 22 bytes, including both fractional cut positions. |
| Draw behind | Up to 65,536 existing layer positions. An opaque pressure stroke on an opaque layer can keep 600,000 samples. Fill or translucent underpainting stops at 16,384. Oversized mirror groups fall back to the original beneath the artwork. |
| Freehand Width | 32,768 samples per stroke for profile preview. The clipboard holds up to two arrays of 32,768 Float64 values. Width history charges the allocated sample capacity plus per-entry overhead against 2,097,152 Float64 words. |
| Align | At most 65,536 objects and 524,288 freehand samples. The synchronous sort and publication can exceed a display frame. Only changed axis positions enter history. |
| Transform | **Apply** allows up to 65,536 objects and a 3 MiB source estimate. **Copy** allows 4,096 objects and a 2 MiB estimate. Both allow up to 65,536 points, counting authored samples, knots and derived curve samples together. Apply retains alternate geometry within a 16 MiB budget. A shared pivot costs 39 bytes (64 with Stretch parameters) plus four bytes per slot in the journal. Each object uses a 48-byte header plus 20 bytes per slot, including the exact pivot used for replay. |
| Along | Up to 64 selected objects, one continuous guide with at most 16,384 flattened points and a motif of up to 4,096 author points or knots. The preview holds 2–64 placements, at most 256 new objects and 32,768 author and flattened points combined. The 2 MiB copy record and document limits also apply. |
| Grid and radial copies | Copy limits cover all additions together. Encoded copies must also fit a 2 MiB record and document limits. |
| Cut and Join | Alternate paths and any appended tail charge a 262,144-knot history budget, including allocation capacity and per-entry overhead. |

These limits apply to individual operations and history types. They do not establish a total process memory ceiling. See [performance](performance.md) for whole-document measurements. The recovery journal has new commands. Export an editable SVG before opening a drawing with an older build.

## Check the workflows

Run from the repository root with the project environment active. The browser scripts require Playwright with the selected engine installed. The independent raster check requires Pillow and Inkscape on the path.

```sh
bash scripts/test_vector_editor.sh
bash scripts/build_hosted_web.sh vector-editor
python tests/vector_workflows.py --engine chrome --evidence output/vector/chrome
python tests/vector_workflows.py --engine webkit --evidence output/vector/webkit
python tests/vector_cache.py --engine chrome
python tests/vector_render_workflows.py output/vector/chrome
```

The browser scripts use isolated profiles, exercise actual controls and compare path geometry after reopening. The raster check compares exported SVG with independently specified shapes at 2048 × 1304. These checks do not measure Pencil latency or sustained frame pacing.

## Stamps across drawings

Choose **Edit → Box** or **Lasso**, select artwork, then tap **Stamps**. Pick one of four slots and **Save selection**. Use **Done** to leave the drawing untouched. Each slot holds up to 256 objects, subject to the 64 KiB encoded size and copy limits. Ink keeps widths, colors, gradients, borders and author geometry in page coordinates. It leaves behind layer opacity, clipping and layer identity.

In another drawing, open **Stamps** even with nothing selected. Choose a slot and tap the page to position its center. Use **Size** (25–200%), **Turn** or the quarter-turn button. **Center** recenters the preview. **In place** resets position, scale and angle to the source. **Place** creates independent objects on the current layer and selects them. Undo removes that placement together.

Replacing or clearing a slot requires confirmation and leaves previous placements alone. These local preferences can disappear when app or browser data is cleared. Keep your original drawing. A failed save leaves the drawing untouched.

### Brush an existing stroke

Select one Pen contour, filled shape or Pencil stroke with **Box** or **Lasso**. Open **Stamps**, choose a saved design, then **Art brush** or **Spray**. Tap **Use path** to follow the selection. While the path is selected, stray touches cannot draw over it. Tap **Clear** to draw a new trail. The preview follows the original path direction, including any translation.

For a border, select a closed shape. Spray distributes impressions around the loop without doubling up at the seam. Pattern bends the design around the whole outline. **Space** leaves a gap across the seam too. **Replace** removes the whole guide, including its fill. To keep that fill, leave Replace off. Use one contour at a time. Compound paths need to be separated first.

Enable pressure to use the relative width of the stroke. The widest point gives full size and the minimum is 25%. A Pen path has uniform width. The guide must have measurable length and fit the 16,384-point limit. **Place** keeps the original guide and adds independently editable objects on top of the layer.

To remove the guide and keep its position in the stack, turn on **Replace** before placing the brush. Tap again to compare. Undo restores the exact guide, including pressure and placement. Replacement supports up to 256 new objects and 65,536 existing positions above the guide.

### Paint a trail

Pick a saved stamp and choose its angle. Tap **Spray** and draw on the page. Tap once for a single impression. A new gesture replaces the preview. **Size** scales each copy. **Gap** sets the distance between centers as a percentage of the longer side of the scaled stamp. **Follow trail** turns each copy along the stroke. **Scatter** varies the distance to either side and **Shuffle** changes the pattern.

Under **Vary**, enable **Pen pressure sizes stamps** to go from 25% to 100% of the chosen size. Pressure is interpolated along the trail. A release preserves the last contact value. With no pressure data the size stays at 100%. **Spin** varies the angle by up to 180° either way. **Shrink** randomly reduces each copy by up to 75%. The combined size stays at least a quarter of the chosen setting. **Spacing** returns to the first controls. Varying size and angle leaves the centers in place.

Use **Clear** to remove the trail, **Single** to return to one stamp or **Cancel** to exit. **Place** commits the preview as independent objects in one undo step. You can change the preset later without changing placed artwork. The guide accepts 16,384 distinct points. Each trail allows up to 64 copies, 256 total objects and 32,768 geometry entries including curve samples. Increase the spacing or shorten the trail if it exceeds the limits.

## Inspect the drawing in Outline view

Open **Layers → Outline** to see through overlapping shapes. Closed fills show their contours, strokes show their centerlines and a single tap shows a small dot. Lines stay one screen point wide while zooming. Visibility and group opacity still apply. Choose **Preview** in the same place to restore the painted drawing.

Selecting or erasing still uses the painted geometry, including filled interiors. Use **Select behind** to reach covered objects. While drawing, pressure feedback stays in color until lift. Changing width, paint, palette or opacity temporarily restores color for comparison. The view is local to this window. It does not enter history or change PNG or SVG output.

## Slice a shape

Select a filled shape with **Edit → Nodes**, then open **Path → Knife**. Swipe from outside the shape to the other side. Pink edges show the proposed pieces. Switch between **Freehand** and **Straight** to try the same swipe with and without its bends. **Original** hides the cut and **Pieces** brings it back. A fresh swipe replaces the proposal. **Apply** cuts the shape in one undo step. Move or recolor the pieces separately.

A single swipe can pass through several arms of a shape. A partial pass stops short of a cut. The new seam has straight segments, and curves along the original edge keep their handles. Each piece inherits the original paint, so an outline also appears along the new seam. For a seamless fill, remove the outline before cutting.

Start with one simple closed contour of up to 256 knots. Steer clear of tangencies, doubled edges and crossing your own blade. Freehand reduces up to 4,096 samples at a tolerance of 0.4 screen points. The blade can have 256 vertices and produce up to 17 pieces with 832 knots in total. Simplicity checks use a flattened boundary, limited to 512 sides. If a narrow slice fails, zoom in and try again.

### Erase part of a fill

In **Path → Knife**, turn on **Erase**. Tap to punch a hole or drag across an edge to cut a notch. Sweep all the way through to open a channel. The pink brush shows the material you are removing. After lifting the pen you can choose **Straight** to use the two ends of the gesture, adjust **Cut diameter** from 4 to 64 screen points or toggle **Pressure**. A mouse or a finger uses the full diameter. Tap **Original** and **Preview** to compare.

Choose **Tip** for the same angle and roundness controls as the Blob brush. Try a 45° angle and 25% roundness for a diagonal chisel. The long axis follows **Cut diameter**. The short axis can go down to 5% of that width. **Pressure** scales both axes. You can draw directly with the controls open or reshape the latest proposed cut. **Reset** restores a circle. Tap **Back** to keep the tip for the next cut. Each new Knife session starts round and your drawing brush stays unchanged.

**Apply** keeps one object, even when the cut creates separate islands. The original outline, if any, also runs around the cut. Use **Break apart** for independent islands. Breaking apart a hole makes it a filled object too.

To keep a cut and start another, choose **Next cut**. Until then, drawing again replaces only the latest proposal. **Undo cut** discards that proposal or, if you haven’t started the next stroke, removes the last kept cut. A missed cut blocks Apply. Try again or use Undo cut to get back to your kept work. Cancelling a pen stroke restores the preview. **Cancel** or Escape drops the whole batch.

Keep up to 16 cuts in one edit. **Apply** works immediately after Next cut too. One document Undo restores the entire object. With kept cuts or a compound path, Knife stays in Erase mode. To slice off separate pieces with a thin blade, start with a single outline.

For a cut that leaves nothing behind, use the Whole eraser instead. The eraser reduces up to 4,096 samples with a quarter-screen-point tolerance for position and width. The brush sweep can use up to 256 reduced samples. Both input boundaries together have a 256-knot limit and must also fit the curve subdivision budget. If the sweep doubles back or leaves very fine detail, try a shorter gesture. Zoom in if the tip would exceed 256 document units.

## Bend a stamp along a stroke

Draw a long leaf pointing right and add a vein in a second color. Select both with **Edit → Box** and save the selection in **Stamps**. Tap **Art brush** and draw a loose S. The blue guide follows your hand. When you lift, the left end of the leaf starts where you touched down and the point lands where you lifted. **Reverse** swaps the ends and **Flip** swaps the two sides. The single stamp's Turn setting has no effect here.

**Width** scales the artwork across the trail. **Pen pressure varies width** narrows it to 25% of that setting at the lightest touch. A line with varying pressure becomes editable ink. A line with constant pressure keeps its Pen controls. Borders on filled objects keep a constant width. A pointer without pressure uses full width. **Clear** removes the proposal. **Single** goes back to positioning a stamp. **Place** makes independent paths and ink strokes that you can edit and undo together.

Use solid colors and save artwork that has some horizontal extent. A gradient would need a different paint model to bend with the artwork. A very tight turn can fold the sides over each other. Try less width or a gentler stroke. The brush follows a smoothed version of the trail through at most 129 evenly spaced positions and fits editable curves. Tight details can change. The same 32,768-entry limit as Spray applies across all the artwork.

For an arrow, try **Protect ends**. Set **Left** to 10% if the tail takes a tenth of your original drawing, and **Right** to 30% for a head that takes three tenths. The shaft stretches while those ends keep their lengths at the chosen width scale. **Reverse** moves the head to the start of the trail. If the ends would meet, draw a longer stroke or shorten the protected regions. **Stretch entire stamp** resets both sliders.

### Repeat a motif

In **Art brush**, tap **Pattern**. Draw a trail or tap **Use path**. A row of leaves bends with the guide. **Stretch** adjusts every leaf to fit. **Space** keeps the original length at the chosen width and divides any spare room into gaps. A single leaf sits in the center or shrinks to fit a shorter stroke.

**Fewer tiles** and **More tiles** set a count. **Automatic count** uses the nearest count for Stretch or as many whole leaves as fit for Space. If the leaves would overlap, decrease the count or the brush width. **Once** returns to one stretched design. Return to **Width and direction** to change direction, pressure or protected ends. Those settings apply to each leaf. A pattern shares one pressure profile, one guide and the same detail limit across all tiles. It can contain at most 64 tiles and 256 objects.

## Fill a shape with a pattern

Save a design in **Stamps**. Select one closed Pen path or shape using **Box** or **Lasso**, choose the saved design, and tap **Pattern fill**. The center of the first tile starts at the center of the selection's outline bounds. Tap the page to move it or tap **Center** to reset.

**Brick rows** shifts alternate rows by half a repeat. **Grid** lines them up. **Size** scales the artwork. **Gap** adds space as a percentage of the tile width and height. **Turn** rotates both the design and the grid. The tile includes the original strokes and borders.

**Place** creates a clipped layer above the source layer and selects the new artwork. The original stays visible in gaps. Holes follow the source fill rule. **Layers → Release** exposes whole copies beyond the boundary. One Undo removes the entire placement. Moving the original or changing the preset later leaves the pattern in place.

Use an editable layer without a clip and leave one free layer. The same boundary limits apply as [Draw inside](#draw-inside-a-shape). The pattern is expanded artwork. It can contain up to 64 tiles, 256 objects and 32,768 geometry entries. Tiles in holes and transparent corners of the bounding box count toward these limits. Increase Size or Gap to reduce the count.
