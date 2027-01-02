# Ordinary SVG import

This is a separate, conservative opening path for ordinary SVG. Existing Moxi
editable SVG continues to use its canonical decoder and corruption checks.
The ordinary adapter rejects Moxi metadata markers/namespaces and arbitrary
metadata payloads, including when a metadata id was changed.

The repository's existing `moxi/svg.mojo` serializes scenes. `drawing_svg.mojo`
and `svg_editable.mojo` intentionally validate their own editable formats.
Ink opens ordinary files with `moxi_vector.svg_document.read_artwork`. The
reader accepts short reads through the same byte source as editable SVG. It
uses an 8 KiB buffer, open scopes, the current element, local definitions,
an ID index and a private drawing. The host may separately buffer a file. A failed final element
or trailing garbage discards the entire stage. Only a verified stage goes
through the normal drawing-copy journal writer. A damaged editable file never
retries as ordinary art.

The shared limits are 32 MiB of input, 4 MiB of path or point text, 32 levels,
200,000 elements, 100,000 marks, 4,096 knots per path and 524,288 knots total.
Use at most 64 attributes per element, 128 bytes per qualified name, 64 active
namespace declarations, 4 KiB per other non-image attribute and 64 KiB per skipped
comment or text node. Names use the ASCII subset. Require the SVG namespace
and UTF-8. Ink accepts pages from 1 to 100,000 CSS pixels on each axis and
rounds page dimensions to Float32 for the journal.

## Embedded PNG and JPEG images

`read_artwork` imports each supported `image` into a separate pixel layer at
its position in paint order. When an image comes first, Ink keeps a blank
vector layer beneath it for drawing and recovery. `read_ordinary` remains vector-only. Both use
the same 32 MiB input cap. The exception to the 4 KiB attribute cap applies
only to the embedded image reference. Use one `href` or XLink `href` with
the exact prefix `data:image/png;base64,` or `data:image/jpeg;base64,`.
The reader streams standard padded Base64 with optional XML whitespace
directly into the declared decoder. A mismatched signature, damaged data
or bytes after the image end cause the entire import to fail.

