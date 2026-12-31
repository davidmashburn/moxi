# Click the paint that will change

A click on exposed upper-wing paint should run the same command as the
corresponding wing button. The eyes, highlights and body cover parts of the
wings. A click there should leave the drawing alone because applying a new
wing fill would leave the clicked paint unchanged. The lower wings, ornaments,
frame and empty page also stay inert. Picking by displayed color would make
the gold stars and dots editable by mistake.

The following examples use Ink page coordinates. The window positions are
approximate content points at the current minimum size of 540 × 740.

| Page point | Window point | Expected result |
| --- | --- | --- |
| 300, 400 | 239.60, 213.51 | Paint left |
| 536, 400 | 300.65, 213.51 | Paint right |
| 190, 340 | 211.15, 197.99 | Ignore dark eye |
| 170, 315 | 205.98, 191.52 | Ignore white highlight |
| 395, 450 | 264.18, 226.45 | Ignore body over left wing |
| 250, 620 | 226.67, 270.45 | Ignore lower wing |
| 100, 450 | 187.87, 226.45 | Ignore background inside the wing's bounding box |
| 109, 818 | 190.20, 321.69 | Ignore gold dot |

## How to connect the view

Construct `MothPicker(svg)` once when opening the view. Construction can
raise. The default raster scale of 0.60 matches `view.Bitmaps.get`. Keep the
last submitted `Rect` passed to `append_bitmap` and call
`picker.hit(event.position, bounds)`. Use the event's window content points
directly. Moxi's native window adapter passes the entire image to AppKit,
which draws it into that rectangle with flipped coordinates respected.
The picker reverses this placement, including the clear fractional edge
created when `moth_bitmap` rounds each extent up to a whole pixel.

Map `LEFT_WING` to `A_LEFT`, `RIGHT_WING` to `A_RIGHT` and `NO_WING` to
`IDLE` for either member. Compare explicitly because the left wing is zero.
Keep the existing accessible buttons, keyboard shortcuts and command path.
A direct click should never approve a private preview.

In the input loop, distinguish a press on the picture from one on a button.
Focus the matching button on pointer down. Dispatch once on pointer up only
if the press began in the picture, the same wing is still under the pointer
and the displayed state still matches. Consume a release after a picture
press even if it ends over a button. Cancel on drag, drop, pointer cancel,
layout change or any existing LiveView press invalidation. Clear a held
picture press when another command has changed the model in the same event
batch. A release outside the picture or across wings must do nothing.

## Evidence

Run `experiments/ink_collab/picking.sh` with Mojo on PATH and the usual
sibling ymo checkout. The test renders Ink's real 19-path fixture through
Moxi Canvas using unique opaque red and blue wing fills. It maps every
bitmap pixel center into the specified display rectangle and compares the
geometric hit with the exact rendered color. Each sample is labeled left,
right or neither. A uniform sample has the same label throughout its clipped
3 × 3 neighborhood.

| Raster scale | Bitmap | Display rectangle | Uniform samples | Uniform differences | Mixed-neighborhood differences |
| --- | --- | --- | ---: | ---: | ---: |
| 0.60 | 501 × 626 | 162, 110, 216, 270 | 309,555 | 0 | 991 |
| 0.30 | 251 × 313 | 32.5, 63.25, 350, 400 | 76,531 | 0 | 495 |

Across 392,189 pixel centers, no left pixel selected right or vice versa.
All 1,486 differences were between a wing and neither at boundaries.
Point containment and exact solid pixel color can disagree there because
Canvas blends coverage. The test also checks covered paint, background,
invalid scale, changed wing geometry and points outside the display bounds.

The picker caches Ink's `curve_samples` for each path from the same validated
SVG projection. It scans in reverse paint order using `fill_contains` and
`stroke_hit` with zero extra radius. It is limited to this fixture's simple
opaque paths and current upper-wing bindings. Rebuild it if the geometry,
paint order or raster scale changes. The comparison covers Canvas bitmap
samples before AppKit resampling. The [two-window replay](live.md#replay-and-inspect) also drove the
native AppKit mouse callbacks. Both artists painted exposed fills. Clicks
on the eye, body and paper dispatched no commands. Pressing one wing
and releasing on the other or on the matching button did nothing, as
did releasing a press after a peer's replacement arrived. This checks
specific input points. It does not measure final screen coverage.
