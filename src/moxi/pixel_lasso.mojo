"""Bounded polygon coverage for freehand selections and compound paths.

Split at vertex heights and edge crossings. Within each horizontal band,
ordered pairs of edges enclose disjoint trapezoids. Integrate only the
bands touched by the filter window, independent of the layer dimensions.
"""
from std.collections import List, Optional
from std.memory import ArcPointer, Pointer
from std.utils import StaticTuple
from std.math import isfinite


comptime MASK_SPAN = 64
comptime MaskRow = StaticTuple[UInt8,MASK_SPAN]
comptime MAX_LASSO_POINTS = 1024
comptime _MAX_LEVELS = 2048
comptime _MAX_PIECES = 4096
comptime _LIMIT = 16_777_216


@fieldwise_init
struct PixelVertex(ImplicitlyCopyable, Equatable):
    var x: Float64
    var y: Float64


@fieldwise_init
struct _Edge(ImplicitlyCopyable):
    var a: PixelVertex
    var b: PixelVertex
    var direction: Int

    def at(self, y: Float64) -> Float64:
        if y == self.a.y:
            return self.a.x
        if y == self.b.y:
            return self.b.x
        return self.a.x+(self.b.x-self.a.x)*((y-self.a.y)/(self.b.y-self.a.y))


@fieldwise_init
struct _Side(ImplicitlyCopyable):
    var start: Float64
    var end: Float64


@fieldwise_init
struct _Hit(ImplicitlyCopyable):
    var side: _Side
    var direction: Int

    def key(self) -> Float64:
        return self.side.start+self.side.end


def _quantize(area: Float64, span: Float64) -> UInt8:
    # Fused arithmetic can put an exact half step on opposite sides of
    # the rounding boundary in scalar and row loops. Favor half-up within
    # one billionth of a coverage step.
    var value = max(0.0,min(255.0,area*255/(span*span)))
    return UInt8(Int(value+0.5+1e-9))


def _width(a: Float64, b: Float64, span: Float64) -> Float64:
    """Mean of a linear ramp clipped to [0, span] over a unit interval."""
    var lo = min(a,b)
    var hi = max(a,b)
    if hi <= 0:
        return 0
    if lo >= span:
        return span
    if lo >= 0 and hi <= span:
        return (lo+hi)*0.5
    var x = max(lo,0.0)
    var y = min(hi,span)
    return ((x+y)*0.5*(y-x)+span*max(0.0,hi-span))/(hi-lo)


@fieldwise_init
struct _Piece(ImplicitlyCopyable):
    var top: Float64
    var bottom: Float64
    var left: _Side
    var right: _Side

    def area(self, x: Float64, y: Float64, span: Float64) -> Float64:
        if max(self.right.start,self.right.end) <= x or min(self.left.start,self.left.end) >= x+span:
            return 0
        var start = max(y,self.top)
        var end = min(y+span,self.bottom)
        if max(self.left.start,self.left.end) <= x and min(self.right.start,self.right.end) >= x+span:
            return (end-start)*span
        var t0 = (start-self.top)/(self.bottom-self.top)
        var t1 = (end-self.top)/(self.bottom-self.top)
        var dl = self.left.end-self.left.start
        var dr = self.right.end-self.right.start
        var a = self.left.start-x
        var b = self.right.start-x
        return (end-start)*(_width(b+t0*dr,b+t1*dr,span)-_width(a+t0*dl,a+t1*dl,span))


def _level(mut levels: List[Float64], y: Float64) raises:
    var lo = 0
    var hi = len(levels)
    while lo < hi:
        var mid = (lo+hi)//2
        if levels[mid] < y:
            lo = mid+1
        else:
            hi = mid
    if lo < len(levels) and levels[lo] == y:
        return
    if len(levels) == _MAX_LEVELS:
        raise Error("Too many selection crossings")
    levels.insert(lo,y)


def _crossings(edges: List[_Edge], mut levels: List[Float64]) raises:
    for i in range(len(edges)):
        var a = edges[i]
        for j in range(i):
            var b = edges[j]
            var top = max(a.a.y,b.a.y)
            var bottom = min(a.b.y,b.b.y)
            if top >= bottom:
                continue
            var p = a.at(top)-b.at(top)
            var q = a.at(bottom)-b.at(bottom)
            if (p < 0 and q > 0) or (p > 0 and q < 0):
                _level(levels,top+(bottom-top)*(p/(p-q)))


