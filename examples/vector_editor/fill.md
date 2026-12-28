# Closed freehand fills

`moxi_vector.fill` supplies allocation-free geometry helpers for an implicitly
closed `List[InkVertex]`. The original point order is retained, width is ignored,
and interiors use **nonzero winding**, matching the native host. A bowtie is
valid even though its signed area is zero. No contour reorientation, flattening,
triangulation, sample reduction, or author-point copy occurs.

```mojo
fill_valid(points) -> Bool
fill_bounds(points, offset_x=0, offset_y=0) -> InkBounds
fill_contains(points, x, y, offset_x=0, offset_y=0) -> Bool
fill_sweep_hit(points, x0, y0, x1, y1, radius, offset_x=0, offset_y=0) -> Bool
fill_nearest_node(points, x, y, radius, offset_x=0, offset_y=0) -> Int
fill_lasso_hit(points, lasso_points, offset_x=0, offset_y=0) -> Bool
```

All coordinates/radii/offsets are Float64; paths borrow `List[InkVertex]`.
Queries are world-space. Translation is subtracted from queries and lasso
vertices without allocating transformed author geometry. The second path to
`fill_lasso_hit` is a world-space **even-odd** lasso; crossings or containment in
either direction select. It accepts the existing Lasso's retained point list,
without importing Lasso/Studio and introducing an import cycle. Its cap is 2048
vertices, matching Lasso. The fill cap is 1,048,576 vertices. Public world-space
queries, offsets and nonnegative radii also use the +/-1e12 domain; keep placed
geometry inside the document query domain.

Every public query validates the complete source before an early hit, rejecting
nonfinite/out-of-domain x/y (absolute value above 1e12) and oversized paths.
`fill_valid` requires at least three points and a noncollinear triple. It rejects
three collinear points, but cannot promise a nonempty painted interior: opposing
retraces may cancel completely. Bounds and nearest-node queries support finite
degenerate paths for editing. Invalid or empty bounds return `InkBounds.empty()`;
reject invalid author geometry at commit instead of indexing these bounds.
Widths have no fill semantics, including malformed width values; validate the
whole model separately when decoding documents.

Boundary contact deliberately includes every traced edge, even where repeated
traces cancel the adjacent filled interior. This matches the existing Lasso's
touch convention and permits selecting/editing a fully cancelling outline. It
is not the strict boundary of a Boolean-normalized filled region. Nearest-node
returns the earliest original index on ties and -1 outside the radius; repeated
closing nodes are retained. The implicit last-to-first edge participates in
winding, eraser capsules and lasso overlap, including a zero-radius eraser.

These helpers are synchronous, O(points) with constant scratch, except lasso
which is O(fill points × lasso points) in the worst case. Apply the existing
bounds/visibility broadphase and per-mark scheduling. The only larger local
scratch is a 32-element Float64 expansion for ambiguous orientation predicates
(256 bytes per predicate call; no recursion). There is no retained cache.

SVG integration should emit one ordinary closed `M/L/.../Z` path, preserve
point order, set `fill-rule="nonzero"`, use the mark's exact RGBA and paint order,
and apply its placement translation. The parent integrates this into the
existing bounded streaming writer; this module does not provide another writer.

## Reproduce

Use the existing Mojo environment, with its `bin` directory on PATH and both
CONDA_PREFIX and MODULAR_HOME set as in the project examples:

```sh
mojo build -O3 -I src examples/vector_editor/fill_check.mojo -o /tmp/moxi-fill-check
/usr/bin/time -l /tmp/moxi-fill-check
```

The five sampled interior fixtures in `fill_check.mojo` were independently
checked with the native CoreGraphics path implementation, without opening UI.
This Python command reproduces their nonzero/even-odd counts and digests;
queries avoid exact boundaries so raster antialiasing and boundary conventions
do not affect the comparison:

