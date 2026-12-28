"""Bounded freehand even-odd lasso against the existing filled ink union.

Boundary contact selects; a retraced edge remains a touch boundary even when
its adjacent even-odd interiors cancel. Taps, lines, invalid ink and empty ink
select nothing. Only the active visible, unlocked layer's unhidden committed
marks participate, following Studio.can_touch (including transparent paint).
Author vertices, placements, history and prior app selection stay unchanged.

API: Lasso(max_vertices=1024), append(x,y)->Bool, clear(), count(), vertex(i)
(width-zero world-coordinate InkVertex), bounds(), valid(), contains(x,y),
touches(points,offset_x=0,offset_y=0). Closure is implicit. Duplicated consecutive
points coalesce; other samples are retained. Rejected cap/nonfinite appends
leave the prefix unchanged: the host must visibly stop or cancel the gesture.
Hard limit2048 vertices /48KiB point capacity; coordinates within +/-1e12.

select_lasso(studio,lasso,max_results=131072,use_visibility=True) returns a
fresh LassoSelection with ordered unique global .slots and width-expanded world
.bounds. It reuses LassoScan, which accepts the same constructor arguments and
advance(studio,lasso,max_candidates=512,max_points=8192)->Bool. True means done.
Progress: .position / .total_count; counters .points_tested, .candidates, hits().
Call take_result() only when done; it moves slots out and cannot be repeated.
Result cap failure permanently poisons a scan. Hard limit1048576 slots /8MiB;
default result payload cap1MiB, excluding allocator and transient growth copies.

Keep the same Lasso until completion. Each advance checks revision, active
layer, lasso generation and cached geometry generation/storage. Cancel direct
hidden previews or uncached transient point changes that bypass these signals.
Do not mutate during advance. Candidate budget bounds visited paint positions,
including empty blocks and uncached rows. Point budget is checked between marks:
one giant mark may overrun. Worst work is O(candidate points * lasso vertices),
so lower the point budget for very dense outlines. Results remain private until
take_result; publish immediately after a successful completion check.

Geometry is the round discs plus ink_quad strips actually rendered by this
model, with no centerline simplification or proxy distance. Filtered expansion
predicates protect near-collinear line boundaries and scale tiny coordinates.
Disc distances and strip normals remain Float64; a small outward roundoff guard
makes numerically ambiguous tangencies conservative, without UI hit padding.
This is not a formal all-Float64 geometry proof or a pixel/antialias hit test.
The core has no filesystem, FFI, device, XML, package or service dependency.
"""
from std.collections import List
from std.math import isfinite
from .fill import fill_lasso_hit, contour_winding
from .ink import InkVertex, ink_quad, InkQuad
from .visibility import InkBounds, VisibilityCursor, PaintVisibility, ink_bounds
from .studio import Studio, curve_samples

comptime LASSO_MAX_VERTICES = 2048
comptime LASSO_MAX_RESULTS = 1048576



def _grow(mut values: SIMD[DType.float64,32], mut count: Int, value: Float64):
    # Zero-eliminating expansion addition: bounded 16 product components.
    var q = value
    var target = 0
    for i in range(count):
        var b = values[i]
        var total = q+b
        var bv = total-q
        var tail = (q-(total-bv))+(b-bv)
        if tail != 0:
            values[target] = tail
            target += 1
        q = total
    if q != 0 or target == 0:
        values[target] = q
        target += 1
    count = target


def _product(mut values: SIMD[DType.float64,32], mut count: Int,
             a: Float64, b: Float64, sign: Float64):
    var product = a*b
    var ac = 134217729.0*a
    var ah = ac-(ac-a)
    var al = a-ah
    var bc = 134217729.0*b
    var bh = bc-(bc-b)
    var bl = b-bh
    var error = ((ah*bh-product)+ah*bl+al*bh)+al*bl
    _grow(values,count,error*sign)
    _grow(values,count,product*sign)


@always_inline
def _difference_tail(a: Float64, b: Float64, result: Float64) -> Float64:
    var bv = a-result
    return (a-(result+bv))+(bv-b)


