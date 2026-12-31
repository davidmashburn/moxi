"""Bounded boundary overlay of two filled paths with simple rings.

Normalize each paint boundary so the interior is on the left. Split at *shared*
vertices, including the ends of coincident intervals. Each directed fragment
then has a unique classification. Retain every disjoint simple cycle, with holes wound backwards.
"""
from .bezier import BezierPath, BezierKind, flatten_bezier
from .polygon import _MIN_EDGE, _turn, _same, _validate, polygon_points
from .fill import contour_winding
from .predicates import segments_intersect, point_on_segment
from .ink import InkVertex

comptime MAX_BOOLEAN_INPUT = 256
comptime MAX_BOOLEAN_VERTICES = 512


@fieldwise_init
struct BooleanOp(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime UNION = Self(0)
    comptime INTERSECT = Self(1)
    comptime MINUS_FRONT = Self(2)
    comptime MINUS_BACK = Self(3)
    comptime EXCLUDE = Self(4)
    comptime DIVIDE = Self(5)


def curved(path: BezierPath) -> Bool:
    for k in path._knots:
        if k.outgoing == BezierKind.CUBIC:
            return True
    return False


def _linearize(path: BezierPath, tolerance: Float64) raises -> BezierPath:
    # The flattener repeats the first point for the closing edge.
    if not path.closed or not 1e-7 <= tolerance <= 1e4:
        raise Error("Choose a closed path and valid precision")
    var points = flatten_bezier(path,tolerance,1,1,MAX_BOOLEAN_INPUT+1)
    var result = BezierPath(MAX_BOOLEAN_INPUT)
    for i in range(len(points)-1):
        if i == 0 or not _same(points[i],points[i-1]):
            result.append_line(points[i].x,points[i].y)
    result.set_closed(True)
    return result^


def _nesting(rings: List[List[InkVertex]], mut depth: List[Int]) raises -> List[Int]:
    """Winding immediately outside each ring, before changing any directions."""
    var outside = List[Int](capacity=len(rings))
    for i in range(len(rings)):
        ref a = rings[i]
        var winding = 0
        var containers = 0
        for j in range(len(rings)):
            if i == j:
                continue
            ref b = rings[j]
            if j < i:
                for m in range(len(a)):
                    for k in range(len(b)):
                        if segments_intersect(a[m],a[(m+1)%len(a)],b[k],b[(k+1)%len(b)]):
                            raise Error("Touching region outlines")
            var sign = contour_winding(b,a[0].x,a[0].y)[0]
            winding += sign
            containers += Int(sign != 0)
        outside.append(winding)
        depth.append(containers)
    return outside^


def _directions(raw: List[List[InkVertex]], even_odd: Bool) raises -> List[Int]:
    """Use each original loop forward (+1), backward (-1) or omit it (0)."""
    var signs = List[Int]()
    for ring in raw:
        signs.append(_validate(ring))
    var depth = List[Int]()
    var outside = _nesting(raw,depth)
    var directions = List[Int]()
    for i in range(len(raw)):
        var entering = outside[i] == 0
        if even_odd:
            entering = depth[i]%2 == 0
        elif not entering and outside[i]+signs[i] != 0:
            # The nonzero winding changes, but paint continues on both sides.
            directions.append(0)
            continue
        directions.append(1 if entering == (signs[i] > 0) else -1)
    return directions^


def _read_ring(path: BezierPath, dx: Float64, dy: Float64,
               tolerance: Float64, mut remaining: Int) raises -> List[InkVertex]:
    if tolerance:
        var proxy = _linearize(path,tolerance)
        remaining -= proxy.count()
        if remaining < 0:
            raise Error("Too many polygon vertices")
        return polygon_points(proxy,dx,dy)
    remaining -= path.count()
    if remaining < 0:
        raise Error("Too many polygon vertices")
    return polygon_points(path,dx,dy)


def _rings(path: BezierPath, dx: Float64, dy: Float64,
           tolerance: Float64, mut remaining: Int) raises -> List[List[InkVertex]]:
    path.validate_loops()
    var raw = List[List[InkVertex]]()
    if not path.compound():
        raw.append(_read_ring(path,dx,dy,tolerance,remaining))
    else:
        var start = 0
        while start < path.count():
            var loop = path.contour(start)
            raw.append(_read_ring(loop,dx,dy,tolerance,remaining))
            start += loop.count()
    var directions = _directions(raw,path.even_odd)
    var rings = List[List[InkVertex]]()
    for i in range(len(raw)):
        if not directions[i]:
            continue
        if directions[i] < 0:
            var n = len(raw[i])
            for k in range(n//2):
                var old = raw[i][k]
                raw[i][k] = raw[i][n-1-k]
                raw[i][n-1-k] = old
        var points = List[InkVertex]()
        swap(points,raw[i])
        rings.append(points^)
    return rings^


def _add_node(mut pool: List[InkVertex], p: InkVertex) raises -> Int:
    for i in range(len(pool)):
        if _same(p,pool[i]):
            return i
        if max(abs(p.x-pool[i].x),abs(p.y-pool[i].y)) <= _MIN_EDGE:
            raise Error("Ambiguous polygon contact")
    if len(pool) >= MAX_BOOLEAN_VERTICES:
        raise Error("Too many polygon intersections")
    pool.append(p)
    return len(pool)-1


def _ids(mut pool: List[InkVertex], points: List[InkVertex]) raises -> List[Int]:
    var ids = List[Int](capacity=len(points))
    for p in points:
        ids.append(_add_node(pool,p))
    return ids^


def _split(mut row: List[Int], pool: List[InkVertex], origin: InkVertex, node: Int):
    # Every entry is on this edge, so distance along its dominant coordinate
    # suffices. Skip identical endpoint events from neighboring edge pairs.
    var p = pool[node]
    var d = max(abs(p.x-origin.x),abs(p.y-origin.y))
    var i = 0
    while i < len(row):
        if row[i] == node:
            return
        var q = pool[row[i]]
        if d < max(abs(q.x-origin.x),abs(q.y-origin.y)):
            break
        i += 1
    row.append(node)
    for j in range(len(row)-1,i,-1):
        row[j] = row[j-1]
    row[i] = node


def _crossing(a: InkVertex, b: InkVertex, c: InkVertex, d: InkVertex) raises -> InkVertex:
    var ux = b.x-a.x
    var uy = b.y-a.y
    var vx = d.x-c.x
    var vy = d.y-c.y
    var det = ux*vy-uy*vx
    # A small angular error can move an editable anchor a long way along
    # nearly parallel edges even when both reconstructed points agree.
    # Scale the conditioning guard by the longer edge in document units.
    var length_a = max(abs(ux),abs(uy))
    var length_b = max(abs(vx),abs(vy))
    var guard = max(1e-10,4e-15*max(length_a,length_b)/_MIN_EDGE)
    if abs(det) <= guard*length_a*length_b:
        raise Error("Nearly parallel intersection")
    var t = ((c.x-a.x)*vy-(c.y-a.y)*vx)/det
    var u = ((c.x-a.x)*uy-(c.y-a.y)*ux)/det
    var p = InkVertex(a.x+t*ux,a.y+t*uy,0)
    if (not (t > 0 and t < 1 and u > 0 and u < 1)
            or max(abs(p.x-(c.x+u*vx)),abs(p.y-(c.y+u*vy))) > _MIN_EDGE*0.1):
        raise Error("Unstable intersection")
    return p


def _ring_edges(mut pool: List[InkVertex], rings: List[List[InkVertex]]) raises -> List[List[Int]]:
    var result = List[List[Int]]()
    for ring in rings:
        var ids = _ids(pool,ring)
        for i in range(len(ids)):
            var edge: List[Int] = [ids[i],ids[(i+1)%len(ids)]]
            result.append(edge^)
    return result^


def _split_pairs(mut pool: List[InkVertex], mut a_edges: List[List[Int]],
                 mut b_edges: List[List[Int]]) raises:
    # Splits insert interior nodes in order. The row endpoints still
    # identify the source edge, including the closing edge of each ring.
    for i in range(len(a_edges)):
        var ai = a_edges[i][0]
        var bi = a_edges[i][len(a_edges[i])-1]
        var a = pool[ai]
        var b = pool[bi]
        for j in range(len(b_edges)):
            var ci = b_edges[j][0]
            var di = b_edges[j][len(b_edges[j])-1]
            var c = pool[ci]
            var d = pool[di]
            if not segments_intersect(a,b,c,d):
                continue
            var contact = False
            if point_on_segment(a.x,a.y,b.x,b.y,c.x,c.y):
                _split(a_edges[i],pool,a,ci)
                contact = True
            if point_on_segment(a.x,a.y,b.x,b.y,d.x,d.y):
                _split(a_edges[i],pool,a,di)
                contact = True
            if point_on_segment(c.x,c.y,d.x,d.y,a.x,a.y):
                _split(b_edges[j],pool,c,ai)
                contact = True
            if point_on_segment(c.x,c.y,d.x,d.y,b.x,b.y):
                _split(b_edges[j],pool,c,bi)
                contact = True
            if not contact:
                var next_id = len(pool)
                var node = _add_node(pool,_crossing(a,b,c,d))
                if node != next_id:
                    raise Error("Unstable intersection at a vertex")
                _split(a_edges[i],pool,a,node)
                _split(b_edges[j],pool,c,node)


def _empty_links(n: Int) -> List[Int]:
    var links = List[Int](capacity=n)
    for _ in range(n):
        links.append(-1)
    return links^


def _links(edges: List[List[Int]], n: Int) raises -> List[Int]:
    var links = _empty_links(n)
    for row in edges:
        for i in range(len(row)-1):
            if links[row[i]] >= 0:
                raise Error("Ambiguous polygon branch")
            links[row[i]] = row[i+1]
    return links^


def _inside_ring(a: InkVertex, b: InkVertex, other: List[InkVertex]) raises -> Bool:
    var p = InkVertex((a.x+b.x)*0.5,(a.y+b.y)*0.5,0)
    var inside = False
    for i in range(len(other)):
        var c = other[i]
        var d = other[(i+1)%len(other)]
        if (min(c.x,d.x)-_MIN_EDGE <= p.x <= max(c.x,d.x)+_MIN_EDGE
                and min(c.y,d.y)-_MIN_EDGE <= p.y <= max(c.y,d.y)+_MIN_EDGE):
            var dx = d.x-c.x
            var dy = d.y-c.y
            if abs(dx*(p.y-c.y)-dy*(p.x-c.x)) <= 1e-9*max(abs(dx),abs(dy)):
                raise Error("Ambiguous polygon boundary")
        if (c.y > p.y) != (d.y > p.y) and (_turn(c,d,p) > 0) == (d.y > c.y):
            inside = not inside
    return inside


def _inside(a: InkVertex, b: InkVertex, other: List[List[InkVertex]]) raises -> Bool:
    # Every normalized boundary toggles paint, regardless of the original rule.
    var inside = False
    for ring in other:
        if _inside_ring(a,b,ring):
            inside = not inside
    return inside


def _keep(mut result: List[Int], mut incoming: List[Int], start: Int, stop: Int) raises:
    if result[start] >= 0 or incoming[stop] >= 0:
        raise Error("Result branches at a point")
    result[start] = stop
    incoming[stop] = start


def _collect(pool: List[InkVertex], links: List[Int], opposite: List[Int], other: List[List[InkVertex]],
             op: BooleanOp, cutter: Bool, mut result: List[Int], mut incoming: List[Int]) raises -> Bool:
    var subtract = op == BooleanOp.MINUS_FRONT or op == BooleanOp.MINUS_BACK
    var overlap = False
    for i in range(len(links)):
        var j = links[i]
        if j < 0:
            continue
        if opposite[i] == j:
            # Same interior side. One copy for union or intersection.
            overlap = True
            if not cutter and not subtract:
                _keep(result,incoming,i,j)
        elif opposite[j] == i:
            # Opposite interior sides. The target keeps its edge on subtraction.
            if not cutter and subtract:
                _keep(result,incoming,i,j)
        else:
            var inside = _inside(pool[i],pool[j],other)
            overlap = overlap or inside
            if subtract and cutter:
                if inside:
                    _keep(result,incoming,j,i)
            elif inside == (op == BooleanOp.INTERSECT):
                _keep(result,incoming,i,j)
    return overlap


@fieldwise_init
struct Overlay(Movable):
    var pool: List[InkVertex]
    var a: List[List[InkVertex]]
    var b: List[List[InkVertex]]
    var first: List[Int]
    var second: List[Int]


def split_overlay(target: BezierPath, other: BezierPath, dx: Float64, dy: Float64,
                  tolerance: Float64) raises -> Overlay:
    if target.count()+other.count() > MAX_BOOLEAN_INPUT:
        raise Error("Too many polygon vertices")
    var remaining = MAX_BOOLEAN_INPUT
    var a = _rings(target,0,0,tolerance,remaining)
    var b = _rings(other,dx,dy,tolerance,remaining)
    var pool = List[InkVertex]()
    var edges = _ring_edges(pool,a)
    var more = _ring_edges(pool,b)
    _split_pairs(pool,edges,more)
    var n = len(pool)
    var first = _links(edges,n)
    var second = _links(more,n)
    return Overlay(pool^,a^,b^,first^,second^)


def combine_polygons(target: BezierPath, other: BezierPath, dx: Float64, dy: Float64,
                     op: BooleanOp, tolerance: Float64 = 0) raises -> BezierPath:
    """Coordinates are relative to the surviving mark. Other is the cutter."""
    if not 0 <= op.value <= BooleanOp.EXCLUDE.value:
        raise Error("Invalid or oversized polygon operation")
    var graph = split_overlay(target,other,dx,dy,tolerance)
    if op == BooleanOp.EXCLUDE:
        return _exclude(graph)
    var path = BezierPath()
    var overlap = _region(graph,op,path)
    if op.value >= BooleanOp.MINUS_FRONT.value and not overlap:
        raise Error("No area to subtract")
    if not path.count():
        raise Error("Empty polygon result")
    return path^


def _region(graph: Overlay, op: BooleanOp, mut path: BezierPath, swap: Bool = False,
            retain: Bool = False, skip_unchanged: Bool = False) raises -> Bool:
    """Select a directed region. A fully covered operand may contribute nothing."""
    var n = len(graph.pool)
    var result = _empty_links(n)
    var incoming = _empty_links(n)
    var overlap_a = _collect(graph.pool,graph.first,graph.second,graph.b,op,swap,result,incoming)
    var overlap_b = _collect(graph.pool,graph.second,graph.first,graph.a,op,not swap,result,incoming)
    if skip_unchanged and result == graph.first:
        # All original edges survived and none were added. No need to
        # rebuild the original in a different winding or starting position.
        path = BezierPath()
        return overlap_a or overlap_b
    for j in result:
        if j >= 0:
            path = boundary_path(graph.pool,result,incoming,retain)
            return overlap_a or overlap_b
    path = BezierPath()
    return overlap_a or overlap_b


def _exclude(graph: Overlay, retain: Bool = False) raises -> BezierPath:
    # At each crossing the two differences meet at a vertex. Walking them
    # separately keeps both cycles simple and avoids an arbitrary turn.
    var a = BezierPath()
    var overlap = _region(graph,BooleanOp.MINUS_FRONT,a,retain=retain)
    if not overlap:
        # Dissolve an adjacent shared edge, just as in Union.
        var joined = BezierPath()
        _ = _region(graph,BooleanOp.UNION,joined,retain=retain)
        return joined^
    for i in range(len(graph.first)):
        var j = graph.first[i]
        if j >= 0 and graph.second[j] == i:
            raise Error("Overlapping shapes also share an opposite edge")
    var b = BezierPath()
    _ = _region(graph,BooleanOp.MINUS_FRONT,b,True,retain)
    if not a.count():
        if not b.count():
            raise Error("Empty exclusion")
        return b^
    if not b.count():
        return a^
    if not a.compound():
        a.close_loop(0)
    if not b.compound():
        b.close_loop(0)
    for knot in b._knots:
        a.append_knot(knot)
    a.validate_loops()
    return a^


def boundary_path(pool: List[InkVertex], result: List[Int], incoming: List[Int], retain: Bool = False) raises -> BezierPath:
    var n = len(pool)
    if n > MAX_BOOLEAN_VERTICES or len(result) != n or len(incoming) != n:
        raise Error("Invalid boundary graph")
    # Each participating vertex has exactly one predecessor and successor.
    # The lowest unused vertex starts each ring, also preserving legacy order.
    var visited = List[Bool](length=n,fill=False)
    var path = BezierPath(4096)
    var last = 0
    for start in range(n):
        if (result[start] >= 0) != (incoming[start] >= 0):
            raise Error("Open polygon boundary")
        if result[start] < 0 or visited[start]:
            continue
        var loop = List[InkVertex]()
        var node = start
        while True:
            visited[node] = True
            loop.append(pool[node])
            var following = result[node]
            if not 0 <= following < n or incoming[following] != node:
                raise Error("Invalid boundary link")
            if following == start:
                break
            if visited[following]:
                raise Error("Reused boundary edge")
            node = following
        var count = len(loop)
        _ = _validate(loop)
        if path.count():
            path.close_loop(last)
        last = path.count()
        for i in range(count):
            var p = loop[i]
            if retain or _turn(loop[(i+count-1)%count],p,loop[(i+1)%count]) != 0:
                path.append_line(p.x,p.y)
    if last:
        path.close_loop(last)
    path.set_closed(True)
    validate_boundary(path)
    return path^


def validate_boundary(path: BezierPath) raises:
    """Check both generated and replayed polygons. Every edge has paint on its left."""
    if path.count() > MAX_BOOLEAN_VERTICES:
        raise Error("Oversized region")
    path.validate_loops()
    if not path.compound():
        if _validate(polygon_points(path,0,0)) < 0:
            raise Error("Reversed region")
        return
    var rings = List[List[InkVertex]]()
    var signs = List[Int]()
    var start = 0
    while start < path.count():
        var part = path.contour(start)
        var points = polygon_points(part,0,0)
        if len(points) != part.count():
            raise Error("Repeated region vertex")
        signs.append(_validate(points))
        rings.append(points^)
        start += part.count()
    var depth = List[Int]()
    var outside = _nesting(rings,depth)
    for i in range(len(rings)):
        if outside[i] != (0 if signs[i] > 0 else 1):
            raise Error("Invalid region nesting")
