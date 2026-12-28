"""Approximate normal offsets with editable, tangent-continuous cubic pieces.

A true parallel of a polynomial cubic need not be a cubic. Interpolate both
endpoints and derivatives, then bound the residual along the entire interval
in the Bernstein basis. Refuse folds and unresolved changes of topology.
"""
from std.math import atan2, cos, sin, tan
from .bezier import BezierPath, BezierSegment, BezierKind, BezierKnot, _norm, _subdivide
from .boolean import curved
from .curve_mix import PAIR_LIMIT, Mesh, _delta, _unit, _forward
from .ink import InkVertex
from .polygon import _MIN_EDGE, _same, _validate
from .fill import _intersects, _location
from .offset import MAX_OFFSET, MITER_LIMIT, MAX_OFFSET_KNOTS, parallel_path

comptime FIT_ERROR = 0.01
comptime MAX_PARALLEL = 512
comptime FIT_DEPTH = 12


@fieldwise_init
struct JoinStyle(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime MITER = Self(0)
    comptime ROUND = Self(1)
    comptime BEVEL = Self(2)


def _sub(a: InkVertex, b: InkVertex) -> InkVertex:
    return InkVertex(a.x-b.x,a.y-b.y,0)


def _dot(a: InkVertex, b: InkVertex) -> Float64:
    return a.x*b.x+a.y*b.y


def _cross(a: InkVertex, b: InkVertex) -> Float64:
    return a.x*b.y-a.y*b.x


def _length(a: InkVertex) -> Float64:
    return _norm(a.x,a.y)


def _add(a: InkVertex, v: InkVertex, scale: Float64) -> InkVertex:
    return InkVertex(a.x+v.x*scale,a.y+v.y*scale,0)


def _normal(v: InkVertex) raises -> InkVertex:
    var size = _length(v)
    if size <= 1e-12:
        raise Error("Offset needs regular tangents")
    return InkVertex(v.y/size,-v.x/size,0)


def _basis(n: Int, k: Int) -> Float64:
    # Binomial coefficients for products of quadratics and cubics.
    var i = min(k,n-k)
    if i == 0:
        return 1
    if i == 1:
        return Float64(n)
    return Float64(n*(n-1)//2) if i == 2 else 20


def _displacement(s: BezierSegment, q: BezierSegment, i: Int) -> InkVertex:
    if i == 0:
        return _sub(q.p0,s.p0)
    if i == 1:
        return _sub(q.p1,s.p1)
    return _sub(q.p2,s.p2) if i == 2 else _sub(q.p3,s.p3)


def _certified(s: BezierSegment, q: BezierSegment, distance: Float64) raises -> Bool:
    var axis = _unit(s)
    if not _forward(q,axis):
        return False
    var speed = min(_dot(axis,_delta(s,0)),min(_dot(axis,_delta(s,1)),_dot(axis,_delta(s,2))))
    if speed <= 1e-12:
        return False
    # P'=3v. With the right normal, the parallel runs forward exactly
    # when 3|v|^3 + distance * cross(v,v') > 0. Bound the products
    # over all pairs of derivative controls before accepting the fit.
    for i in range(3):
        for j in range(2):
            if 3*speed*speed*speed+2*distance*_cross(_delta(s,i),_sub(_delta(s,j+1),_delta(s,j))) <= 0:
                return False
    # Bound the tangential displacement and the squared length of D=Q-P.
    # Positive length and a smaller tangential component ensure the normal
    # never flips sign. Each polynomial stays in its control-value hull.
    var tolerance = min(Float64(FIT_ERROR),0.005*abs(distance))
    for k in range(6):
        var residual: Float64 = 0
        for i in range(max(0,k-2),min(k,3)+1):
            residual += _dot(_displacement(s,q,i),_delta(s,k-i))*_basis(3,i)*_basis(2,k-i)
        if abs(residual) > tolerance*speed*_basis(5,k):
            return False
    for k in range(7):
        var squared: Float64 = 0
        for i in range(max(0,k-3),min(k,3)+1):
            squared += _dot(_displacement(s,q,i),_displacement(s,q,k-i))*_basis(3,i)*_basis(3,k-i)
        if abs(squared/_basis(6,k)-distance*distance) > tolerance*abs(distance):
            return False
    return True


def _fit(mut edges: List[BezierSegment], s: BezierSegment, distance: Float64, depth: Int) raises:
    if depth > FIT_DEPTH or len(edges) >= MAX_PARALLEL:
        raise Error("Offset exceeds subdivision limit")
    var a = _delta(s,0)
    var c = _delta(s,2)
    var p = _add(s.p0,_normal(a),distance)
    var r = _add(s.p3,_normal(c),distance)
    var b = _delta(s,1)
    var u = _length(a)
    var v = _length(c)
    var left = 1+distance*2*_cross(a,b)/(3*u*u*u)
    var right = 1+distance*2*_cross(b,c)/(3*v*v*v)
    if left <= 0 or right <= 0:
        raise Error("Offset folds over")
    var q = BezierSegment(p,_add(p,a,left),_add(r,c,-right),r,BezierKind.CUBIC)
    if not _same(s.p0,s.p3) and _certified(s,q,distance):
        edges.append(q)
        return
    var halves = _subdivide(s,0.5)
    _fit(edges,halves[0],distance,depth+1)
    _fit(edges,halves[1],distance,depth+1)


def _line(p: InkVertex, q: InkVertex) -> BezierSegment:
    return BezierSegment(p,p,q,q,BezierKind.LINE)


def _round(mut edges: List[BezierSegment], center: InkVertex, a: InkVertex, b: InkVertex, cap: Bool = False):
    var u = _sub(a,center)
    var v = _sub(b,center)
    var angle = 3.141592653589793 if cap else atan2(_cross(u,v),_dot(u,v))
    var steps = 1 if abs(angle) <= 1.5707963268 else 2
    # Quarter-turn cubics deviate radially by < 0.000273 times the
    # radius. Halve large arcs to keep the error below FIT_ERROR.
    if _length(u) > 32:
        steps *= 2
    var scale = (4.0/3.0)*tan(angle/(4*Float64(steps)))
    var p = a
    for i in range(steps):
        var t = angle*Float64(i+1)/Float64(steps)
        var q = b if i+1 == steps else InkVertex(center.x+u.x*cos(t)-u.y*sin(t),center.y+u.x*sin(t)+u.y*cos(t),0)
        var left = InkVertex(p.x-(p.y-center.y)*scale,p.y+(p.x-center.x)*scale,0)
        var right = InkVertex(q.x+(q.y-center.y)*scale,q.y-(q.x-center.x)*scale,0)
        edges.append(BezierSegment(p,left,right,q,BezierKind.CUBIC))
        p = q


@fieldwise_init
struct Junction(ImplicitlyCopyable):
    var incoming: InkVertex
    var outgoing: InkVertex
    var corner: InkVertex
    var bridge: Bool
    var style: JoinStyle


def _joint(a: BezierSegment, b: BezierSegment, d: Float64, var join: JoinStyle, limit: Float64) raises -> Junction:
    var p = b.p0
    var u = _normal(_delta(a,2) if a.kind == BezierKind.CUBIC else _delta(a,0))
    var v = _normal(_delta(b,0))
    var left = _add(p,u,d)
    var right = _add(p,v,d)
    var denom = 1+_dot(u,v)
    if _length(_sub(left,right)) < 1e-8:
        return Junction(left,left,p,False,join)
    if denom <= 1e-12:
        raise Error("Reversed offset tangent")
    var outside = _cross(u,v)*d > 0
    if outside and limit > 0 and join == JoinStyle.MITER and denom*limit*limit < 2:
        join = JoinStyle.BEVEL
    if outside and join != JoinStyle.MITER:
        return Junction(left,right,p,True,join)
    if limit == 0 and denom < 2.0/Float64(MITER_LIMIT*MITER_LIMIT):
        raise Error("Offset corner too sharp")
    var tip = _add(p,InkVertex(u.x+v.x,u.y+v.y,0),d/denom)
    if a.kind == BezierKind.LINE and b.kind == BezierKind.LINE:
        return Junction(tip,tip,p,False,join)
    if not outside:
        raise Error("Inset requires trimming a curved corner")
    return Junction(left,right,tip,True,join)


def _assemble(edges: List[BezierSegment], capacity: Int, even_odd: Bool) raises -> BezierPath:
    var n = len(edges)
    if n < 2 or n > min(capacity,MAX_PARALLEL):
        raise Error("Invalid offset size")
    var result = BezierPath(capacity)
    for i in range(n):
        var s = edges[i]
        var prev = edges[(i+n-1)%n]
        var p = s.p0
        if _length(_sub(prev.p3,p)) > 1e-7:
            raise Error("Disconnected offset")
        var incoming = prev.p2 if prev.kind == BezierKind.CUBIC else p
        var outgoing = s.p1 if s.kind == BezierKind.CUBIC else p
        result.append_knot(BezierKnot(p.x,p.y,incoming.x,incoming.y,outgoing.x,outgoing.y,s.kind))
    result.set_closed(True)
    result.even_odd = even_odd
    return result^


def _ring(mesh: Mesh, start: Int, stop: Int) -> List[InkVertex]:
    var points = List[InkVertex](capacity=stop-start)
    for i in range(start,stop):
        points.append(mesh.pieces[i].s.p0)
    return points^


def _relation(a: BezierPath, b: BezierPath, mut budget: Int) raises -> Tuple[Int,Int,Bool,Bool]:
    """Check both contours and return winding and strict containment in each direction."""
    var mesh = Mesh(4,2*MAX_PARALLEL)
    mesh.path(a,0,0)
    mesh.boundary = len(mesh.pieces)
    mesh.path(b,0,0)
    mesh.refine_budget(budget)
    var x = _ring(mesh,0,mesh.boundary)
    var y = _ring(mesh,mesh.boundary,len(mesh.pieces))
    var sx = _validate(x)
    var sy = _validate(y)
    for i in range(len(x)):
        for j in range(len(y)):
            if _intersects(x[i],x[(i+1)%len(x)],y[j],y[(j+1)%len(y)]):
                raise Error("Offset boundaries intersect")
    return (sx,sy,_location(y,x[0].x,x[0].y),_location(x,y[0].x,y[0].y))


def _rail(sources: List[BezierSegment], d: Float64, join: JoinStyle,
          closed: Bool, limit: Float64) raises -> List[BezierSegment]:
    var n = len(sources)
    var joints = List[Junction]()
    if not n:
        raise Error("No stroke segments")
    if not closed:
        var p = _add(sources[0].p0,_normal(_delta(sources[0],0)),d)
        joints.append(Junction(p,p,p,False,join))
    for i in range(0 if closed else 1,n):
        joints.append(_joint(sources[(i+n-1)%n],sources[i],d,join,limit))
    if not closed:
        var s = sources[n-1]
        var q = _add(s.p3,_normal(_delta(s,2 if s.kind == BezierKind.CUBIC else 0)),d)
        joints.append(Junction(q,q,q,False,join))
    var edges = List[BezierSegment]()
    for i in range(n):
        var a = joints[i]
        var b = joints[(i+1)%len(joints)]
        var s = sources[i]
        if a.bridge:
            if a.style == JoinStyle.ROUND:
                _round(edges,a.corner,a.incoming,a.outgoing)
            elif a.style == JoinStyle.BEVEL:
                edges.append(_line(a.incoming,a.outgoing))
            else:
                edges.append(_line(a.incoming,a.corner))
                edges.append(_line(a.corner,a.outgoing))
        if s.kind == BezierKind.LINE:
            if _dot(_sub(b.incoming,a.outgoing),_unit(s)) <= _MIN_EDGE:
                raise Error("Offset collapses an edge")
            edges.append(_line(a.outgoing,b.incoming))
        else:
            _fit(edges,s,d,0)
    return edges^


def _single(path: BezierPath, distance: Int, join: JoinStyle, capacity: Int, mut budget: Int) raises -> BezierPath:
    if (not 0 <= join.value <= JoinStyle.BEVEL.value or not 1 <= abs(distance) <= MAX_OFFSET
            or path.count() > MAX_OFFSET_KNOTS or not path.closed or path.compound()):
        raise Error("Invalid offset request")
    if join == JoinStyle.MITER and not curved(path):
        return parallel_path(path,distance,capacity)
    var mesh = Mesh(1,MAX_PARALLEL)
    mesh.path(path,0,0)
    var sign = _validate(_ring(mesh,0,len(mesh.pieces)))
    var d = Float64(sign*distance)
    var edges = _rail(mesh.sources,d,join,True,0)
    var result = _assemble(edges,capacity,path.even_odd)
    var check = _relation(path,result,budget)
    if check[0] != sign or check[1] != sign or check[2] != (distance > 0) or check[3] != (distance < 0):
        raise Error("Offset changes topology")
    return result^


comptime MAX_RINGS = 12


def offset_contour(path: BezierPath, distance: Int, join: JoinStyle, capacity: Int = 4096) raises -> BezierPath:
    """Move visible boundaries away from paint. A hole shrinks on Outset."""
    var budget = 4*PAIR_LIMIT
    if not path.compound():
        return _single(path,distance,join,capacity,budget)
    if path.count() > MAX_OFFSET_KNOTS:
        raise Error("Too many offset knots")
    path.validate_loops()
    var rings = List[BezierPath]()
    var begin = 0
    while begin < path.count():
        if len(rings) >= MAX_RINGS:
            raise Error("Too many offset loops")
        var loop = path.contour(begin)
        begin += loop.count()
        rings.append(loop^)
    var n = len(rings)
    var containers = List[Int](length=n,fill=0)
    var signs = List[Int](length=n,fill=0)
    for i in range(n):
        for j in range(i):
            var pair = _relation(rings[i],rings[j],budget)
            signs[i] = pair[0]
            signs[j] = pair[1]
            if pair[2]:
                containers[i] |= 1 << j
            if pair[3]:
                containers[j] |= 1 << i
    var outlines = List[BezierPath]()
    var result = BezierPath(capacity)
    for i in range(n):
        var winding = 0
        for j in range(n):
            if containers[i] & (1 << j):
                winding += signs[j]
        var hole = winding%2 != 0 if path.even_odd else winding != 0
        if not path.even_odd and hole and winding+signs[i] != 0:
            raise Error("Loop does not separate painted and empty areas")
        var q = _single(rings[i],-distance if hole else distance,join,capacity,budget)
        if result.count()+q.count() > MAX_PARALLEL:
            raise Error("Too many offset anchors")
        for j in range(i):
            var pair = _relation(q,outlines[j],budget)
            if (pair[2] != ((containers[i] & (1 << j)) != 0)
                    or pair[3] != ((containers[j] & (1 << i)) != 0)):
                raise Error("Offset changes loop nesting")
        var first = result.count()
        for k in q._knots:
            result.append_knot(k)
        result.close_loop(first)
        outlines.append(q^)
    result.set_closed(True)
    result.even_odd = path.even_odd
    return result^