def _orient(ax: Float64, ay: Float64, bx: Float64, by: Float64,
            cx: Float64, cy: Float64) -> Int:
    """Filtered exact sign for finite bounded Float64 input; no heap scratch."""
    var x = ax-cx
    var y = by-cy
    var u = ay-cy
    var v = bx-cx
    var left = x*y
    var right = u*v
    var det = left-right
    if abs(left)+abs(right)>1e-280 and abs(det)>3.3306690738754716e-16*(abs(left)+abs(right)):
        return 1 if det>0 else -1
    var xt = _difference_tail(ax,cx,x)
    var yt = _difference_tail(by,cy,y)
    var ut = _difference_tail(ay,cy,u)
    var vt = _difference_tail(bx,cx,v)
    # Positive exact powers of two keep tiny-coordinate products representable.
    # The fallback is only used after the ordinary roundoff filter is uncertain.
    var magnitude = max(max(abs(x),abs(y)),max(abs(u),abs(v)))
    for _ in range(2):
        if magnitude>0 and magnitude<1e-100:
            var scale: Float64 = 1.3407807929942597e154
            x *= scale
            y *= scale
            u *= scale
            v *= scale
            xt *= scale
            yt *= scale
            ut *= scale
            vt *= scale
            magnitude *= scale
    var values = SIMD[DType.float64,32](0)
    var count = 0
    _product(values,count,x,y,1)
    _product(values,count,x,yt,1)
    _product(values,count,xt,y,1)
    _product(values,count,xt,yt,1)
    _product(values,count,u,v,-1)
    _product(values,count,u,vt,-1)
    _product(values,count,ut,v,-1)
    _product(values,count,ut,vt,-1)
    var last = values[count-1]
    return 1 if last>0 else (-1 if last<0 else 0)


@always_inline
def _on_segment(ax: Float64, ay: Float64, bx: Float64, by: Float64,
                px: Float64, py: Float64) -> Bool:
    return (min(ax,bx)<=px<=max(ax,bx) and min(ay,by)<=py<=max(ay,by)
            and _orient(ax,ay,bx,by,px,py) == 0)


def _intersects(a: InkVertex, b: InkVertex, c: InkVertex, d: InkVertex) -> Bool:
    if (max(a.x,b.x)<min(c.x,d.x) or max(c.x,d.x)<min(a.x,b.x)
            or max(a.y,b.y)<min(c.y,d.y) or max(c.y,d.y)<min(a.y,b.y)):
        return False
    var abc = _orient(a.x,a.y,b.x,b.y,c.x,c.y)
    var abd = _orient(a.x,a.y,b.x,b.y,d.x,d.y)
    var cda = _orient(c.x,c.y,d.x,d.y,a.x,a.y)
    var cdb = _orient(c.x,c.y,d.x,d.y,b.x,b.y)
    return (abc*abd<0 and cda*cdb<0
            or abc == 0 and _on_segment(a.x,a.y,b.x,b.y,c.x,c.y)
            or abd == 0 and _on_segment(a.x,a.y,b.x,b.y,d.x,d.y)
            or cda == 0 and _on_segment(c.x,c.y,d.x,d.y,a.x,a.y)
            or cdb == 0 and _on_segment(c.x,c.y,d.x,d.y,b.x,b.y))


def _disc_edge(center: InkVertex, a: InkVertex, b: InkVertex) -> Bool:
    var radius = center.width/2
    if (center.x+radius<min(a.x,b.x) or center.x-radius>max(a.x,b.x)
            or center.y+radius<min(a.y,b.y) or center.y-radius>max(a.y,b.y)):
        return False
    var dx = b.x-a.x
    var dy = b.y-a.y
    var px = center.x-a.x
    var py = center.y-a.y
    var direction_scale = max(abs(dx),abs(dy))
    var t: Float64 = 0
    if direction_scale>0:
        var ux = dx/direction_scale
        var uy = dy/direction_scale
        t = max(0.0,min(1.0,((px*ux+py*uy)/direction_scale)/(ux*ux+uy*uy)))
    var ex = px-t*dx
    var ey = py-t*dy
    # Bound cancellation in the projected vector, not in its squared norm.
    # This avoids sqrt(epsilon)*edge-length hit slop on very long edges.
    var guard = 2e-15*(abs(px)+abs(py)+abs(dx)+abs(dy)+radius)
    var scale = max(max(abs(ex),abs(ey)),radius+guard)
    if scale == 0:
        return True
    var nx = ex/scale
    var ny = ey/scale
    var nr = (radius+guard)/scale
    return nx*nx+ny*ny<=nr*nr


