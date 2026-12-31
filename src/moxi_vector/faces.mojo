"""Selectable planar regions of a two-path overlay, in front-object coordinates.

Only retain directed edges with paint on their left. A shared inside seam
has a twin. A border has none. Traversal follows the leftmost continuation.
Removing both directions of a selected seam joins adjacent regions.
"""
from std.math import atan2
from .ink import InkVertex
from .fill import contour_winding
from .predicates import point_on_segment
from .polygon import _turn, _validate, _same, polygon_points
from .contours import shifted
from .boolean import BooleanOp, _region, validate_boundary, Overlay, split_overlay, _inside, _empty_links, _keep, boundary_path
from .curve_mix import CurveSources
from .boolean import MAX_BOOLEAN_VERTICES, _nesting
from .bezier import BezierPath

comptime MAX_FACES = 64
comptime MAX_SPLIT_KNOTS = 4*MAX_BOOLEAN_VERTICES


@fieldwise_init
struct Side(ImplicitlyCopyable):
    var a: Int
    var b: Int
    var twin: Int
    var face: Int


def _emit(mut sides: List[Side], graph: Overlay, links: List[Int], other: List[Int],
          opposite: List[List[InkVertex]], second: Bool) raises:
    for i in range(len(links)):
        var j = links[i]
        if j < 0:
            continue
        var shared = other[i] == j or other[j] == i
        if second and shared:
            continue
        var inside = other[j] == i if shared else _inside(graph.pool[i],graph.pool[j],opposite)
        var k = len(sides)
        sides.append(Side(i,j,k+1 if inside else -1,-1))
        if inside:
            sides.append(Side(j,i,k,-1))


def _next(pool: List[InkVertex], sides: List[Side], outgoing: List[Int], edge: Int) raises -> Int:
    var a = pool[sides[edge].a]
    var b = pool[sides[edge].b]
    var result = -1
    var best: Float64 = -4
    for k in outgoing:
        if k == sides[edge].twin:
            continue
        var c = pool[sides[k].b]
        var angle = atan2((b.x-a.x)*(c.y-b.y)-(b.y-a.y)*(c.x-b.x),
                          (b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y))
        if abs(angle-best) < 1e-12:
            raise Error("Ambiguous branch")
        if angle > best:
            best = angle
            result = k
    if result < 0:
        raise Error("Open region")
    return result


def _enters(loop: List[InkVertex], p: InkVertex, q: InkVertex) -> Bool:
    # For either winding, paint is on the left of each directed edge.
    # A strict crossing visits both sides, even if both samples miss paint.
    var a = loop[len(loop)-1]
    var count = len(loop)
    for i in range(count):
        var b = loop[i]
        # A diagonal may pass precisely through two vertices. Test whether
        # either direction enters the open interior wedge at a touched node.
        if point_on_segment(p.x,p.y,q.x,q.y,b.x,b.y):
            var c = loop[(i+1)%count]
            var convex = _turn(a,b,c) >= 0
            for j in range(2):
                var t = p if j == 0 else q
                var left = _turn(a,b,t) > 0
                var right = _turn(b,c,t) > 0
                if (left and right) or (not convex and (left or right)):
                    return True
        if point_on_segment(a.x,a.y,b.x,b.y,p.x,p.y):
            if not _same(a,p) and not _same(b,p) and _turn(a,b,q) > 0:
                return True
        if point_on_segment(a.x,a.y,b.x,b.y,q.x,q.y):
            if not _same(a,q) and not _same(b,q) and _turn(a,b,p) > 0:
                return True
        if (_turn(a,b,p)*_turn(a,b,q) < 0 and _turn(p,q,a)*_turn(p,q,b) < 0):
            return True
        a = b
    return False


def _hit(outer: List[InkVertex], holes: List[List[InkVertex]], p: InkVertex, q: InkVertex) -> Bool:
    # A seam tap belongs to neither side. For a drag starting outside,
    # entry can occur on *any* boundary, including a concave hole.
    var inside = contour_winding(outer,p.x,p.y)[0] != 0
    if inside:
        for hole in holes:
            var winding, boundary = contour_winding(hole,p.x,p.y)
            if winding or boundary:
                inside = False
                break
    if inside or _same(p,q):
        return inside
    if _enters(outer,p,q):
        return True
    for hole in holes:
        if _enters(hole,p,q):
            return True
    return False


