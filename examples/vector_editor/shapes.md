`moxi_vector.shapes` creates normal closed `BezierPath` author geometry from a
single bounding drag. It needs no Studio, device, primitive record or new recovery
format. Preview is a fresh path; cancel discards it; commit uses the existing
curve append, SVG cursor and author-frame codec. Color, fill/stroke choice and
stroke width remain ordinary mark properties.

```mojo
from moxi_vector.shapes import ShapeKind, shape_path, shape_drag_bounds

shape_drag_bounds(x0: Float64, y0: Float64, x1: Float64, y1: Float64,
                  constrained: Bool = False) raises -> InkBounds

shape_path(kind: ShapeKind, x0: Float64, y0: Float64,
           x1: Float64, y1: Float64, constrained: Bool = False,
           corner_radius: Float64 = 0, ellipse_segments: Int = 8,
           star_points: Int = 5, inner_ratio: Float64 = 0.5,
           polygon_sides: Int = 6, spoke_twist: Float64 = 0,
           roundness: Float64 = 0) raises -> BezierPath
```

Kinds are `RECTANGLE`, `ROUNDED_RECTANGLE`, `ELLIPSE`, `STAR`, `POLYGON`. Coordinates must be
finite within +/-1e12, including the resulting Bézier handles. A rounded
shape can place a handle outside its drag rectangle. If it crosses the
coordinate limit the entire drag fails, preserving the requested curvature
on every successful drag. Inverted drags normalize. Aspect constraint expands the
shorter dimension, keeping the first point fixed; a zero delta chooses the
positive direction. Zero area returns an empty path. The host should impose its
own screen-space minimum drag before committing. Options reject before any
result is published, including on empty drags.

Rounded radius is explicit in world units and clamps to half the shorter side;
zero gives a rectangle. `ellipse_segments` is 4..64, a multiple of four, and is
the total circular subdivision shared across four rounded corners. Polygons use 3..64 sides on the bounding ellipse, starting at the top. Stars have
3..64 tips and alternating outer/inner radial nodes, starting at the top;
`inner_ratio` is (0,1]. A square drag with zero twist gives a regular star. The drag rectangle
bounds its outer ellipse; the star's tight bounds may be smaller. Creation has
at most 128 knots. The resulting path retains normal future node capacity;
splitting even a 128-knot star and undoing the split is verified.

For stars, `spoke_twist` moves just the inner nodes by a fraction of the
half-angle between tips, from −0.9 to 0.9. Positive values move clockwise
on screen. Each valley stays between the same pair of tips.

For stars and polygons, `roundness` ranges from 0 (lines) to 1 (full
ellipse tangents). Each knot stays in place. On each side, scale its
ellipse tangent by `roundness * 4/3 * tan(angle/4)` using that edge’s
angular span in radians. The two spans differ on a twisted star. At full
roundness a polygon approximates its circumscribed ellipse with one cubic
per side. Three sides give the largest radial error, about 0.15% of the
larger radius. For dimensional work use Ellipse instead.

Use baked cubics rather than sampled straight author geometry. On a 200x100
oval, independent implicit-ellipse checks and the tangent-matched arc error
formula give these normalized radial deviations. World distance is bounded by
the larger radius times this deviation, plus Float64 roundoff.

| Cubics | Radial deviation | Author frame bytes |
| ---: | ---: | ---: |
| 4 | 2.72530003e-4 | 228 |
| 8 | 4.24552866e-6 | 424 |
| 16 | 6.63240400e-8 | 816 |
| 32 | 1.03630127e-9 | 1600 |
| 64 | 1.61923808e-11 | 3168 |

Eight cubics are the default: at radius 100 the bound is 0.000425 world units.
For more demanding radius/zoom combinations choose 16 or more explicitly.
These are polynomial approximations, so they are never exact rational conics.
The error polynomial for squared unit radius is a nonnegative constant times
`t²(1-t)²(2t-1)²`; its maxima occur at `(3 +/- sqrt(3))/6`. The checks compare
that result against de Casteljau evaluation and an implicit ellipse equation.
Rounded corners also pass an independent exact rounded-rectangle signed-distance
equation. This is not a formal bound on all possible Float64 roundoff; features
near coordinate precision and subnormal scales need host minimum-size policy.

A 1080-line polygon is needed to match the eight-cubic oval's radial error:
1080 nodes / 18392 frame bytes versus 8 / 424. Its chord error is
`1-cos(pi/1080) = 4.23079451e-6`. Keep flattening as the existing disposable
zoom-dependent renderer cache, not author geometry.

For the normal fixture: rectangle 4 knots / 100 frame bytes; rounded rectangle
12 / 492; oval 8 / 424; five-tip star 10 / 202. At 0.1px tolerance and zoom 8
their derived point counts are 5, 261, 257, 11. Manual Pen effort is a structural
baseline only, not a user timing study: 4, 12, 8, 10 anchors plus closure, and
16 active handles for the default rounded rectangle or oval, versus one drag.
Point/handle editing, exact frame restore, closing segment, uniform stroke width,
inverted/aspect drags, tiny/huge coordinates, invalid options and cancellation
are covered by `shapes_check.mojo`. Primitive parameters are intentionally not
retained: later editing uses Nodes rather than a radius/ellipse property panel.