The same [format and color restrictions](README.md#open-or-place-a-png-or-jpeg)
apply as when opening a standalone image. Ink applies [Exif orientation](https://www.w3.org/TR/css-images-3/#the-image-orientation)
to baseline and progressive JPEGs before calculating the aspect ratio.
Progressive coefficients must also fit in the remaining decode budget.
Plain SVG export writes the visible image as PNG, avoiding another lossy
JPEG encoding.

Set both `width` and `height` on the [image](https://www.w3.org/TR/SVG2/embedded.html#ImageElement).
Ink centers it at the largest size that fits while keeping its proportions.
Use [`preserveAspectRatio`](https://www.w3.org/TR/SVG2/coords.html#PreserveAspectRatioAttribute)
with any of the nine alignments and optional `meet`, or use `none` to stretch
to fill both dimensions. Ink then applies the combined image and group
transform. Only positive, axis-aligned scaling and translation are supported.
The resulting origin and dimensions must fall within 1e-9 of whole pixels.
For example, a 2 × 1 PNG in a 100 × 100 box starts 25 units below its top.
A group scale of 2 produces a 200 × 100 layer with a 50-pixel top gap.

Ink keeps the decoded pixels when the final dimensions match. Otherwise it
resamples once with **Smooth**, using area averages to shrink and bilinear
interpolation to enlarge. The layer keeps pixels only, without the source file.
The shared 64 MiB decode budget counts the source, plus a destination if
resized. Round each dimension up to a multiple of 64 at four bytes per pixel,
including transparent areas. When one axis grows and the other shrinks, the
charge is at least the area of the wider width times the taller height at
the same byte rate. Callers can lower this cap with `max_decoded_bytes`.

An image can have
whole-percent opacity from 1 to 100 or occupy a group with its own opacity
and blend mode. A clipped image or an isolated group containing several
objects cannot be represented and fails the import. Images in definitions,
references to groups with images, CSS on images and external resources are
unsupported. A plain export with several fragments can reopen as several
pixel layers and can exceed import limits, including the 64-layer maximum.

## Legacy reader fixture

The hosted app ABI no longer provides `moxi_host_svg_parse` or
`DocumentTransfer.parse_svg`. Use `DocumentTransfer.read` to supply bytes to
the portable reader. Ink uses this path on Apple, Android and web. The
standalone Foundation reader below is retained for regression tests.

`native/tests/MoxiSVGImport.h` is a small C interface implemented using Foundation
and NSXMLParser. It requires no device UI or filesystem access. Invoke it on a
worker with an immutable, bounded UTF-8 byte buffer:

```c
MoxiSVGImportLimits limits = moxi_svg_import_limits();
int ok = moxi_svg_import(bytes, length, &limits, context,
                         begin_page, append_path, error, sizeof(error));
```

`begin_page(void *, double width, double height)` and
`append_path(void *, const MoxiSVGImportPath *)` return 1 to continue or 0 to
abort. The path record carries borrowed UTF-8 `data`/`length`, RRGGBBAA `color`,
`filled`, `width`, and affine `a,b,c,d,e,f`. Width is already scaled for strokes
and is 1 for fills. The borrowed bytes last only through the callback.

Each callback must append to a **new staged document**, catch Mojo errors and
return 0 on failure. A later unsupported element can invalidate earlier
callbacks. Publish only when the outer function returns 1 and application
limits/revision checks still pass. A cancel flag can be checked in callbacks;
there is no incremental XML resume or cancellation inside a single giant path.
The helper never mutates the current Studio. It is reentrant across independent
contexts; the test-only record bridge is deliberately single-threaded.

Call the portable decoder from the append callback:

```mojo
var path = import_svg_path(text, SvgImportTransform(a,b,c,d,e,f),
                           filled=filled, max_knots=MAX_PATH_KNOTS)
# Check aggregate mark/knot/sample/byte budgets before staged append_curve.
```

`import_svg_path(data:String, transform=SvgImportTransform.identity(),
filled=False, max_knots=65536, max_bytes=4MiB) raises -> BezierPath` returns new
author geometry without changing its input. `SvgImportTransform.stroke_scale()`
is also available for portable callers; the native callback already applies
that factor to stroke width, so do not scale its width again.

The host needs to bound aggregate staging memory. Native defaults bound source
to 32 MiB, one d attribute to 4 MiB, paths to 100,000, XML nodes to 200,000 and
depth to 32. Limits may be reduced, never increased past those hard caps.
Portable decoding caps knots at 65,536 per path; the actual Studio currently
uses 4,096, so pass its `MAX_PATH_KNOTS`. Resource failure rejects the whole
stage. The host supplies bounded file reads; this adapter accepts memory bytes.

## Accepted subset

* One root SVG with explicit positive width/height, unitless/px/mm/cm/in/pt/pc
  lengths, and optional viewBox. A viewBox-only root uses its positive bounded
  width/height as the natural pixel page; specifying just one dimension rejects.
  Default xMidYMid meet or `none` aspect mapping is baked into geometry. Page
  dimensions are CSS pixels at 96 dpi, at most one million pixels per dimension.
* Ordered path, rect, circle, ellipse, line, polyline and polygon elements and
  groups, inheriting supported presentation attributes
  and inline styles. Groups marked as layers in the Inkscape namespace
  start numbered layers, even when empty. Free artwork between layer groups
  forms consecutive runs in paint order. Import selects the topmost layer.
  Groups with opacity from 1% through 100% in whole percentage steps
  (written as numbers from 0.01 through 1) composite once as a layer.
  An inline `mix-blend-mode` on a group makes it a layer too. Ink
  accepts normal and the fifteen standard blend modes through luminosity.
  Nested labels flatten inside a translucent group. At most 64 layers
  including free runs and empty layers can be imported.
* A group or shape can use a previously defined local clipPath in user
  space. The definition contains one closed path, rect, ellipse, circle
  or polygon. Each use gets its own releasable layer boundary. Clip
  winding follows clip-rule independently of fill-rule. The transform
  combines the target, clipPath and silhouette matrices in that order.
  Inkscape 1.4.4 ignores a transform directly on clipPath in our fixture.
  Ink matches Chrome and WebKit here. For agreement across all three,
  put that transform on the child shape. Each of at most 64 definitions
  allows 64 KiB of path data, 1,024 knots and an ID up to 128 ASCII letters,
  digits, hyphens, periods or underscores.
* M/L/H/V/C/S/Q/T/Z, absolute and relative, implicit repeated operands, compact
  signs/decimal syntax and scientific notation. One open contour or
  multiple explicitly closed contours per path. Each loop has its own start.
  Nonzero winding supports holes and disconnected islands. All loops together
  share the path limits.
  Quadratics become equivalent cubic handles; closure remains distinct from a
  final line. At least two author anchors are required. Fill geometry must pass
  `bezier_fill_valid`, including closed two-anchor cubic loops.
* Native primitives become those same editable paths. Geometry lengths accept
  user units or `px`, with SVG defaults for positions and endpoint coordinates.
  Positive rect sizes/radii are required; missing rounded radius inherits the
  other radius, and radii clamp independently to half the side. Unequal rounded
  radii work. Zero radius produces a square corner. Lines require distinct
  endpoints; polygon/polyline need at least two point pairs and fills must pass
  the ordinary fill validity check. Unsupported or invisible degenerate
  primitives reject the entire stage rather than being silently dropped.
* A/a accepts arbitrary axis rotations, both sweeps and both arc sizes,
  including relative and repeated parameter sets. Resolve the center in
  unit-circle coordinates before applying the affine map. Expand undersized
  radii together, take absolute radii, skip a coincident endpoint and turn
  zero-radius arcs into lines. Keep the authored endpoint. Axis quarter
  arcs and exact diameters use a cardinal fast path. General arcs reject
  rotations beyond a million degrees, radii below 1e-12, normalized half
  chords below 1e-14 and numerically unreliable center recovery.
  `SVG_IMPORT_ARC_MAX_ERROR = 0.001` bounds conic approximation in world units
  after the affine transform, including conservative numerical allowances.
  Four, eight, sixteen, thirty-two or sixty-four tangent-matched cubics per
  full ellipse are chosen using its maximum radius and the affine matrix's
  largest singular value. Reject when sixty-four pieces cannot meet the gate.
  This is an approximation to the mathematical conic, not a promise of native
  SVG raster identity. The closing conic duplicate is merged into one author
  knot; the construction cap must allow that one transient endpoint. Existing
  non-arc author knots retain their exact representation.
* A solid fill with inherited or explicit nonzero or even-odd winding, a positive uniform round-cap/round-join stroke, or
  both paints on one closed path. The outline must have positive alpha.
  Dual paint accepts independent fill and stroke opacity with object opacity
  1. Other object opacity would require compositing the two paints as a group.
  Colors are #RGB/#RRGGBB, strict `rgb(r,g,b)` decimal byte integers, and
  all 148 [opaque CSS names](https://www.w3.org/TR/css-color-4/#named-colors).
  Names are case insensitive in fills, strokes and gradient stops. Ink exports
  their RGB values. `transparent` remains unsupported. RGB components
  must have one to three digits and lie in 0…255; fractions, signs, percentages,
  modern space/slash notation and alpha color functions reject. Byte-representable
  paint/path opacity is retained in RGBA.
* Use `currentColor` for a fill or stroke to take the shape’s `color`
  (black by default). Ink resolves the color when importing each shape,
  including each instance of a local `use`. Gradient stops still need their
  own colors. Following [CSS Color](https://www.w3.org/TR/css-color-4/#resolving-other-colors),
  a child with its own `color` uses that value for an inherited `currentColor`.
  Inkscape 1.4.4 can keep the parent’s color instead. Set `fill="currentColor"`
  or `stroke="currentColor"` directly on the child to match both.
* SVG defaults to butt ends, miter joins and a limit of four. Ink keeps a
  native centerline for round strokes and when a different cap or join has
  no effect on a closed or single-segment stroke, respectively. Otherwise
  it expands the stroke to a filled editable path. A painted shape then
  becomes two adjacent objects, fill followed by border, in the same layer.
  Moving either independently can separate the two. A closed border has
  opposite-winding loops. Caps, joins and unitless miter limits from 1 to
  1,000,000 inherit through groups and local instances. Expansion accepts
  one simple path of up to 256 knots, scaled width 0.001 through 256 and
  at most 512 edges per closed rail or open silhouette. Collapsed holes,
  self-contact, sharp inner joins requiring curved trimming and uncertain
  topology reject. Refinement compares up to 1,048,576 pairs per shape and
  4,194,304 across the document.
* Use one to eight nonnegative dash and gap lengths with an optional
  signed offset. The pattern and offset inherit independently. An odd
  list repeats twice before the next cycle. For example, `12 6 3` means
  `12 6 3 12 6 3`. A zero dash makes a round or square dot, invisible
  with a flat cap. At a corner both sides must agree on a square dot’s
  orientation. A zero gap connects adjacent dashes. If all gaps vanish,
  the stroke is solid. Positive scaled lengths for dashed strokes must
  lie between 0.001 and 1,000,000. A dashed border and its closed fill
  become separate objects under the same opacity rules as a solid border.
  Runs use the selected cap, join and miter limit.
  Units and similarity transforms scale spacing with width. Ink expands
  visible runs into one editable filled outline. Use Break apart for
  individual dashes. A single run covering an entire closed loop, an empty
  pattern result, more than 256 runs, width above 256, percentage lengths,
  or more than 262,144 measured samples across the file reject the import.
  The 4,096 per-path and 524,288 total knot limits apply to the expansion.
* Nested affine transforms: matrix, translate, scale, rotate with optional
  center, skewX/skewY. Fills accept bounded affine matrices. Strokes require a
  nondegenerate similarity transform; column-length/dot-product checks allow
  relative numerical tolerance 1e-12 for composed rotations. Controls are baked
  once with Float64 arithmetic. Existing line/cubic geometry is not fitted or
  sampled. Conics reuse the same `shape_path` ellipse controls as shape authoring.
* A closed shape can reference a preceding linear or radial gradient in
  `defs` via `fill="url(#name)"` or an inline style. Inline declarations win.
  A group can pass its fill to children. A local `href` or XLink reference
  may reuse an earlier pair of stops, or alias an entire earlier definition
  of the same kind. Referenced stops cannot be overridden. Partial geometry
  inheritance, forward links and external references reject the document.
  Use unique IDs (including any on stops). With `userSpaceOnUse` give
  explicit x1/y1/x2/y2 or cx/cy/r. The default `objectBoundingBox` accepts
  unitless fractions and percentages. Linear defaults to left to right.
  Radial defaults to the middle with a 50% radius. Both accept an optional
  nonsingular `gradientTransform`. Fit to the unstroked path's local extrema
  before applying the shape transform. For conics this uses the cubic
  approximation. A transformed relative fill needs one extra local path
  during import. Each use becomes an independent editable gradient.
  Radial fills are concentric and extend the rim color outside the ellipse.
  Use two to six colors starting at 0 and ending at 1 (or 0% and 100%).
  Interior offsets must increase and leave at least 0.000001 between adjacent
  colors. Coincident stops are unsupported. Stop attributes and inline styles
  may set `stop-color` and `stop-opacity` (a fraction from zero through one).
  Defaults are black and fully opaque. Ink rounds opacity to a byte and
  retains the RGB even at zero opacity. Fill opacity scales the entire ramp.
  References outside this subset fail.
* A local `use` can reference an earlier shape or group in `defs` or on the page by
  `href="#tile"` or a namespaced XLink href. Each placement becomes independent
  artwork. The shape keeps its own attributes and inherits paint from the use
  element. The original parent’s transform and paint stay behind. Ink applies
  x and y before the use transform. Percentages and viewport sizing on use
  are unsupported. Keep IDs to 1–128 ASCII letters, digits, dots, dashes or
  underscores. A group can contain nested groups and shapes. When two
  targets share descendants, Ink stores each descendant once. A group
  containing another use or defs cannot serve as a target. Expanded nodes
  have a separate 200,000-node limit. Ink caches up to 8,192 nodes with a 4 MiB budget for
  attributes and bookkeeping and charges up to 32 MiB of repeated work.
  IDs outside that cache still import normally as shapes. References to
  uncached targets fail the import.
* Empty defs, nonrendering title/desc, ordinary RDF metadata and Inkscape
  namedview metadata.

Rejected: arcs outside the precision budget, mixed open and closed subpaths, other primitives, text, unsupported image content,
forward or chained use, symbols, external links/resources, DTD/entities, non-UTF-8 declarations, processing
instructions, nested clips or compositing, multi-shape clips, object-box clips,
masks/filters, other gradients and patterns, CSS stylesheets,
unsupported attributes/styles, hidden content, dual paint on open paths,
nested group opacity, fractional layer percentages, unsupported line caps, joins or longer dash arrays,
anisotropic stroke pens, nested SVG viewports and root transforms. No unsupported
rendered object is silently dropped. Unsupported ordinary files must stay
unopened; do not fall back to a partial document.

The installed Inkscape renders CSS4 #RGBA/#RRGGBBAA as black, so those color
spellings explicitly reject even though other SVG consumers may implement them.
For example, use `fill='#ff0033' fill-opacity='0.5333333333333333'` for alpha 136.
Ink’s **Open artwork** and the conversion driver use `PaintAlpha.NEAREST` for numeric
paint opacity in 0…1. For example, .5 becomes 128/255. A single paint with
.5 fill opacity and .7 object opacity becomes 89/255 after multiplying once.
For gradients, this strength scales the separately stored stop alpha. Interior
values that would round to 0 or 255 reject, subject to the existing numerical
tolerance of 1e-10 byte units. Percentages still reject. This choice leaves
group isolation and layer opacity rules unchanged. Plain SVG writes back the
stored fraction, so re-import preserves it. Callers of `read_ordinary` default
to `PaintAlpha.EXACT` and still reject .5. Editable SVG has a separate reader.

## Reproduction

Run the shared reader contracts from the repository root. The optional
conversion check uses Pillow and a local Inkscape installation.

```sh
mojo build -D ASSERT=all -I src examples/vector_editor/ordinary_check.mojo -o /tmp/moxi-ordinary
/tmp/moxi-ordinary
/usr/bin/time -l /tmp/moxi-ordinary --many
python3 examples/vector_editor/svg_import_validate.py /tmp/moxi-ordinary --fixture examples/vector_editor/fixtures/moth.svg --fixture-paths 19
```

One local desktop run imported 100,000 three-knot paths (3,100,068 bytes)
in 553 ms. Peak resident memory for the process was 66 MB, including the
separate 100,001-object rejection attempt and in-memory test inputs. This
excludes journal publication and rendering. The portable conversion passed
119 source and Inkscape save comparisons with the moth and three with the
marigold. The marigold matched exactly. The resaved moth differed on 47
pixels out of 1,048,576 around two arc highlights.

The legacy bridge can be checked separately on macOS.

```sh
clang -fobjc-arc -fmodules -Wall -Wextra -Werror native/tests/MoxiSVGImport.m tests/vector_svg_import.m -framework Foundation -o /tmp/moxi-svg-import-native-check
/usr/bin/time -l /tmp/moxi-svg-import-native-check
clang -fobjc-arc -fmodules -Wall -Wextra -Werror -c native/tests/MoxiSVGImport.m -o /tmp/moxi-svg-import.o
clang -fobjc-arc -fmodules -Wall -Wextra -Werror -DMOXI_SVG_IMPORT_NO_MAIN -c tests/vector_svg_import.m -o /tmp/moxi-svg-import-test.o
mojo build -O3 -I src -Xlinker /tmp/moxi-svg-import.o -Xlinker /tmp/moxi-svg-import-test.o -Xlinker -framework -Xlinker Foundation tests/vector_editor/svg_import_check.mojo -o /tmp/moxi-svg-import-check
/usr/bin/time -l /tmp/moxi-svg-import-check
python3 examples/vector_editor/svg_import_validate.py /tmp/moxi-svg-import-check --fixture examples/vector_editor/fixtures/moth.svg --fixture-paths 19
```

The Python check creates synthetic fixtures, optionally copies the local iPad
`moth.svg` fixture read-only, performs real installed Inkscape
open/save/resave, invokes the selected conversion binary, checks cubic author
commands remain editable, and compares same-scale 1024² renders. It removes its
temporary directory automatically. Native tests cover parser limits, malformed
XML, truncation, UTF-8, effects/resources, metadata and callback failures. Portable
tests cover command equivalence, exact controls, limits, invalid grammar,
independent implicit-ellipse error checks, reversed/affine arcs, precision
fallback, exact Bezier frame restore and later node-handle edits.
The exact translated rounded-tile/curve fixture from the design plan is included,
alongside unequal radii, reflected/skewed fill groups, inherited styles,
translucency, stroked conics, lines and concave polygons. Each imported synthetic
result is also saved by Inkscape and reopened through the ordinary importer;
that compares against the first imported result to detect accumulated loss.

Optimized measurements on this machine: 65,536 line knots from 513,178 path
bytes decoded in 30–44 ms CPU; 10,000 four-knot dots decoded in 40–60 ms, with
20.2 MB peak portable process RSS. Native XML/style parsing and normalization
of 100,000 paths from 11.8 MB took 1.39–1.85 s CPU; 100,000 rounded rects from
5.1 MB took 1.66–2.50 s. The combined native stress process peaked at 118.1 MB
RSS. Those callbacks count paths without storing author geometry or render
caches. Per-element autorelease pools bound temporary normalization lifetimes;
host staging still needs its own aggregate budget. Run the native check with
`--large` to reproduce this stress size. These are individual runs under
changing host load, not controlled speedup estimates. AddressSanitizer also
passes the native rejection/primitive suite; it is not the source of RSS figures.

The retained iPad moth fixture imports as **19** editable paths on an 834×1042
page. Its 17 nonarc paths retain exact source Float64 values, colors, widths
and paint order. Each of the two native circular highlights becomes four
editable cubics: measured radial error is 0.000817586 world units, below the
explicit 0.001 policy. Original, real Inkscape save, and resave copies all
import. Their 1024² renders differ on 47 highlight-edge pixels by at most
16/255; all pixels outside the two highlight bounds match exactly.

The marigold fixture adds three separate comparisons. Its original export and two successive Inkscape saves each reimported with 43 paths and reproduced the 1024 × 1024 reference exactly.

The synthetic and moth check makes 163 comparisons. The 40 synthetic fixtures each undergo
source/save/resave import and an imported-cubic save/reopen check, plus the
three moth variants. The new solid clone examples are pixel-identical. The repeated gradient differs by at most 1/255 after compositing and its save/reopen check is pixel-identical. Original cubic/line/polygon/rect geometry remains exact. Two existing
translucent fixtures differ by at most 1/255 when composited over either white
or black, affecting 473 and 1,213 edge pixels. Transparent unpremultiplied RGB
is reported separately because near-zero alpha can amplify it.

Re-expressing gradients as absolute coordinates can shift rounded colors
by one channel level. At 1024² this affected 66,034 pixels in the object-box
linear example, 1,170 for the radial box and 11,899 for the shared template.

Conics cannot be represented exactly with polynomial cubic paths. The 0.001
world-unit geometric policy does **not** promise pixel identity with Inkscape's
native-shape tessellation. Fixture-specific regression ceilings are explicit
in the validator. Observed changed pixels and maximum composited channel error
at 1024² are:

| Native source | Changed pixels | Maximum /255 |
|---|---:|---:|
| Rotated SVG arc | 718 | 19 |
| Large sweep | 993 | 26 |
| Corrected radii | 1,065 | 23 |
| Design-plan translated rounded tile and curve | 479 | 25 |
| Unequal-radius skewed rounded rect | 967 | 50 |
| Circle | 2,480 | 43 |
| Ellipse | 0 | 0 |
| Affine translucent ellipse | 1,648 | 17 |
| Rounded rect with radii clamped to half sides | 3,110 | 111 |
| Translated, scaled dashes with negative offset | 636 | 20 |
| Dashed cubic arch | 2,417 | 19 |
| Clipped dotted frame | 1,589 | 13 |
| Round-stroked circle and ellipse | 5,903 | 38 |
| Rect, line/polyline, concave polygon | 0 | 0 |

Thus this widens safe editable geometry, with a small explicit conic error,
but it does not satisfy a requirement for native-shape raster identity. The
largest edge differences come from differing conic approximations, not loss of
color or paint order. Temporary raster/SVG scratch peaks at 4,136,659 bytes and
is removed automatically. Python/Inkscape process memory is separate from the
native/portable measurements above.

The automated comparisons cover synthetic files and the moth exported
from the iPad simulator. They exclude arbitrary external files and physical iOS
devices. Additional serialization forms can still fail to import. Layer names, arbitrary group
hierarchy, original quadratic syntax, relative command spelling, transform nodes
and Inkscape node-type labels are not preserved as separate author constructs;
equivalent editable cubic control geometry is retained.