def _split(points: List[PixelVertex], ends: List[Int], even_odd: Bool) raises -> List[_Piece]:
    var levels = List[Float64]()
    var edges = List[_Edge]()
    var start = 0
    for end in ends:
        if end < start+3 or end > len(points):
            raise Error("Invalid selection contour")
        var prev = points[end-1]
        for i in range(start,end):
            var vertex = points[i]
            _level(levels,vertex.y)
            if prev.y < vertex.y:
                edges.append(_Edge(prev,vertex,1))
            elif prev.y > vertex.y:
                edges.append(_Edge(vertex,prev,-1))
            prev = vertex
        start = end
    if start != len(points):
        raise Error("Incomplete selection outline")
    _crossings(edges,levels)
    var pieces = List[_Piece]()
    var hits = List[_Hit]()
    var work = 0
    for i in range(1,len(levels)):
        var top = levels[i-1]
        var bottom = levels[i]
        hits.clear()
        for edge in edges:
            if edge.a.y >= bottom or edge.b.y <= top:
                continue
            # Nested nonzero contours can contribute many crossings but
            # just one filled interval. Bound the sort work independently.
            work += 1
            if work > 4*_MAX_PIECES:
                raise Error("Selection outline is too complex")
            var hit = _Hit(_Side(edge.at(top),edge.at(bottom)),edge.direction)
            var index = len(hits)
            while index > 0 and hits[index-1].key() > hit.key():
                index -= 1
            hits.insert(index,hit)
        var winding = 0
        var left = _Side(0,0)
        for hit in hits:
            if winding == 0:
                left = hit.side
            winding = (1-winding) if even_odd else winding+hit.direction
            if winding == 0 and (left.start != hit.side.start or left.end != hit.side.end):
                if len(pieces) == _MAX_PIECES:
                    raise Error("Selection outline is too complex")
                pieces.append(_Piece(top,bottom,left,hit.side))
        if winding != 0:
            raise Error("Unbalanced selection outline")
    if not len(pieces):
        raise Error("Draw a selection with an interior")
    return pieces^


struct PixelLasso(Movable):
    var _points: List[PixelVertex]
    var _ends: List[Int]
    var _even_odd: Bool
    var _pieces: List[_Piece]
    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64

    def __init__(out self, points: List[PixelVertex], ends: List[Int] = List[Int](),
                 even_odd: Bool = True) raises:
        if len(points) < 3 or len(points) > MAX_LASSO_POINTS:
            raise Error("Invalid selection point count")
        var lo = points[0]
        var hi = lo
        for point in points:
            if (not isfinite(point.x) or not isfinite(point.y)
                    or abs(point.x) > _LIMIT or abs(point.y) > _LIMIT):
                raise Error("Invalid selection point")
            lo.x = min(lo.x,point.x)
            lo.y = min(lo.y,point.y)
            hi.x = max(hi.x,point.x)
            hi.y = max(hi.y,point.y)
        if len(ends) > len(points)//3:
            raise Error("Too many selection contours")
        self._ends = ends.copy() if len(ends) else [len(points)]
        self._even_odd = even_odd
        self._pieces = _split(points,self._ends,even_odd)
        self._points = points.copy()
        self.left = lo.x
        self.top = lo.y
        self.right = hi.x
        self.bottom = hi.y

    def count(self) -> Int:
        return len(self._points)

    def point(self, index: Int) -> PixelVertex:
        return self._points[index]

    def _first(self, top: Float64) -> Int:
        var lo = 0
        var hi = len(self._pieces)
        while lo < hi:
            var mid = (lo+hi)//2
            if self._pieces[mid].bottom <= top:
                lo = mid+1
            else:
                hi = mid
        return lo

    def uniform(self, x: Float64, y: Float64, right: Float64, bottom: Float64) -> Int:
        """Reject disjoint boxes, or prove coverage up to every band boundary."""
        var covered = y
        var touches = False
        for i in range(self._first(y),len(self._pieces)):
            ref part = self._pieces[i]
            if part.top >= bottom:
                break
            var t0 = (max(y,part.top)-part.top)/(part.bottom-part.top)
            var t1 = (min(bottom,part.bottom)-part.top)/(part.bottom-part.top)
            var dl = part.left.end-part.left.start
            var dr = part.right.end-part.right.start
            var l0 = part.left.start+t0*dl
            var l1 = part.left.start+t1*dl
            var r0 = part.right.start+t0*dr
            var r1 = part.right.start+t1*dr
            if min(l0,l1) >= right or max(r0,r1) <= x:
                continue
            touches = True
            if part.top <= covered and max(l0,l1) <= x and min(r0,r1) >= right:
                covered = part.bottom
                if covered >= bottom:
                    return 255
        return -1 if touches else 0

    def _row(self, x: Float64, y: Float64, span: Float64, n: Int, mut values: MaskRow):
        """Reuse the same band search and fully covered strips across a row."""
        var area = StaticTuple[Float64,MASK_SPAN](0)
        var end = x+Float64(n-1)+span
        for i in range(self._first(y),len(self._pieces)):
            ref part = self._pieces[i]
            if part.top >= y+span:
                break
            if max(part.right.start,part.right.end) <= x or min(part.left.start,part.left.end) >= end:
                continue
            if max(part.left.start,part.left.end) <= x and min(part.right.start,part.right.end) >= end:
                var full = (min(y+span,part.bottom)-max(y,part.top))*span
                for j in range(n):
                    area[j] += full
            else:
                for j in range(n):
                    area[j] += part.area(x+Float64(j),y,span)
        for j in range(n):
            values[j] = _quantize(area[j],span)

    def coverage(self, x: Float64, y: Float64, span: Float64) -> UInt8:
        var area = Float64(0)
        for i in range(self._first(y),len(self._pieces)):
            ref part = self._pieces[i]
            if part.top >= y+span:
                break
            area += part.area(x,y,span)
        return _quantize(area,span)


