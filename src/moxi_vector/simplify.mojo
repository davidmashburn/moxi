"""Coarsen disjoint pairs incrementally. The caller owns the preview."""
from std.math import isfinite
from .bezier import BezierPath, _distance
from .ink import InkVertex
from .refit import try_refit


struct NodeBrush(Movable):
    """Add anchors touched by a swept disk in source coordinates."""
    var selected: List[Bool]
    var count: Int

    def __init__(out self, size: Int):
        self.selected = List[Bool](length=size,fill=False)
        self.count = 0

    def sweep(mut self, source: BezierPath, a: InkVertex, b: InkVertex, radius: Float64):
        var brush = _Sweep(a,b,radius)
        if source.count() == len(self.selected) and radius > 0:
            for i in range(1,source.count()-1):
                ref k = source._knots[i]
                self._include(brush,i,k.x,k.y)

    def sweep(mut self, source: List[InkVertex], a: InkVertex, b: InkVertex, radius: Float64):
        var brush = _Sweep(a,b,radius)
        if len(source) == len(self.selected) and radius > 0:
            for i in range(1,len(source)-1):
                self._include(brush,i,source[i].x,source[i].y)

    def _include(mut self, brush: _Sweep, i: Int, x: Float64, y: Float64):
        if (not self.selected[i] and brush.left <= x <= brush.right and brush.top <= y <= brush.bottom
                and _distance(InkVertex(x,y,0),brush.a,brush.b) <= brush.radius):
            self.selected[i] = True
            self.count += 1


struct _Sweep(ImplicitlyCopyable):
    var a: InkVertex
    var b: InkVertex
    var radius: Float64
    var left: Float64
    var right: Float64
    var top: Float64
    var bottom: Float64

    def __init__(out self, a: InkVertex, b: InkVertex, radius: Float64):
        self.a = a
        self.b = b
        self.radius = radius
        self.left = min(a.x,b.x)-radius
        self.right = max(a.x,b.x)+radius
        self.top = min(a.y,b.y)-radius
        self.bottom = max(a.y,b.y)+radius


struct Simplifier(Movable):
    var path: BezierPath
    var _next: BezierPath
    var _selected: List[Bool]
    var _kept: List[Bool]
    var _index: Int
    var _pass_error: Float64
    var error: Float64
    var tolerance: Float64
    var original: Int
    var passes: Int
    var done: Bool

    def __init__(out self, source: BezierPath, tolerance: Float64, selected: List[Bool] = List[Bool]()) raises:
        if source.compound() or not 2 <= source.count() <= 4096 or not isfinite(tolerance) or tolerance <= 0 or tolerance > 1e12:
            raise Error("Invalid simplify request")
        if len(selected) and len(selected) != source.count():
            raise Error("Stale simplify region")
        self._selected = selected.copy()
        self._kept = List[Bool](capacity=len(selected))
        self.original = source.count()
        self.path = BezierPath(source.max_knots)
        self.path._knots = source._knots.copy()
        self.path.closed = source.closed
        self.path.even_odd = source.even_odd
        self.path.revision = source.revision
        self.tolerance = tolerance
        self.error = 0
        self.passes = 0
        self.done = False
        self._next = BezierPath(source.max_knots)
        self._index = 1
        self._pass_error = 0
        self._start()

    def _start(mut self):
        self._index = 1
        self._pass_error = 0
        if len(self._selected):
            self._kept.clear()
            self._kept.append(False)
        self._next._knots.clear()
        self._next.closed = self.path.closed
        self._next.even_odd = self.path.even_odd
        self._next.revision = self.path.revision+1
        self._next._knots.append(self.path._knots[0])

    def advance(mut self, budget: Int = 128) -> Bool:
        # Keep the two seam anchors fixed. Nonoverlapping replacements can
        # share an endpoint because they update opposite handles of that node.
        for _ in range(budget):
            if self.done:
                break
            var n = self.path.count()
            var i = self._index
            if i >= n-1:
                if i == n-1:
                    if len(self._selected):
                        self._kept.append(False)
                    self._next._knots.append(self.path._knots[i])
                self.passes += 1
                if self._next.count() == n:
                    self.done = True
                    break
                swap(self._selected,self._kept)
                swap(self.path,self._next)
                # Within one pass use the worst replacement. Across passes
                # add the bounds, since later fits can cover earlier edits.
                self.error += self._pass_error
                self.done = self.passes >= 12 or self.error >= self.tolerance or self.path.count() <= (3 if self.path.closed else 2)
                if not self.done:
                    self._start()
                continue
            var error = Float64(0)
            if ((not len(self._selected) or self._selected[i])
                    and (not self.path.closed or self._next.count()+n-i > 3)):
                var fit = try_refit(self.path,i,self.tolerance-self.error,error)
                if fit:
                    var handles = fit.value().b
                    ref left = self._next._knots[self._next.count()-1]
                    left.out_x = handles.out_x
                    left.out_y = handles.out_y
                    left.outgoing = handles.outgoing
                    var right = self.path._knots[i+1]
                    right.in_x = handles.in_x
                    right.in_y = handles.in_y
                    if len(self._selected):
                        self._kept.append(self._selected[i+1])
                    self._next._knots.append(right)
                    self._pass_error = max(self._pass_error,error)
                    self._index += 2
                    continue
            if len(self._selected):
                self._kept.append(self._selected[i])
            self._next._knots.append(self.path._knots[i])
            self._index += 1
        return self.done
