"""Exact stroke picking and a disposable, byte-capped append-prefix grid.

Slots are caller-owned paint-order ordinals, not persistent mark identities.
Keep tombstone slots in place; filter candidates before dereferencing them.
Rebuild after replacement, compaction, reorder, or undo that reuses a slot.
Every query requires exact testing of candidates AND [fallback_first, len(marks)).
The index never owns points. Long marks occupy one overflow bound; no per-point
scratch is needed. Fixed arrays cap retained payload; query output is at most
one Int per indexed slot. Container/allocator metadata and caller geometry are
excluded from retained_bytes(). Single-threaded; no mutation during a query.
"""
from std.collections import List
from std.math import floor, isfinite
from std.sys import size_of
from .fill import fill_sweep_hit, contour_winding
from .ink import InkVertex, ink_quad
from .studio import Mark, Studio, curve_samples
from .visibility import InkBounds


@fieldwise_init
struct InkSweep(ImplicitlyCopyable):
    var x0: Float64
    var y0: Float64
    var x1: Float64
    var y1: Float64
    var radius: Float64

    def valid(self) -> Bool:
        return (isfinite(self.x0) and isfinite(self.y0) and isfinite(self.x1)
                and isfinite(self.y1) and isfinite(self.radius)
                and abs(self.x0) <= 1e12 and abs(self.y0) <= 1e12
                and abs(self.x1) <= 1e12 and abs(self.y1) <= 1e12
                and self.radius >= 0 and self.radius <= 1e12)


def _vertex_valid(p: InkVertex) -> Bool:
    return (isfinite(p.x) and isfinite(p.y) and isfinite(p.width)
            and abs(p.x) <= 1e12 and abs(p.y) <= 1e12
            and p.width >= 0 and p.width <= 1e12)


def _cross(ax: Float64, ay: Float64, bx: Float64, by: Float64,
           cx: Float64, cy: Float64) -> Float64:
    return (bx-ax)*(cy-ay)-(by-ay)*(cx-ax)


def _point_segment2(px: Float64, py: Float64, ax: Float64, ay: Float64,
                    bx: Float64, by: Float64) -> Float64:
    var dx = bx-ax
    var dy = by-ay
    var length2 = dx*dx+dy*dy
    var t: Float64 = 0
    if length2 > 0:
        t = max(0.0, min(1.0, ((px-ax)*dx+(py-ay)*dy)/length2))
    var ex = px-(ax+t*dx)
    var ey = py-(ay+t*dy)
    return ex*ex+ey*ey


def _segment2(s: InkSweep, a: InkVertex, b: InkVertex) -> Float64:
    var ca = _cross(s.x0, s.y0, s.x1, s.y1, a.x, a.y)
    var cb = _cross(s.x0, s.y0, s.x1, s.y1, b.x, b.y)
    var c0 = _cross(a.x, a.y, b.x, b.y, s.x0, s.y0)
    var c1 = _cross(a.x, a.y, b.x, b.y, s.x1, s.y1)
    if (((ca <= 0 and cb >= 0) or (ca >= 0 and cb <= 0))
            and ((c0 <= 0 and c1 >= 0) or (c0 >= 0 and c1 <= 0))
            and max(min(s.x0, s.x1), min(a.x, b.x)) <= min(max(s.x0, s.x1), max(a.x, b.x))
            and max(min(s.y0, s.y1), min(a.y, b.y)) <= min(max(s.y0, s.y1), max(a.y, b.y))):
        return 0
    return min(min(_point_segment2(a.x, a.y, s.x0, s.y0, s.x1, s.y1),
                   _point_segment2(b.x, b.y, s.x0, s.y0, s.x1, s.y1)),
               min(_point_segment2(s.x0, s.y0, a.x, a.y, b.x, b.y),
                   _point_segment2(s.x1, s.y1, a.x, a.y, b.x, b.y)))


def _triangle(px: Float64, py: Float64, a: InkVertex, b: InkVertex,
              c: InkVertex) -> Bool:
    if _cross(a.x, a.y, b.x, b.y, c.x, c.y) == 0:
        return False
    var ab = _cross(a.x, a.y, b.x, b.y, px, py)
    var bc = _cross(b.x, b.y, c.x, c.y, px, py)
    var ca = _cross(c.x, c.y, a.x, a.y, px, py)
    return (ab >= 0 and bc >= 0 and ca >= 0) or (ab <= 0 and bc <= 0 and ca <= 0)