struct LassoRef(ImplicitlyCopyable, Equatable):
    """Share immutable pieces between selections, previews and layer origins."""
    var _shape: Optional[ArcPointer[PixelLasso]]
    var _dx: Int
    var _dy: Int

    def __init__(out self):
        self._shape = None
        self._dx = 0
        self._dy = 0

    def __init__(out self, var shape: PixelLasso):
        self._shape = Optional(ArcPointer(shape^))
        self._dx = 0
        self._dy = 0

    def __eq__(self, other: Self) -> Bool:
        if not self._shape or not other._shape:
            return Bool(self._shape) == Bool(other._shape)
        if self._dx != other._dx or self._dy != other._dy:
            return False
        ref a = self._shape.value()[]
        ref b = other._shape.value()[]
        return (Pointer(to=a) == Pointer(to=b) or
                (a._even_odd == b._even_odd and a._ends == b._ends and a._points == b._points))

    def contour_count(self) -> Int:
        return len(self._shape.value()[]._ends) if self._shape else 0

    def contour_end(self, index: Int) -> Int:
        return self._shape.value()[]._ends[index]

    def count(self) -> Int:
        return self._shape.value()[].count() if self._shape else 0

    def pieces(self) -> Int:
        return len(self._shape.value()[]._pieces) if self._shape else 0

    def point(self, index: Int) -> PixelVertex:
        var p = self._shape.value()[].point(index)
        return PixelVertex(p.x-Float64(self._dx),p.y-Float64(self._dy))

    def translate(mut self, x: Int, y: Int):
        if self._shape:
            self._dx += x
            self._dy += y

    def uniform(self, left: Float64, top: Float64, right: Float64, bottom: Float64) -> Int:
        return self._shape.value()[].uniform(left+Float64(self._dx),top+Float64(self._dy),
                                             right+Float64(self._dx),bottom+Float64(self._dy))

    def _row(self, x: Int, y: Int, radius: Int, n: Int, mut values: MaskRow):
        self._shape.value()[]._row(Float64(x)+Float64(self._dx)-Float64(radius),
                                   Float64(y)+Float64(self._dy)-Float64(radius),
                                   2*Float64(radius)+1,n,values)

    def coverage(self, x: Float64, y: Float64, span: Float64) -> UInt8:
        return self._shape.value()[].coverage(x+Float64(self._dx),y+Float64(self._dy),span)