```python
import ctypes as c
D, P = c.c_double, c.c_void_p
class Point(c.Structure):
    _fields_ = [("x", D), ("y", D)]
g = c.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
g.CGPathCreateMutable.restype = P
g.CGPathMoveToPoint.argtypes = [P, P, D, D]
g.CGPathAddLineToPoint.argtypes = [P, P, D, D]
g.CGPathCloseSubpath.argtypes = [P]
g.CGPathContainsPoint.argtypes = [P, P, Point, c.c_bool]
g.CGPathContainsPoint.restype = c.c_bool
g.CGPathRelease.argtypes = [P]
fixtures = [
 [(0,0),(10,0),(10,3),(3,3),(3,10),(0,10)],
 [(0,0),(10,10),(0,10),(10,0)],
 [(0,0),(10,0),(10,10),(0,10),(0,0),(10,0),(10,10),(0,10)],
 [(0,0),(10,0),(10,10),(0,10),(0,0),(0,10),(10,10),(10,0)],
 [(0,0),(10,0),(10,10),(0,10),(0,0),(3,3),(3,7),(7,7),(7,3),(3,3),(0,0)],
]
for vertices in fixtures:
    path = g.CGPathCreateMutable()
    g.CGPathMoveToPoint(path, None, *vertices[0])
    for xy in vertices[1:]:
        g.CGPathAddLineToPoint(path, None, *xy)
    g.CGPathCloseSubpath(path)
    for even_odd in (False, True):
        count = digest = 0
        for iy in range(-8, 49):
            for ix in range(-8, 49):
                hit = int(g.CGPathContainsPoint(path, None,
                    Point(ix/4+0.03125, iy/4+0.078125), even_odd))
                count += hit
                digest = (digest*131+hit) % 1000000007
        print(len(vertices), even_odd, count, digest)
    g.CGPathRelease(path)
```

The long-path reference additionally builds regular circles and twice-traced
circles at 3/100/1,000/10,000/100,000 vertices using the `long_path` formula. Sample
`(ix*23+0.03125, iy*23+0.078125)` for ix/iy=-5..5. CoreGraphics nonzero counts and
digests are 27/383426671 for both 3-point paths and 61/503748427 for every larger
path; all ten cases are asserted in the portable check.

## Observed results, 2026-12-27

The final warning-free optimized check passed all five CoreGraphics count/digest
fixtures, ten long-path reference cases, 9,928 independent eraser comparisons
against convex scalar minimization for an axis-aligned rectangle, 200 translated
vs materialized cases, 64 near-collinear determinant signs, closure/tangency,
concavity, bowtie, hole, cancelling retrace, invalid tail, degenerate, tiny and
large-coordinate cases. The 2049-point lasso rejection was exercised; the
1,048,576-point source limit was inspected rather than allocated in this trial.

At 100,000 vertices, nine-run mean CPU times were containment **673us**, sweep
bbox miss **402us**, nearest **925us**, contained four-point lasso **647us**.
On a 100,002-point annulus, eraser miss inside its hole cost **2.75ms**, near-boundary
hit **445us**, and crossing **393us**. An entirely interior circular lasso cost
**0.75–0.90ms** for 4..2048 lasso vertices after per-edge bounds rejection; the
initial all-pairs implementation cost **1.05s** at 2048 vertices. Collinear
100,000-point validation fell from **54.9ms to 1.07ms** using a certified exact-zero
FMA shortcut with expansion fallback retained; bounds cost **419us** after
skipping unnecessary area validation.

A diamond inside the annulus hole has overlapping edge bounds and exposes the
remaining worst case: **2.13/6.33/42.1/339ms CPU** for 4/32/256/2048 lasso points.
This is a real synchronous overrun, not hidden by the common-case shortcut.
The app should keep lasso selection asynchronous; this per-mark helper does not
offer resumable work within one giant mark.

Peak process RSS was **14,876,672 bytes**; author points used 2,400,000 bytes per
100,000-point fixture; core queries retain no memory. The final run took 0.58s
user and 2.34s wall on the shared host. Timings are CPU observations, not frame
deadlines. Task temporary binary/log storage remained below 1MiB and was removed.

Confidence is high for the exercised geometric convention and independent
reference checks. Native editor interactions, SVG writer integration,
cross-platform execution, OS allocation failure, concurrent mutation and all
adversarial Float64 tangencies were not verified. A disagreement on strict
Boolean-region boundaries or new counterexamples at extreme floating scales
would change the recommendation. The geometry is not an antialiased pixel
coverage oracle.
