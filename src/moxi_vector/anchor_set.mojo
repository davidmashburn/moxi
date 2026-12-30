"""Edit anchor positions on one path. Selection and drag state stay out of Studio."""
from std.math import sqrt
from .affine import Affine, Axes, WidthPolicy
from .arrange import Alignment, Span, ordered
from .bezier import BezierKind, BezierKnot, BezierPath
from .ink import InkVertex
from .lasso import Lasso
from .studio import MAX_PATH_KNOTS, Studio, measure_curve


def at_position(k: BezierKnot, x: Float64, y: Float64) raises -> BezierKnot:
    # Reconstruct from the saved knot even across multiple gestures. This
    # keeps both handle offsets deterministic on cold replay. Preserve an
    # unchanged axis exactly, including very small handle coordinates.
    var p = k
    if x != k.x:
        p.x = x
        p.in_x = x+(k.in_x-k.x)
        p.out_x = x+(k.out_x-k.x)
    if y != k.y:
        p.y = y
        p.in_y = y+(k.in_y-k.y)
        p.out_y = y+(k.out_y-k.y)
    if not p.valid():
        raise Error("Anchor outside the drawing range")
    return p


def copy_geometry(source: BezierPath) -> BezierPath:
    var path = BezierPath(MAX_PATH_KNOTS)
    path._knots = source._knots.copy()
    path.closed = source.closed
    path.even_odd = source.even_odd
    return path^


def _edge_length(path: BezierPath, edge: Int) -> Float64:
    var segment = path._segment(edge)
    var a = segment.p0
    var distance: Float64 = 0
    var steps = 8 if segment.kind == BezierKind.CUBIC else 1
    for i in range(steps):
        var b = segment.at(Float64(i+1)/Float64(steps))
        var x = b.x-a.x
        var y = b.y-a.y
        distance += sqrt(x*x+y*y)
        a = b
    return distance