Build and run with the existing toolchain:

```sh
export CONDA_PREFIX="$PWD/.pixi/envs/default"
export MODULAR_HOME="$CONDA_PREFIX/share/max"
export PATH="$CONDA_PREFIX/bin:$PATH"
mojo build -O3 -I src tests/vector_editor/shapes_check.mojo -o /tmp/moxi-shapes-check
/usr/bin/time -l /tmp/moxi-shapes-check
```

Independent render comparison uses actual SVG `rect`, `ellipse`, `polygon`
references and the existing `BezierSvgCursor` path export. Reproduce without
retaining generated fixtures:

```sh
python3 - <<'PY'
import pathlib, subprocess, tempfile
from PIL import Image, ImageChops
ink = '/Applications/Inkscape.app/Contents/MacOS/inkscape'
with tempfile.TemporaryDirectory(prefix='moxi-shapes-') as directory:
    root = pathlib.Path(directory)
    subprocess.run(['/tmp/moxi-shapes-check', '--emit', directory], check=True)
    for native in sorted(root.glob('*-native.svg')):
        path = native.with_name(native.name.replace('-native.svg', '-path.svg'))
        images = []
        for source in (native, path):
            png = source.with_suffix('.png')
            subprocess.run([ink, str(source), '--export-width=1024',
                            '--export-height=1024', f'--export-filename={png}'],
                           check=True, capture_output=True)
            with Image.open(png) as image:
                images.append(image.convert('RGBA'))
        changed = peak = total = 0
        for background in (0, 255):
            rgb = [Image.alpha_composite(Image.new('RGBA', im.size,
                   (background,)*3+(255,)), im).convert('RGB') for im in images]
            channels = ImageChops.difference(*rgb).split()
            delta = ImageChops.lighter(ImageChops.lighter(*channels[:2]), channels[2])
            hist = delta.histogram()
            changed = max(changed, sum(hist[1:]))
            peak = max(peak, max(i for i, count in enumerate(hist) if count))
            total = max(total, sum(i*count for i, count in enumerate(hist)))
        print(native.stem, changed, peak, total)
    print('scratch bytes', sum(p.stat().st_size for p in root.iterdir()))
PY
rm /tmp/moxi-shapes-check
```

The native SVG comparison measures both approximation and renderer differences;
pixel equality is not a claim of exact conics. Inkscape's native rounded-rect
conversion emits 0.554-radius corner handles, visibly different from the
more accurate tangent-matched circle construction. Native circles also differ
from general ellipses in the tested renderer. See the measured results below.
No iPad/UI, human effort timing, or exhaustive external SVG corpus was tested.

Observed on the local optimized macOS Mojo build, 2026-12-27: 54 native/path
pairs rendered at 1024x1024 (4x page scale), each with opaque fill, round stroke,
or translucent fill. Differences below are the worse result over white/black
composites; channel deltas use 0..255. They describe this Inkscape build, not a
cross-renderer guarantee.

| Reference / path | Changed pixels, fill / stroke | Maximum channel delta, fill / stroke |
| --- | ---: | ---: |
| Rectangle and 3/5/64-tip polygons | 0 / 0 | 0 / 0 |
| General and narrow ellipse / 8 cubics | 0 / 0 | 0 / 0 |
| General ellipse / 4 cubics | 2718 / 5536 | 40 / 42 |
| General ellipse / 16 cubics | 1034 / 2374 | 12 / 15 |
| General ellipse / 64 cubics | 1213 / 2754 | 15 / 17 |
| Circle / 4 cubics | 0 / 0 | 0 / 0 |
| Circle / 8 cubics | 2252 / 4437 | 35 / 37 |
| Rounded radius 35 / 8 cubics + lines | 1092 / 2208 | 46 / 50 |
| Clamped rounded radius 90 / 8 cubics + lines | 3110 / 6272 | 97 / 101 |

27/54 pairs were pixel-identical. Translucent cases followed the same geometry
pattern. More cubics improve the independent conic equation while sometimes
disagreeing more with the native primitive renderer; do not tune geometry to
that renderer's edge coverage. At radius 35 the rounded-corner distance errors
are 0.00953855 (four), 0.000148594 (eight), 0.00000232134 (sixteen).

10000 changing-endpoint preview constructions, including allocation/free, took
2.34ms rectangle, 6.41ms rounded rectangle, 7.37ms oval, 5.87ms star CPU in one
observed run. For 100 batches of 256 changing-endpoint oval previews:

| Cubics | Median batch us | p95 batch us |
| ---: | ---: | ---: |
| 4 | 60 | 61 |
| 8 | 90 | 91 |
| 16 | 145 | 316 |
| 64 | 398 | 877 |