def _in_quad(p: InkVertex, q: InkQuad) -> Bool:
    var a = _orient(q.a.x,q.a.y,q.b.x,q.b.y,p.x,p.y)
    var b = _orient(q.b.x,q.b.y,q.c.x,q.c.y,p.x,p.y)
    var c = _orient(q.c.x,q.c.y,q.d.x,q.d.y,p.x,p.y)
    var d = _orient(q.d.x,q.d.y,q.a.x,q.a.y,p.x,p.y)
    if a == 0 and b == 0 and c == 0 and d == 0:
        return (_on_segment(q.a.x,q.a.y,q.b.x,q.b.y,p.x,p.y)
                or _on_segment(q.b.x,q.b.y,q.c.x,q.c.y,p.x,p.y)
                or _on_segment(q.c.x,q.c.y,q.d.x,q.d.y,p.x,p.y)
                or _on_segment(q.d.x,q.d.y,q.a.x,q.a.y,p.x,p.y))
    return (a>=0 and b>=0 and c>=0 and d>=0) or (a<=0 and b<=0 and c<=0 and d<=0)


struct Lasso(Movable):
    var _points: List[InkVertex]
    var _bounds: InkBounds
    var _noncollinear: Bool
    var max_vertices: Int
    var _generation: UInt64

    def __init__(out self, max_vertices: Int = 1024):
        self._points = List[InkVertex]()
        self._generation = 0
        self._bounds = InkBounds.empty()
        self._noncollinear = False
        self.max_vertices = max(0,min(LASSO_MAX_VERTICES,max_vertices))

    def clear(mut self):
        self._generation += 1
        self._points.clear()
        self._bounds = InkBounds.empty()
        self._noncollinear = False

    def count(self) -> Int:
        return len(self._points)

    def vertex(self, index: Int) -> InkVertex:
        return self._points[index]

    def bounds(self) -> InkBounds:
        return self._bounds

    def valid(self) -> Bool:
        return len(self._points)>=3 and self._noncollinear

    def append(mut self, x: Float64, y: Float64) -> Bool:
        if not isfinite(x) or not isfinite(y) or abs(x)>1e12 or abs(y)>1e12:
            return False
        var n = len(self._points)
        if n>0 and x == self._points[n-1].x and y == self._points[n-1].y:
            return True
        if n>=max(0,min(LASSO_MAX_VERTICES,self.max_vertices)):
            return False
        # Geometric growth bounded by the configured vertex cap.
        if n == self._points.capacity():
            self._points.reserve(min(self.max_vertices,max(4,2*n)))
        if n>=2 and not self._noncollinear:
            var a = self._points[0]
            var b = self._points[1]
            self._noncollinear = _orient(a.x,a.y,b.x,b.y,x,y) != 0
        self._generation += 1
        self._points.append(InkVertex(x,y,0))
        self._bounds = self._bounds.union(InkBounds(x,y,x,y))
        return True

    def _query_bounds(self, offset_x: Float64 = 0, offset_y: Float64 = 0) -> InkBounds:
        var b = self._bounds
        var guard = 2e-14*max(1.0,max(max(abs(b.x0),abs(b.x1)),max(abs(b.y0),abs(b.y1))))
        return InkBounds(b.x0-offset_x-guard,b.y0-offset_y-guard,
                         b.x1-offset_x+guard,b.y1-offset_y+guard)

    def _local(self, index: Int, dx: Float64, dy: Float64) -> InkVertex:
        var p = self._points[index]
        return InkVertex(p.x-dx,p.y-dy,0)

    def contains(self, x: Float64, y: Float64, offset_x: Float64 = 0,
                 offset_y: Float64 = 0) -> Bool:
        if (not self.valid() or not isfinite(x) or not isfinite(y)
                or not isfinite(offset_x) or not isfinite(offset_y)
                or abs(x)>1e12 or abs(y)>1e12 or abs(offset_x)>1e12 or abs(offset_y)>1e12):
            return False
        var inside = False
        var a = self._local(len(self._points)-1,offset_x,offset_y)
        for i in range(len(self._points)):
            var b = self._local(i,offset_x,offset_y)
            var side = _orient(a.x,a.y,b.x,b.y,x,y)
            if side == 0 and min(a.x,b.x)<=x<=max(a.x,b.x) and min(a.y,b.y)<=y<=max(a.y,b.y):
                return True
            # Half-open crossings avoid double counting horizontal edges/vertices.
            if (a.y>y) != (b.y>y) and ((side>0) == (b.y>a.y)):
                inside = not inside
            a = b
        return inside

    def touches(self, points: List[InkVertex], offset_x: Float64 = 0,
                offset_y: Float64 = 0) -> Bool:
        if (not self.valid() or not isfinite(offset_x) or not isfinite(offset_y)
                or abs(offset_x)>1e12 or abs(offset_y)>1e12):
            return False
        var bounds = ink_bounds(points)
        var view = self._query_bounds(offset_x,offset_y)
        # Also validates every input vertex before any early successful hit.
        if not bounds.valid() or not bounds.overlaps(view):
            return False
        var n = len(self._points)
        for i in range(len(points)):
            var p = points[i]
            var radius = p.width/2
            var disc = InkBounds(p.x-radius,p.y-radius,p.x+radius,p.y+radius)
            if disc.overlaps(view):
                # Disc center inside, or lasso boundary within endpoint radius.
                if self.contains(p.x,p.y,offset_x,offset_y):
                    return True
                var edge = self._local(n-1,offset_x,offset_y)
                for j in range(n):
                    var next_edge = self._local(j,offset_x,offset_y)
                    if _disc_edge(p,edge,next_edge):
                        return True
                    edge = next_edge
            if i == 0:
                continue
            var before = points[i-1]
            var r0 = before.width/2
            if not disc.union(InkBounds(before.x-r0,before.y-r0,before.x+r0,before.y+r0)).overlaps(view):
                continue
            var q = ink_quad(before,p)
            if self.contains(q.a.x,q.a.y,offset_x,offset_y) or _in_quad(self._local(0,offset_x,offset_y),q):
                return True
            var a = self._local(n-1,offset_x,offset_y)
            for j in range(n):
                var b = self._local(j,offset_x,offset_y)
                if (_intersects(a,b,q.a,q.b) or _intersects(a,b,q.b,q.c)
                        or _intersects(a,b,q.c,q.d) or _intersects(a,b,q.d,q.a)):
                    return True
                a = b
        return False