@fieldwise_init
struct PointSelection(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime GROW = Self(0)
    comptime SHRINK = Self(1)
    comptime PREVIOUS = Self(2)
    comptime NEXT = Self(3)
    comptime CONTOUR = Self(4)
    comptime INVERT = Self(5)
    comptime INVERT_ALL = Self(6)


struct AnchorSet(Movable):
    var path: BezierPath
    var focus: Int
    var chosen: List[Bool]
    var count: Int
    var changed: Int
    var _weights: List[Float64]
    # After rotating handles, later moves are relative to this new
    # geometry. Ordinary coordinate-only edits never allocate this list.
    var _basis: List[BezierKnot]
    var _before: List[InkVertex]

    def __init__(out self, source: BezierPath, first: Int) raises:
        if not 2 <= source.count() <= MAX_PATH_KNOTS or not 0 <= first < source.count():
            raise Error("Select a point on a path")
        self.focus = first
        self.path = copy_geometry(source)
        self.chosen = List[Bool](length=source.count(),fill=False)
        self.chosen[first] = True
        self.count = 1
        self.changed = 0
        self._weights = List[Float64]()
        self._basis = List[BezierKnot]()
        self._before = List[InkVertex]()

    def basis(self, source: BezierPath, i: Int) -> BezierKnot:
        return self._basis[i] if len(self._basis) else source._knots[i]

    def recount(mut self, source: BezierPath):
        if source.count() != self.path.count():
            self.changed = self.path.count()
            return
        self.changed = 0
        for i in range(source.count()):
            self.changed += Int(source._knots[i] != self.path._knots[i])

    def select(mut self, all_points: Bool):
        for i in range(self.path.count()):
            self.chosen[i] = all_points
        self.count = self.path.count() if all_points else 0

    def can_step(self, mode: PointSelection) -> Bool:
        if mode == PointSelection.INVERT_ALL:
            return True
        if not self.count or not PointSelection.GROW.value <= mode.value <= PointSelection.INVERT.value:
            return False
        if not self.path.closed:
            if mode == PointSelection.PREVIOUS:
                return not self.chosen[0]
            if mode == PointSelection.NEXT:
                return not self.chosen[self.path.count()-1]
        return True

    def step(mut self, mode: PointSelection):
        """Update one contour at a time, reading each neighbor before overwriting it."""
        if not self.can_step(mode):
            return
        self.count = 0
        var start = 0
        var touched = False
        for last in range(self.path.count()):
            touched = touched or self.chosen[last]
            if last+1 < self.path.count() and not self.path._knots[last].loop:
                continue
            if touched or mode == PointSelection.INVERT_ALL:
                var first = self.chosen[start]
                var prev = self.chosen[last] if self.path.closed else first
                for i in range(start,last+1):
                    var here = self.chosen[i]
                    var after = first if self.path.closed else here
                    if i < last:
                        after = self.chosen[i+1]
                    var selected = not here
                    if mode == PointSelection.GROW:
                        selected = here or prev or after
                    elif mode == PointSelection.SHRINK:
                        selected = here and prev and after
                    elif mode == PointSelection.PREVIOUS:
                        selected = after and (i < last or self.path.closed)
                    elif mode == PointSelection.NEXT:
                        selected = prev and (i > start or self.path.closed)
                    elif mode == PointSelection.CONTOUR:
                        selected = True
                    self.chosen[i] = selected
                    self.count += Int(selected)
                    prev = here
            start = last+1
            touched = False

    def closest(self, x: Float64, y: Float64, radius: Float64, selected: Bool) -> Int:
        var best = radius*radius
        var at = -1
        for i in range(self.path.count()):
            if selected and not self.chosen[i]:
                continue
            var p = self.path._knots[i]
            var d = (x-p.x)*(x-p.x)+(y-p.y)*(y-p.y)
            if d <= best:
                best = d
                at = i
        return at

    def toggle(mut self, x: Float64, y: Float64, radius: Float64):
        var at = self.closest(x,y,radius,False)
        if at >= 0:
            self.count += -1 if self.chosen[at] else 1
            self.chosen[at] = not self.chosen[at]

    def region(mut self, x: Float64, y: Float64, u: Float64, v: Float64,
               loop: Lasso, freehand: Bool, add: Bool):
        if freehand and not loop.valid():
            return
        self.count = 0
        for i in range(self.path.count()):
            var p = self.path._knots[i]
            var hit = (loop.contains(p.x,p.y) if freehand else
                       min(x,u) <= p.x <= max(x,u) and min(y,v) <= p.y <= max(y,v))
            self.chosen[i] = hit or (add and self.chosen[i])
            self.count += Int(self.chosen[i])

    def begin(mut self):
        self._before.clear()
        for i in range(self.path.count()):
            var p = self.path._knots[i]
            self._before.append(InkVertex(p.x,p.y,0))

    def sculpt(mut self, at: Int):
        self.begin()
        self._weights.clear()
        for i in range(self.path.count()):
            self._weights.append(Float64(0 if i == at else -1))
        # Traverse exactly the connected run on either side of the grip.
        # On a ring the second walk improves the first until they meet.
        for backwards in range(2):
            var i = at
            var distance: Float64 = 0
            for _ in range(self.path.count()-1):
                if not self.path.closed and (i == 0 if backwards else i+1 == self.path.count()):
                    break
                var j = self.path.previous_index(i) if backwards else self.path.next_index(i)
                if j == at or not self.chosen[j]:
                    break
                distance += _edge_length(self.path,j if backwards else i)
                if self._weights[j] >= 0 and self._weights[j] <= distance:
                    break
                self._weights[j] = distance
                i = j
        var far: Float64 = 0
        for i in range(self.path.count()):
            far = max(far,self._weights[i])
        for i in range(self.path.count()):
            var d = self._weights[i]
            var w: Float64 = 0
            if d == 0:
                w = 1
            elif d > 0 and d < far:
                var t = 1-d/far
                w = t*t*(3-2*t)
            self._weights[i] = w

    def translate(mut self, source: BezierPath, dx: Float64, dy: Float64,
                  sculpting: Bool = False, pressure: Float64 = 0.5) raises:
        if len(self._before) != self.path.count():
            raise Error("Missing drag origin")
        for i in range(self.path.count()):
            if self.chosen[i]:
                var p = self._before[i]
                var weight: Float64 = 1
                if sculpting:
                    var w = self._weights[i]
                    # At half pressure use the smooth taper unchanged. Both
                    # extremes leave the grip and pinned ends exact.
                    weight = w+(2*pressure-1)*w*(1-w)
                self.path._knots[i] = at_position(self.basis(source,i),p.x+weight*dx,p.y+weight*dy)
        self.path.revision += 1

    def average(mut self, source: BezierPath, horizontal: Bool, vertical: Bool) raises:
        if self.count < 2:
            return
        self.begin()
        # Compute the mean from offsets to the first point so an aligned
        # row, including a fractional coordinate, remains an exact no-op.
        var n = 0
        var x: Float64 = 0
        var y: Float64 = 0
        var dx: Float64 = 0
        var dy: Float64 = 0
        for i in range(self.path.count()):
            if self.chosen[i]:
                var p = self._before[i]
                if not n:
                    x = p.x
                    y = p.y
                dx += p.x-x
                dy += p.y-y
                n += 1
        x += dx/Float64(n)
        y += dy/Float64(n)
        for i in range(self.path.count()):
            if self.chosen[i]:
                var p = self._before[i]
                self.path._knots[i] = at_position(self.basis(source,i),x if horizontal else p.x,y if vertical else p.y)
        self.path.revision += 1

    def arrange(mut self, source: BezierPath, vertical: Bool, kind: Alignment) raises:
        var space = kind == Alignment.CENTERS
        if self.count < (3 if space else 2):
            return
        self.begin()
        var anchors = List[Int](capacity=self.count)
        var positions = List[Span](capacity=self.count)
        for i in range(self.path.count()):
            if self.chosen[i]:
                var p = self._before[i]
                var v = p.y if vertical else p.x
                anchors.append(i)
                positions.append(Span(v,v))
        var order = ordered(positions)
        var start = positions[order[0]].lo
        var stop = positions[order[self.count-1]].lo
        for rank in range(self.count):
            var i = anchors[order[rank]]
            var p = self._before[i]
            var target = stop if kind == Alignment.END else start
            if space:
                if rank == 0 or rank == self.count-1:
                    continue
                target = start+(stop-start)*Float64(rank)/Float64(self.count-1)
            self.path._knots[i] = at_position(self.basis(source,i),p.x if vertical else target,
                                              target if vertical else p.y)
        self.path.revision += 1

    def finish(mut self, book: Studio, slot: Int, cancel: Bool = False) raises:
        ref source = book.curves[Int(book.marks[slot].curve)]
        if len(self._before) != self.path.count():
            raise Error("Missing point edit")
        var accepted = False
        if not cancel:
            var paint = book.path_paint(slot)
            try:
                _ = measure_curve(self.path,paint.width,paint.filled,paint.outline)
                accepted = True
            except:
                pass
        if not accepted:
            self.translate(source,0,0)
        self._before.clear()
        if not accepted and not cancel:
            raise Error("Cannot collapse or overstretch this path")
        self.recount(source)


def _map_knot(k: BezierKnot, matrix: Affine) raises -> BezierKnot:
    if matrix.identity():
        return k
    var q = matrix.point(k.x,k.y)
    var a = matrix.point(k.in_x,k.in_y)
    var b = matrix.point(k.out_x,k.out_y)
    var p = BezierKnot(q.x,q.y,a.x,a.y,b.x,b.y,k.outgoing,k.loop)
    if not p.valid():
        raise Error("Point outside drawing range")
    return p


struct AnchorTransform(Movable):
    """One nested preview. The selection stays fixed until Back or Set."""
    var before: List[BezierKnot]
    var center: InkVertex
    var pivot: InkVertex
    var degrees: Int
    var percent: Int
    var flip_x: Bool
    var flip_y: Bool
    var ready: Bool

    def __init__(out self, draft: AnchorSet) raises:
        if not draft.count:
            raise Error("Select an anchor")
        self.before = draft.path._knots.copy()
        var x: Float64 = 1e12
        var y: Float64 = 1e12
        var u = -x
        var v = -y
        for i in range(len(self.before)):
            if draft.chosen[i]:
                var k = self.before[i]
                x = min(x,k.x)
                y = min(y,k.y)
                u = max(u,k.x)
                v = max(v,k.y)
        self.center = InkVertex((x+u)/2,(y+v)/2,0)
        self.pivot = self.center
        self.degrees = 0
        self.percent = 100
        self.flip_x = False
        self.flip_y = False
        self.ready = False

    def restore(self, mut draft: AnchorSet):
        for i in range(len(self.before)):
            draft.path._knots[i] = self.before[i]
        draft.path.revision += 1

    def preview(mut self, mut draft: AnchorSet, book: Studio, slot: Int) raises:
        self.ready = False
        try:
            var axes = Axes(Float64(-1 if self.flip_x else 1),Float64(-1 if self.flip_y else 1),0,False)
            var matrix = Affine(Float64(self.degrees),Float64(self.percent)/100,
                                self.pivot.x,self.pivot.y,WidthPolicy.KEEP,axes=axes)
            for i in range(len(self.before)):
                if draft.chosen[i]:
                    draft.path._knots[i] = _map_knot(self.before[i],matrix)
            draft.path.revision += 1
            if draft.path._knots == self.before:
                return
            var paint = book.path_paint(slot)
            _ = measure_curve(draft.path,paint.width,paint.filled,paint.outline)
            self.ready = True
        except:
            self.restore(draft)
            raise Error("Invalid point transform")

    def accept(self, mut draft: AnchorSet, source: BezierPath):
        if self.ready:
            draft._basis = draft.path._knots.copy()
            draft.recount(source)
