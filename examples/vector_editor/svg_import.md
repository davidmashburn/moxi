# Ordinary SVG import

This is a separate, conservative opening path for ordinary SVG. Existing Moxi
editable SVG continues to use its canonical decoder and corruption checks.
The ordinary adapter rejects Moxi metadata markers/namespaces and arbitrary
metadata payloads, including when a metadata id was changed.

The repository's existing `moxi/svg.mojo` serializes scenes. `drawing_svg.mojo`
and `svg_editable.mojo` intentionally validate their own editable formats.
Neither is a general ordinary-SVG decoder. The adapter reuses `BezierPath` and
its renderer/exporter rather than adding another geometry model or XML engine.

## Host interface

`native/ios/MoxiSVGImport.h` is a small C interface implemented using Foundation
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
  and inline styles. Group structure and editor labels are not retained as
  layers; paint order and resolved geometry/style are retained.
* M/L/H/V/C/S/Q/T/Z, absolute and relative, implicit repeated operands, compact
  signs/decimal syntax and scientific notation. Exactly one contour per path.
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
* A/a accepts only unrotated axis quarter arcs, or exact horizontal/vertical
  diameter arcs. This covers native circles, ellipses, rounded rects and the two
  moth highlights. General, rotated, same-endpoint, large-quarter and nearly
  diameter arcs reject. Zero-radius arcs become lines. Quarter residuals up to
  1e-10 relative accommodate decimal endpoint serialization, with a conservative
  center/angle displacement allowance; exact diameter equality remains strict
  because near-diameter center recovery is ill-conditioned.
  `SVG_IMPORT_ARC_MAX_ERROR = 0.001` bounds conic approximation in world units
  after the affine transform, including conservative numerical allowances.
  Four, eight, sixteen, thirty-two or sixty-four tangent-matched cubics per
  full ellipse are chosen using its maximum radius and the affine matrix's
  largest singular value. Reject when sixty-four pieces cannot meet the gate.
  This is an approximation to the mathematical conic, not a promise of native
  SVG raster identity. The closing conic duplicate is merged into one author
  knot; the construction cap must allow that one transient endpoint. Existing
  non-arc author knots retain their exact representation.
* One solid nonzero fill **or** one positive uniform round-cap/round-join stroke.
  Colors are #RGB/#RRGGBB, strict `rgb(r,g,b)` decimal byte integers, and the
  explicitly listed basic CSS names, orange and rebeccapurple. RGB components
  must have one to three digits and lie in 0…255; fractions, signs, percentages,
  modern space/slash notation and alpha color functions reject. Byte-representable
  paint/path opacity is retained in RGBA.
* Nested affine transforms: matrix, translate, scale, rotate with optional
  center, skewX/skewY. Fills accept bounded affine matrices. Strokes require a
  nondegenerate similarity transform; column-length/dot-product checks allow
  relative numerical tolerance 1e-12 for composed rotations. Controls are baked
  once with Float64 arithmetic. Existing line/cubic geometry is not fitted or
  sampled. Conics reuse the same `shape_path` ellipse controls as shape authoring.
* Empty defs, nonrendering title/desc, ordinary RDF metadata and Inkscape
  namedview metadata. Rendering effects and referenced defs remain unsupported.

Rejected: other arcs, compound paths/holes, other primitives, text, images,
use/symbol, links/resources, DTD/entities, non-UTF-8 declarations, processing
instructions, clipping/masks/filters, gradients/patterns, CSS stylesheets,
unsupported attributes/styles, hidden content, simultaneous fill and stroke,
evenodd fill, nontrivial group opacity, unsupported line caps/joins/dashes,
anisotropic stroke pens, nested SVG viewports and root transforms. No unsupported
rendered object is silently dropped. Unsupported ordinary files must stay
unopened; do not fall back to a partial document.