def stroke_hit(points: List[InkVertex], sweep: InkSweep) -> Bool:
    """Inclusive swept-disc intersection with the ink_quad + disc union.

    A tap has identical sweep endpoints. Invalid sweeps return False; invalid
    vertices and their adjacent strips are ignored. Geometry is document-space;
    caller converts screen eraser radius by its current viewport scale.
    """
    if not sweep.valid():
        return False
    for i in range(len(points)):
        var p = points[i]
        if not _vertex_valid(p):
            continue
        var radius = sweep.radius+p.width/2
        if _point_segment2(p.x, p.y, sweep.x0, sweep.y0, sweep.x1, sweep.y1) <= radius*radius:
            return True
        if i == 0 or not _vertex_valid(points[i-1]):
            continue
        var q = ink_quad(points[i-1], p)
        if (_triangle(sweep.x0, sweep.y0, q.a, q.b, q.c)
                or _triangle(sweep.x0, sweep.y0, q.a, q.c, q.d)
                or _triangle(sweep.x1, sweep.y1, q.a, q.b, q.c)
                or _triangle(sweep.x1, sweep.y1, q.a, q.c, q.d)):
            return True
        var r2 = sweep.radius*sweep.radius
        if (_segment2(sweep, q.a, q.b) <= r2 or _segment2(sweep, q.b, q.c) <= r2
                or _segment2(sweep, q.c, q.d) <= r2 or _segment2(sweep, q.d, q.a) <= r2):
            return True
    return False


@fieldwise_init
struct _Bounds(ImplicitlyCopyable):
    var x0: Float64
    var y0: Float64
    var x1: Float64
    var y1: Float64
    var valid: Bool

    def overlaps(self, other: Self) -> Bool:
        return (self.valid and other.valid and self.x0 <= other.x1
                and self.x1 >= other.x0 and self.y0 <= other.y1 and self.y1 >= other.y0)


def _stroke_bounds(points: List[InkVertex]) -> _Bounds:
    var b = _Bounds(0, 0, 0, 0, False)
    for p in points:
        if not _vertex_valid(p):
            continue
        var r = p.width/2
        if not b.valid:
            b = _Bounds(p.x-r, p.y-r, p.x+r, p.y+r, True)
        else:
            b.x0 = min(b.x0, p.x-r)
            b.y0 = min(b.y0, p.y-r)
            b.x1 = max(b.x1, p.x+r)
            b.y1 = max(b.y1, p.y+r)
    return b


@fieldwise_init
struct _Entry(ImplicitlyCopyable):
    var bounds: _Bounds
    var stamp: UInt64


@fieldwise_init
struct _Link(ImplicitlyCopyable):
    var slot: Int
    var next: Int


@fieldwise_init
struct PickCandidates(Movable):
    var slots: List[Int]
    var fallback_first: Int
    var bounds_checked: Int