struct LassoSelection(Movable):
    var slots: List[Int]
    var bounds: InkBounds
    var candidates: Int
    var marks_tested: Int

    def __init__(out self):
        self.slots = List[Int]()
        self.bounds = InkBounds.empty()
        self.candidates = 0
        self.marks_tested = 0


struct LassoScan(Movable):
    var _result: LassoSelection
    var _cursor: VisibilityCursor
    var _revision: UInt64
    var _lasso_generation: UInt64
    var _layer: Int
    var _max_results: Int
    var _use_visibility: Bool
    var _taken: Bool
    var _failed: Bool
    var position: Int
    var total_count: Int
    var points_tested: Int
    var candidates: Int
    var done: Bool

    def __init__(out self, studio: Studio, lasso: Lasso, max_results: Int = 131072,
                 use_visibility: Bool = True) raises:
        if max_results<0 or max_results>LASSO_MAX_RESULTS:
            raise Error("Lasso result limit is outside the supported range")
        self._result = LassoSelection()
        self._revision = studio.revision
        self._lasso_generation = lasso._generation
        self._layer = studio.current_layer
        self._max_results = max_results
        self._use_visibility = use_visibility
        self._taken = False
        self._failed = False
        self.position = 0
        self.total_count = 0
        self.points_tested = 0
        self.candidates = 0
        self.done = not lasso.valid() or not studio.editable(self._layer)
        var empty_cache = PaintVisibility(0)
        self._cursor = VisibilityCursor(empty_cache,lasso.bounds(),0)
        if not self.done:
            ref layer = studio.layers[self._layer]
            self.total_count = len(layer.slots)
            self._cursor = VisibilityCursor(layer.visibility,lasso._query_bounds(),self.total_count)
            self.done = self.total_count == 0

    def hits(self) -> Int:
        return len(self._result.slots)

    def advance(mut self, studio: Studio, lasso: Lasso, max_candidates: Int = 512,
                max_points: Int = 8192) raises -> Bool:
        """Bound paint positions and source points per burst, except one giant mark.

        No partial result is returned. Cancel on any other transient model mutation
        that does not change revision or invalidate layer visibility (e.g. direct
        hidden-preview flags). Do not mutate the model while advancing.
        """
        if self._taken or self._failed:
            raise Error("Lasso result was taken or the scan failed")
        if (studio.revision != self._revision or studio.current_layer != self._layer
                or lasso._generation != self._lasso_generation):
            raise Error("Document, layer or lasso changed; restart selection")
        # Check completed scans too, immediately before publishing their result.
        if self.total_count>0:
            ref cache = studio.layers[self._layer].visibility
            if (self._cursor.generation != cache._generation
                    or self._cursor.storage_identity != Int(cache._boxes.unsafe_ptr())):
                raise Error("Layer geometry changed; restart selection")
        if self.done:
            return True
        ref layer = studio.layers[self._layer]
        if max_candidates<=0 or max_points<=0:
            return False
        var stop = self.position+min(max_candidates,self.total_count-self.position)
        var point_stop = self.points_tested+min(max_points,9223372036854775807-self.points_tested)
        # Temporarily cap the ordinary visibility cursor's traversal range. This
        # bounds empty blocks as well as returned candidates, without duplicating
        # the index implementation or allocating an intermediate candidate list.
        self._cursor.total_count = stop
        self._cursor.cached_count = min(stop,layer.visibility.count())
        while self.position<stop and self.points_tested<point_stop:
            var ordinal = self.position
            if self._use_visibility:
                ordinal = self._cursor.next(layer.visibility)
                self.position = self._cursor.position
                if ordinal<0:
                    break
            else:
                self.position += 1
            var slot = layer.slots[ordinal]
            self.candidates += 1
            if not studio.can_touch(slot):
                continue
            self._result.marks_tested += 1
            var offset = studio.offset(slot)
            ref mark = studio.marks[slot]
            var hit: Bool
            if mark.curve >= 0:
                if (self._use_visibility and ordinal >= layer.visibility.count()
                        and not studio.bounds(slot).overlaps(self._cursor.view)):
                    continue
                var row = Int(mark.curve)
                ref path = studio.curves[row]
                var style = studio.curve_info[row]
                if path.compound():
                    # Crossing any contour or enclosing an island is enough.
                    # For a lasso inside the drawing, sum all signed crossings.
                    var p = lasso._points[0]
                    var start = 0
                    var winding = 0
                    hit = False
                    while start < path.count():
                        var part = path.contour(start)
                        var loop = curve_samples(part,style.width)
                        start += part.count()
                        self.points_tested += len(loop)
                        if mark.filled:
                            var count, boundary = contour_winding(loop,p.x,p.y,offset.x,offset.y)
                            winding += count
                            hit = boundary or fill_lasso_hit(loop,lasso._points,offset.x,offset.y,edges_only=True)
                        if not hit and (not mark.filled or style.outline):
                            hit = lasso.touches(loop,offset.x,offset.y)
                        if hit:
                            break
                    hit = hit or (winding%2 != 0 if path.even_odd else winding != 0)
                else:
                    var proxy = curve_samples(path,style.width)
                    self.points_tested += len(proxy)
                    hit = mark.filled and fill_lasso_hit(proxy,lasso._points,offset.x,offset.y,even_odd=path.even_odd)
                    if not hit and (not mark.filled or style.outline):
                        hit = lasso.touches(proxy,offset.x,offset.y)
            else:
                self.points_tested += len(mark.points)
                hit = (fill_lasso_hit(mark.points, lasso._points, offset.x, offset.y)
                       if mark.filled else lasso.touches(mark.points,offset.x,offset.y))
            if hit:
                if len(self._result.slots)>=self._max_results:
                    self._failed = True
                    raise Error("Lasso selection exceeds the result limit")
                if len(self._result.slots) == self._result.slots.capacity():
                    self._result.slots.reserve(min(self._max_results,max(8,2*len(self._result.slots))))
                self._result.slots.append(slot)
                self._result.bounds = self._result.bounds.union(studio.bounds(slot))
        self.done = self.position>=self.total_count
        self._result.candidates = self.candidates
        return self.done

    def take_result(mut self) raises -> LassoSelection:
        if not self.done or self._taken or self._failed:
            raise Error("Lasso selection is incomplete or already taken")
        self._taken = True
        var result = self._result^
        self._result = LassoSelection()
        return result^


def select_lasso(studio: Studio, lasso: Lasso, max_results: Int = 131072,
                 use_visibility: Bool = True) raises -> LassoSelection:
    """Fresh ordered result or throw; same implementation as resumable selection."""
    var scan = LassoScan(studio,lasso,max_results,use_visibility)
    while not scan.advance(studio,lasso):
        pass
    return scan.take_result()