Host scheduling varies; these are throughput measurements, not device latency
guarantees. Actual knot capacities for the four normal fixtures are
224/896/448/896 bytes. Worst creation capacity is 128x56 = 7168 bytes; the
largest doubling can briefly retain the prior 64-knot allocation too. Test
process peak RSS was 12.6MB. Raster tooling peak RSS was 141.7MB, separate from
the portable core; temporary SVG/PNG files peaked at 2894428 bytes and were
removed. The core has no filesystem operations or unbounded input-dependent
loops. Confidence is high in the verified shape/codec contracts, with remaining
uncertainty in platform rendering and interaction UX.

## Draw part of an ellipse

Choose **Brushes → Shape → Ellipse**. Use **Arc** for an open curve,
**Pie** for a wedge closed through the center or **Chord** for a straight
edge between the endpoints. **Full** returns to a complete ellipse.
Arc always draws a stroke. The other modes remember the fill toggle.

Start is measured clockwise from the top. Span is 1–359 degrees.
Tap **CW** or **CCW** to reverse the sweep without changing its origin.
The sliders snap within two degrees of each interior multiple of 45°.
Drag the box of the whole ellipse. Equal sides constrains it to a circle.

Ink builds at most eight cubic segments of 45° or less. On lift the
individual anchors and handles can be edited with Nodes. Changing the
sliders affects the next drawing. No shape parameters enter history.
The open arc, pie and reverse chord comparison with Inkscape uses SVG
arc commands as the reference. Small differences occur at the edges.

## Lettering as outlines

Choose **Brushes → Shape → Type**. Enter a short line and check the
preview. **Use outlines** prepares a stamp. Set the size in page units and
the gap in thousandths of an em. Choose **Left**, **Center** or **Right**
to place the start, middle or end of the line on the pointer. Drag the
baseline into position and lift. Use **Text** to change the next stamp
or **Shapes** to return to drawing geometric shapes.

Turn on **Kerning** in the text editor to adjust spacing for individual
pairs such as AV and To. It starts off. Compare the preview with it on
and off, then choose **Use outlines** to keep the setting. **Cancel**
restores both the previous text and its kerning. **Gap** still adds the
same amount between every two characters. Kerning also works on a path
and changes how much text fits on the guide.

Each placement is one filled path in the current color. You can move
nodes, apply gradients or break apart the contours. The lettering in the
drawing is no longer text. Neither reopening the SVG nor installing a
font makes the characters editable as text.

The built-in outlines come from STIX Two Math. A line can have 64
characters including spaces. Use printable ASCII, Latin-1, Latin
Extended-A and these extra symbols — en and em dashes, curly quotes,
ellipsis, bullet, trademark and euro. Use precomposed accents such as
é. A soft hyphen keeps its visible outline even when the letters on
either side form a pair. Ink uses the font’s built-in Latin spacing
without ligatures or script shaping. Missing letters and overlong lines
disable placement.

[The generator](../../scripts/lettering.py) checks the source font by
digest and produces the outline and spacing tables. Its [license](../../assets/math/OFL.txt)
travels with each host. Run the generator with `--check` to verify
the tables. [The rendering check](../../tests/vector_lettering.py)
compares an exported caption against the source font glyph by glyph.

### Follow a path

In **Edit**, tap one path and choose **Path → Type**. Enter the line,
then choose **Use outlines** to preview it along the guide. Closed paths
include the closing edge. Compound paths cannot serve as a guide.

**Left**, **Center** and **Right** align the line with the start, middle
or end in reading order. **Fit** chooses the largest whole size from 8 to
320 that fits the path at the current spacing. If even 8 is too large,
reduce **Gap**, shorten the line or use a longer guide.

* **Along a wave**, drag the blue ring or touch anywhere on the guide.
  The ring marks the midpoint of the line, including spaces. **At** moves
  it through the room left after the full line fits. At 0% the line starts
  at the first point. At 100% it ends at the last point.
* **Around a badge**, set **At** to 0% to center the line over the path's
  first point. Slide through that point in either direction by dragging
  along the outline. Here the percentage measures a full lap, so 100% and
  0% meet. Tap an alignment to return to a preset.

**Flip** reverses travel and turns the letters to the other side. **Lift**
moves the baseline by up to one em toward or away from the tops of the
letters. **Upright** keeps every letter horizontal, even after Flip, so
positive lift always moves up the page. Spacing follows distance along
the path. Steep sections can crowd upright letters, and a sharp turn can
leave a rotating letter without a direction. Inspect the preview before
choosing **Add**. The guide and new outlines are independent paths.
Undo removes only the new lettering.

The preview measures the guide once with a 0.005 page-unit flattening
tolerance and a 16,384-point limit. Each glyph turns around the midpoint
of its advance. Its curves stay rigid. The preview and saved path use the
same knots. No lookup table remains attached to the document.