struct PickIndex(Movable):
    var indexed_count: Int
    var _entries: List[_Entry]
    var _heads: List[Int]
    var _links: List[_Link]
    var _overflow: List[Int]
    var _link_count: Int
    var _overflow_count: Int
    var _stamp: UInt64
    var _cell_size: Float64
    var _max_cells: Int
    var _bounds: _Bounds

    def __init__(out self, byte_limit: Int, cell_size: Float64 = 64,
                 max_cells_per_mark: Int = 64) raises:
        if byte_limit < 0 or not isfinite(cell_size) or cell_size < 0.001 or max_cells_per_mark < 1:
            raise Error("invalid pick index bounds")
        # Fixed lengths, including overflow storage and query deduplication stamps.
        var per_mark = size_of[_Entry]()+3*size_of[_Link]()+3*size_of[Int]()
        var capacity = max(0, (byte_limit-size_of[Int]())//per_mark)
        self._entries = List[_Entry](length=capacity, fill=_Entry(_Bounds(0, 0, 0, 0, False), 0))
        self._heads = List[Int](length=2*capacity+Int(capacity > 0), fill=-1)
        self._links = List[_Link](length=3*capacity, fill=_Link(0, -1))
        self._overflow = List[Int](length=capacity, fill=0)
        self.indexed_count = 0
        self._link_count = 0
        self._overflow_count = 0
        self._stamp = 0
        self._cell_size = cell_size
        self._max_cells = max_cells_per_mark
        self._bounds = _Bounds(0, 0, 0, 0, False)
        if self.retained_bytes() > byte_limit:
            # Defensive against a future List capacity rounding change.
            self._entries = List[_Entry]()
            self._heads = List[Int]()
            self._links = List[_Link]()
            self._overflow = List[Int]()

    def retained_bytes(self) -> Int:
        return (self._entries.capacity()*size_of[_Entry]()+self._heads.capacity()*size_of[Int]()
                + self._links.capacity()*size_of[_Link]()+self._overflow.capacity()*size_of[Int]())

    def clear(mut self):
        self.indexed_count = 0
        self._link_count = 0
        self._overflow_count = 0
        self._stamp = 0
        self._bounds = _Bounds(0, 0, 0, 0, False)
        for i in range(len(self._heads)):
            self._heads[i] = -1

    def _cells(self, b: _Bounds) -> Tuple[Int, Int, Int, Int]:
        return (Int(floor(b.x0/self._cell_size)), Int(floor(b.y0/self._cell_size)),
                Int(floor(b.x1/self._cell_size)), Int(floor(b.y1/self._cell_size)))

    def _bucket(self, x: Int, y: Int) -> Int:
        # Unsigned wrapping arithmetic makes negative cells well-defined.
        var hash = UInt64(x)*UInt64(0x9E3779B185EBCA87) ^ UInt64(y)*UInt64(0xC2B2AE3D27D4EB4F)
        hash = (hash ^ (hash >> 32))*UInt64(0x165667B19E3779F9)
        return Int(hash % UInt64(len(self._heads)))

    def insert(mut self, slot: Int, points: List[InkVertex],
               dx: Float64 = 0, dy: Float64 = 0) -> Bool:
        """Append the next ordinal; False leaves this and later slots for fallback.

        Only constant scratch even for arbitrarily long marks. No mutation or
        allocation on rejection. Calling with an old/noncontiguous slot rejects.
        """
        if slot != self.indexed_count or slot >= len(self._entries):
            return False
        var b = _stroke_bounds(points)
        if b.valid:
            b.x0 += dx
            b.x1 += dx
            b.y0 += dy
            b.y1 += dy
            if not self._bounds.valid:
                self._bounds = b
            else:
                self._bounds.x0 = min(self._bounds.x0, b.x0)
                self._bounds.y0 = min(self._bounds.y0, b.y0)
                self._bounds.x1 = max(self._bounds.x1, b.x1)
                self._bounds.y1 = max(self._bounds.y1, b.y1)
            var x0, y0, x1, y1 = self._cells(b)
            var nx = x1-x0+1
            var ny = y1-y0+1
            # Division avoids overflowing the cell-area multiplication.
            var large = nx > self._max_cells or ny > self._max_cells//nx
            var needed = 0
            if not large:
                needed = nx*ny
            if large or needed > len(self._links)-self._link_count:
                self._overflow[self._overflow_count] = slot
                self._overflow_count += 1
            else:
                for x in range(x0, x1+1):
                    for y in range(y0, y1+1):
                        var bucket = self._bucket(x, y)
                        self._links[self._link_count] = _Link(slot, self._heads[bucket])
                        self._heads[bucket] = self._link_count
                        self._link_count += 1
        self._entries[slot] = _Entry(b, 0)
        self.indexed_count += 1
        return True

    def rebuild(mut self, marks: List[Mark]):
        self.clear()
        for i in range(len(marks)):
            if marks[i].placement >= 0 or marks[i].curve >= 0 or not self.insert(i, marks[i].points):
                break

    def _consider(mut self, slot: Int, b: _Bounds, mut out: PickCandidates):
        if self._entries[slot].stamp == self._stamp:
            return
        self._entries[slot].stamp = self._stamp
        out.bounds_checked += 1
        if self._entries[slot].bounds.overlaps(b):
            out.slots.append(slot)

    def query(mut self, sweep: InkSweep) -> PickCandidates:
        var out = PickCandidates(List[Int](), self.indexed_count, 0)
        if not sweep.valid() or self.indexed_count == 0:
            return out^
        self._stamp += 1
        if self._stamp == 0:
            for i in range(self.indexed_count):
                self._entries[i].stamp = 0
            self._stamp = 1
        var b = _Bounds(min(sweep.x0, sweep.x1)-sweep.radius,
                        min(sweep.y0, sweep.y1)-sweep.radius,
                        max(sweep.x0, sweep.x1)+sweep.radius,
                        max(sweep.y0, sweep.y1)+sweep.radius, True)
        # Dense/full-document queries cannot reject any bounds. Return a plain
        # exact scan rather than allocating/traversing a duplicate candidate set.
        if (self._bounds.valid and b.x0 <= self._bounds.x0 and b.y0 <= self._bounds.y0
                and b.x1 >= self._bounds.x1 and b.y1 >= self._bounds.y1):
            out.fallback_first = 0
            return out^
        out.slots.reserve(self.indexed_count)
        var x0, y0, x1, y1 = self._cells(b)
        var nx = x1-x0+1
        var ny = y1-y0+1
        # A huge drag scans bounds instead of walking an unbounded grid region.
        if nx > 4096 or ny > 4096//nx:
            for i in range(self.indexed_count):
                self._consider(i, b, out)
        else:
            for x in range(x0, x1+1):
                for y in range(y0, y1+1):
                    var link = self._heads[self._bucket(x, y)]
                    while link >= 0:
                        self._consider(self._links[link].slot, b, out)
                        link = self._links[link].next
            for reverse in range(self._overflow_count):
                self._consider(self._overflow[self._overflow_count-reverse-1], b, out)
        return out^


def sweep_bounds(sweep: InkSweep) -> InkBounds:
    # Pad for errors from applying and removing a translated mark's offset.
    var r = sweep.radius + 1e-7
    return InkBounds(min(sweep.x0, sweep.x1)-r, min(sweep.y0, sweep.y1)-r,
                     max(sweep.x0, sweep.x1)+r, max(sweep.y0, sweep.y1)+r)


def _points_hit(points: List[InkVertex], filled: Bool, sweep: InkSweep,
                dx: Float64, dy: Float64, even_odd: Bool = False) -> Bool:
    if filled:
        return fill_sweep_hit(points, sweep.x0, sweep.y0, sweep.x1, sweep.y1,
                              sweep.radius, dx, dy,even_odd=even_odd)
    return stroke_hit(points, InkSweep(sweep.x0-dx, sweep.y0-dy, sweep.x1-dx,
                                       sweep.y1-dy, sweep.radius))


def _compound_paint(studio: Studio, slot: Int, sweep: InkSweep) raises -> Optional[UInt32]:
    ref mark = studio.marks[slot]
    var row = Int(mark.curve)
    ref path = studio.curves[row]
    var info = studio.curve_info[row]
    var d = studio.offset(slot)
    var winding = 0
    var edge = False
    var start = 0
    while start < path.count():
        var part = path.contour(start)
        var points = curve_samples(part,info.width)
        start += part.count()
        if (info.outline or not mark.filled) and _points_hit(points,False,sweep,d.x,d.y):
            return info.outline if info.outline else mark.color
        if mark.filled and not edge:
            var count, boundary = contour_winding(points,sweep.x0,sweep.y0,d.x,d.y)
            winding += count
            edge = boundary or fill_sweep_hit(points,sweep.x0,sweep.y0,sweep.x1,sweep.y1,
                                               sweep.radius,d.x,d.y,edges_only=True)
    if edge or (winding%2 != 0 if path.even_odd else winding != 0):
        return studio.gradients.get(row).sample(mark.color,sweep.x1-d.x,sweep.y1-d.y)
    return None


def checked_mark_paint(studio: Studio, slot: Int, sweep: InkSweep) raises -> Optional[UInt32]:
    """Return the uppermost touched paint. Geometry selection includes zero alpha."""
    var offset = studio.offset(slot)
    ref mark = studio.marks[slot]
    var row = Int(mark.curve)
    if row >= 0:
        var info = studio.curve_info[row]
        if studio.curves[row].compound():
            return _compound_paint(studio,slot,sweep)
        var points = curve_samples(studio.curves[row], info.width)
        if info.outline and _points_hit(points, False, sweep, offset.x, offset.y):
            return info.outline
        if _points_hit(points, mark.filled, sweep, offset.x, offset.y,studio.curves[row].even_odd):
            return studio.gradients.get(row).sample(mark.color,sweep.x1-offset.x,sweep.y1-offset.y)
    elif _points_hit(mark.points, mark.filled, sweep, offset.x, offset.y):
        return mark.color
    return None


def checked_mark_hit(studio: Studio, slot: Int, sweep: InkSweep) raises -> Bool:
    return Bool(checked_mark_paint(studio,slot,sweep))


def mark_hit(studio: Studio, slot: Int, sweep: InkSweep) -> Bool:
    try:
        return checked_mark_hit(studio, slot, sweep)
    except:
        # Invalid transient geometry is never a hit.
        return False