def _owner(loops: List[List[InkVertex]], p: InkVertex) raises -> Int:
    # The reverse outline of a disconnected component borders the smallest
    # enclosing face. Its own positive twin has p on its edge (winding 0).
    var owner = -1
    for i in range(len(loops)):
        if not contour_winding(loops[i],p.x,p.y)[0]:
            continue
        var v = loops[i][0]
        if owner < 0 or contour_winding(loops[owner],v.x,v.y)[0]:
            owner = i
    if owner < 0:
        raise Error("Missing outer region")
    return owner


struct Faces(Movable):
    var pool: List[InkVertex]
    var sides: List[Side]
    var loops: List[List[InkVertex]]
    var holes: List[List[List[InkVertex]]]
    var sources: CurveSources

    def __init__(out self, front: BezierPath, back: BezierPath, dx: Float64, dy: Float64,
                 tolerance: Float64 = 0, curves: Bool = False) raises:
        var sources = CurveSources()
        var graph = (sources.trace(front,back,dx,dy,tolerance) if curves
                     else split_overlay(front,back,dx,dy,tolerance))
        var sides = List[Side]()
        _emit(sides,graph,graph.first,graph.second,graph.b,False)
        _emit(sides,graph,graph.second,graph.first,graph.a,True)
        var from_node = List[List[Int]]()
        for _ in range(len(graph.pool)):
            from_node.append(List[Int]())
        for i in range(len(sides)):
            from_node[sides[i].a].append(i)
        var loops = List[List[InkVertex]]()
        var holes = List[List[List[InkVertex]]]()
        var reverse = List[List[InkVertex]]()
        var owners = List[Int]()
        for i in range(len(sides)):
            if sides[i].face >= 0:
                continue
            var loop = List[InkVertex]()
            var k = i
            while True:
                if sides[k].face >= 0:
                    raise Error("Ambiguous region")
                sides[k].face = len(owners)
                loop.append(graph.pool[sides[k].a])
                k = _next(graph.pool,sides,from_node[sides[k].b],k)
                if k == i:
                    break
            if _validate(loop) < 0:
                owners.append(-1)
                reverse.append(loop^)
            else:
                if len(loops) >= MAX_FACES:
                    raise Error("More than 64 regions")
                owners.append(len(loops))
                loops.append(loop^)
                holes.append(List[List[InkVertex]]())
        # Tracing order is arbitrary. Resolve all owners before relabelling
        # the sides so merge() can cancel a seam in either direction.
        var index = 0
        for i in range(len(owners)):
            if owners[i] < 0:
                var owner = _owner(loops,reverse[index][0])
                owners[i] = owner
                var ring = List[InkVertex]()
                swap(ring,reverse[index])
                holes[owner].append(ring^)
                index += 1
        for i in range(len(sides)):
            sides[i].face = owners[sides[i].face]
        self.holes = holes^
        self.pool = List[InkVertex]()
        swap(self.pool,graph.pool)
        self.sides = sides^
        self.loops = loops^
        self.sources = sources^

    def retains_curves(self) -> Bool:
        return len(self.sources.sources) > 0

    @staticmethod
    def bit(i: Int) -> UInt64:
        return UInt64(1) << UInt64(i)

    def sweep(self, selected: UInt64, p: InkVertex, q: InkVertex, remove: Bool) -> UInt64:
        var mask = selected
        for i in range(len(self.loops)):
            var bit = Self.bit(i)
            if ((mask & bit) != 0) == remove and _hit(self.loops[i],self.holes[i],p,q):
                mask = mask ^ bit
        return mask

    def merge(self, mask: UInt64) raises -> BezierPath:
        var result = _empty_links(len(self.pool))
        var incoming = _empty_links(len(self.pool))
        for e in self.sides:
            if (mask & Self.bit(e.face)) == 0:
                continue
            if e.twin >= 0 and (mask & Self.bit(self.sides[e.twin].face)) != 0:
                continue
            _keep(result,incoming,e.a,e.b)
        if self.retains_curves():
            return self.sources.restore(boundary_path(self.pool,result,incoming,True))
        return boundary_path(self.pool,result,incoming)