The installed Inkscape renders CSS4 #RGBA/#RRGGBBAA as black, so those color
spellings explicitly reject even though other SVG consumers may implement them.
For example, use `fill='#ff0033' fill-opacity='0.5333333333333333'` for alpha 136.
An opacity of 0.5 cannot be represented exactly by the current byte-alpha Studio
model and rejects. This restriction can widen when author style stores Float64
alpha. Stroke defaults in ordinary Inkscape SVG are often butt/miter and reject
until those styles work throughout the editor.

## Reproduction

Build Foundation-only checks and the portable decoder bridge with the existing
toolchain (no packages or Xcode app build):

```sh
clang -fobjc-arc -fmodules -Wall -Wextra -Werror native/ios/MoxiSVGImport.m tests/vector_svg_import.m -framework Foundation -o /tmp/moxi-svg-import-native-check
/usr/bin/time -l /tmp/moxi-svg-import-native-check
clang -fobjc-arc -fmodules -Wall -Wextra -Werror -c native/ios/MoxiSVGImport.m -o /tmp/moxi-svg-import.o
clang -fobjc-arc -fmodules -Wall -Wextra -Werror -DMOXI_SVG_IMPORT_NO_MAIN -c tests/vector_svg_import.m -o /tmp/moxi-svg-import-test.o
mojo build -O3 -I src -Xlinker /tmp/moxi-svg-import.o -Xlinker /tmp/moxi-svg-import-test.o -Xlinker -framework -Xlinker Foundation examples/vector_editor/svg_import_check.mojo -o /tmp/moxi-svg-import-check
/usr/bin/time -l /tmp/moxi-svg-import-check
python3 examples/vector_editor/svg_import_validate.py /tmp/moxi-svg-import-check --fixture examples/vector_editor/fixtures/moth.svg --fixture-paths 19
```

The Python check creates synthetic fixtures, optionally copies the local iPad
`moth.svg` fixture read-only, performs real installed Inkscape
open/save/resave, invokes the actual Foundation-plus-Mojo importer, checks cubic author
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

The synthetic and moth check makes 95 comparisons across 23 synthetic fixtures each undergo
source/save/resave import and an imported-cubic save/reopen check, plus the
three moth variants. All 23 imported-cubic save/reopen comparisons are pixel
identical. Original cubic/line/polygon/rect geometry remains exact. Two existing
translucent fixtures differ by at most 1/255 when composited over either white
or black, affecting 473 and 1,213 edge pixels. Transparent unpremultiplied RGB
is reported separately because near-zero alpha can amplify it.

Conics cannot be represented exactly with polynomial cubic paths. The 0.001
world-unit geometric policy does **not** promise pixel identity with Inkscape's
native-shape tessellation. Fixture-specific regression ceilings are explicit
in the validator. Observed changed pixels and maximum composited channel error
at 1024² are:

| Native source | Changed pixels | Maximum /255 |
|---|---:|---:|
| Design-plan translated rounded tile and curve | 479 | 25 |
| Unequal-radius skewed rounded rect | 967 | 50 |
| Circle | 2,480 | 43 |
| Ellipse | 0 | 0 |
| Affine translucent ellipse | 1,648 | 17 |
| Rounded rect with radii clamped to half sides | 3,110 | 111 |
| Round-stroked circle and ellipse | 5,903 | 38 |
| Rect, line/polyline, concave polygon | 0 | 0 |

Thus this widens safe editable geometry, with a small explicit conic error,
but it does not satisfy a requirement for native-shape raster identity. The
largest edge differences come from differing conic approximations, not loss of
color or paint order. Temporary raster/SVG scratch peaks at 2,429,261 bytes and
is removed automatically. Python/Inkscape process memory is separate from the
native/portable measurements above.

The app routes supported ordinary files through this adapter when opening a
drawing. The automated comparisons cover synthetic files and the moth exported
from the iPad simulator. They exclude arbitrary external files and physical iOS
devices. Additional serialization forms can still fail to import. Layer
grouping, original quadratic syntax, relative command spelling, transform nodes
and Inkscape node-type labels are not preserved as separate author constructs;
equivalent editable cubic control geometry is retained.
