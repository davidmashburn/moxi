# Five different pixels, two causes

**Choose one versioned renderer for authoritative RGBA tiles.** For the
existing one-pixel stroke experiment, use RasterImage to rebuild checkpoints
and compute pixel hashes. Treat Canvas as a preview if its round caps are
acceptable. If artists must see the exact saved pixels, display the reference
bitmap. A brush that needs round caps should explicitly choose that geometry
before establishing its first baseline. Keep the ordered stroke records so
changes to brush semantics can be replayed and compared.

## Where the five pixels come from

The [original trial](raster.md) paints a red horizontal line then a blue
vertical one on a clear 64 × 64 tile. Both have width 1 and alpha 128/255.
The endpoints and the crossing account for every differing byte.

| Position | RasterImage | Canvas | Why |
|---|---:|---:|---|
| Lower-coordinate endpoint of each line, alpha | 128 | 113 | Full major-axis sample versus round cap |
| Higher-coordinate endpoint of each line, alpha | 64 | 113 | Half major-axis sample versus round cap |
| Crossing, straight RGBA8 | `5500AAC0` | `5400AABF` | Different source-over arithmetic |

[RasterImage.stroke_line](../../src/moxi/raster.mojo#L69) clips to pixel
centers, sorts by major coordinate and interpolates between two neighboring
minor-axis pixels. For the horizontal line it visits columns 8 through 56.
It intersects each interval [x, x+1] with [7.5, 56.5]. Column 7 never runs,
so column 8 gets full coverage and column 56 gets half. Reversing the
endpoints leaves this asymmetry in place. A Canvas butt-cap stroke from
(7.5, 32) to (56, 32) reproduced the entire opaque RasterImage line
byte-for-byte. That control is specific to this axis-aligned case.

[CanvasSceneRenderer](../../src/moxi/canvas_renderer.mojo#L413) passes the
coordinates and width unchanged to Canvas's `draw_line_aa`. The pinned
[stroke code](https://github.com/randyzwitch/canvas_mojo/blob/8fcb0c83966ef872248239f9dafd6baaba06204e/canvas/shapes/lines.mojo#L276)
outlines this open segment with round caps. Its [arc subdivision](https://github.com/randyzwitch/canvas_mojo/blob/8fcb0c83966ef872248239f9dafd6baaba06204e/canvas/shapes/lines.mojo#L1142)
gives eight triangles per semicircle. The endpoint pixel covers half a unit
square plus those triangles, or 0.5 + sin(π/8) ≈ 0.882683. Multiplying by
128 and rounding gives 113. [Area accumulation](https://github.com/randyzwitch/canvas_mojo/blob/8fcb0c83966ef872248239f9dafd6baaba06204e/canvas/aa_area.mojo#L444)
uses a Float32 running sum. Supersample settings 1, 4 and 8 produced
identical buffers within each open-line test below.

The crossing has full coverage in both directions. [RasterImage._blend](../../src/moxi/raster.mojo#L54)
retains the fractional surviving red alpha, 128 × 127 / 255 ≈ 63.749,
through normalization and rounds the output channels. [Canvas.blend_over](https://github.com/randyzwitch/canvas_mojo/blob/8fcb0c83966ef872248239f9dafd6baaba06204e/canvas/color.mojo#L176)
first truncates that contribution to 63, adds 128 to get alpha 191, then
uses integer division for the channels. The resulting red is 84 instead of
85. Identical geometry and paint order leave that difference intact.

## Tests and limits

[coverage.mojo](coverage.mojo) predicted every RGBA byte of both crossing
tiles for each shared source alpha from 0 through 255. The two renderers
disagreed at the crossing in **251 of 256** cases. The reference uses
integer ratios for full coverage. At alpha 60 and 204 the ideal red and
blue land exactly on half-byte ties. The Float32 source sits slightly above
the rational alpha while the destination is already RGBA8, so blue rounds
up and red down. This reference covers the two specified primary colors
on transparency, with equal source alphas.

For single opaque red lines, the table counts pixels with unequal alpha,
the subset painted by only one renderer, and the largest absolute alpha
difference in byte units. Reversing each segment preserved its pixels
within each renderer.

| Endpoints | Unequal alpha | Only one paints | Max difference |
|---|---:|---:|---:|
| (8,32) to (56,32) | 2 | 0 | 97 |
| (8,32.5) to (56,32.5) | 98 | 0 | 49 |
| (8,8) to (56,56) | 145 | 96 | 86 |
| (8,24) to (56,40) | 113 | 32 | 90 |
| (−8,32) to (72,32) | 1 | 0 | 127 |

The half-row case exposes a rounding boundary. At column 32 on both
adjacent rows, RasterImage and Canvas butt caps gave 128. Canvas round
caps gave 127 even at the midpoint. This is consistent with finite
precision in the coverage sum. The trial did not instrument individual
accumulator cells. Diagonal strokes also change the set of painted pixels,
so a one-byte tolerance cannot reconcile these renderers.

Run from the Moxi root with the pinned Canvas dependency available.

```sh
mojo run -O1 -D ASSERT=all -I src experiments/ink_collab/coverage.mojo
```

Observed on macOS arm64 with Mojo 1.1.0 and Canvas 0.42.0. The test covers
these CPU paths only. Cross-architecture determinism, GPU output, transforms,
wider brushes and long replay histories remain unverified.