def _pieces(mut pieces: List[BezierPath], var path: BezierPath) raises:
    if not path.count():
        return
    if not path.compound():
        pieces.append(path^)
        return
    # The normalized region alternates islands and holes. Assign each hole
    # only to the island one level above it, independent of traversal order.
    var rings = List[List[InkVertex]]()
    var starts = List[Int]()
    var start = 0
    while start < path.count():
        starts.append(start)
        var ring = path.contour(start)
        rings.append(polygon_points(ring,0,0))
        start += ring.count()
    starts.append(start)
    var depth = List[Int]()
    _ = _nesting(rings,depth)
    var islands = 0
    for d in depth:
        islands += Int(d%2 == 0)
    if islands == 1:
        # Preserve even a hole-first order. Saved node edits address the
        # original Divide result by index, including old containment cuts.
        pieces.append(path^)
        return
    for i in range(len(rings)):
        if depth[i]%2:
            continue
        var island = path.contour(starts[i])
        for j in range(len(rings)):
            if depth[j] != depth[i]+1:
                continue
            var p = rings[j][0]
            if contour_winding(rings[i],p.x,p.y)[0]:
                if not island.compound():
                    island.close_loop(0)
                for k in range(starts[j],starts[j+1]):
                    island.append_knot(path._knots[k])
        island.validate_loops()
        pieces.append(island^)


struct Division(Movable):
    """Independent pieces in each source object's local paint coordinates."""
    var front: List[BezierPath]
    var back: List[BezierPath]

    def __init__(out self):
        self.front = List[BezierPath]()
        self.back = List[BezierPath]()

    def validate(self) raises:
        if not len(self.front) or not 2 <= len(self.front)+len(self.back) <= MAX_FACES:
            raise Error("Invalid division count")
        var total = 0
        for side in range(2):
            ref pieces = self.front if side == 0 else self.back
            for i in range(len(pieces)):
                ref p = pieces[i]
                total += p.count()
                if total > MAX_SPLIT_KNOTS or not p.closed or p.even_odd or p.count() < 2:
                    raise Error("Invalid division boundary")

    def __init__(out self, front: BezierPath, back: BezierPath, dx: Float64, dy: Float64,
                 tolerance: Float64 = 0, curves: Bool = False) raises:
        var sources = CurveSources()
        var graph = sources.trace(front,back,dx,dy) if curves else split_overlay(front,back,dx,dy,tolerance)
        var common = BezierPath()
        var upper = BezierPath()
        var lower = BezierPath()
        _ = _region(graph,BooleanOp.INTERSECT,common,retain=curves)
        if not common.count():
            raise Error("No overlapping area")
        _ = _region(graph,BooleanOp.MINUS_FRONT,upper,retain=curves)
        _ = _region(graph,BooleanOp.MINUS_FRONT,lower,True,curves)
        if not upper.count() and not lower.count():
            raise Error("Identical areas")
        # The overlay is relative to the upper path. Moving lower pieces
        # back lets them reuse the original gradient and placement exactly.
        if not curves and lower.count() and (dx != 0 or dy != 0):
            for i in range(lower.count()):
                lower._knots[i] = shifted(lower._knots[i],-dx,-dy)
            validate_boundary(lower)
        self.front = List[BezierPath]()
        self.back = List[BezierPath]()
        _pieces(self.front,common^)
        _pieces(self.front,upper^)
        _pieces(self.back,lower^)
        if curves:
            # Use the proxy coordinates through island extraction. Both sides
            # of a seam now reference exactly the same original parameter cut.
            for side in range(2):
                ref pieces = self.front if side == 0 else self.back
                for i in range(len(pieces)):
                    var path = sources.restore(pieces[i])
                    if side == 1 and (dx != 0 or dy != 0):
                        for j in range(path.count()):
                            path._knots[j] = shifted(path._knots[j],-dx,-dy)
                    pieces[i] = path^
        self.validate()
