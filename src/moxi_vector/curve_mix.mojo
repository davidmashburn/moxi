"""Reconstruct selected overlay edges from their original cubic parameters.

The line graph determines connectivity only. Each crossing must stay isolated
as the two chords deform back to their curves. Refuse ambiguous contacts
instead of choosing one side of a nearly tangent intersection.
"""
from .bezier import BezierPath, BezierSegment, BezierKind, BezierKnot, _flatness, _guard, _distance, _norm, _subdivide
from .boolean import MAX_BOOLEAN_INPUT, BooleanOp, Overlay, _region, _exclude, _directions, _ring_edges, _split_pairs, _links, _empty_links
from .predicates import segments_intersect
from .ink import InkVertex
from .polygon import _same, _MIN_EDGE, _MAX_COORD

comptime PAIR_LIMIT = 262144
comptime MAX_DEPTH = 21
# Avoid placing a subdivision point on the common midpoint cut.
comptime SPLIT = 0.48


@fieldwise_init
struct Piece(ImplicitlyCopyable):
    var source: Int
    var lo: Float64
    var hi: Float64
    var s: BezierSegment
    var depth: Int
    var margin: Float64

    def backwards(self) -> Self:
        var s = self.s
        return Self(self.source,self.hi,self.lo,BezierSegment(s.p3,s.p2,s.p1,s.p0,s.kind),self.depth,self.margin)


def _unit(s: BezierSegment) raises -> InkVertex:
    var x = s.p3.x-s.p0.x
    var y = s.p3.y-s.p0.y
    var length = _norm(x,y)
    if length <= _MIN_EDGE:
        raise Error("Tiny edge")
    return InkVertex(x/length,y/length,0)


def _positive(a: InkVertex, b: InkVertex, u: InkVertex) -> Bool:
    return (b.x-a.x)*u.x+(b.y-a.y)*u.y > 1e-12


def _forward(s: BezierSegment, u: InkVertex) -> Bool:
    if s.kind == BezierKind.LINE:
        return _positive(s.p0,s.p3,u)
    return ((_same(s.p0,s.p1) or _positive(s.p0,s.p1,u))
            and (_same(s.p1,s.p2) or _positive(s.p1,s.p2,u))
            and (_same(s.p2,s.p3) or _positive(s.p2,s.p3,u)))


def _separated(a: BezierSegment, b: BezierSegment) raises -> Bool:
    # For neighboring pieces the joint is intentional. A common strictly
    # increasing projection ensures that no other contact is possible.
    var u = _unit(a)
    var v = _unit(b)
    var w = InkVertex(u.x+v.x,u.y+v.y,0)
    return _forward(a,w) and _forward(b,w)


def _delta(s: BezierSegment, i: Int) -> InkVertex:
    var a = s.p0 if not i else (s.p1 if i == 1 else s.p2)
    var b = s.p3 if s.kind == BezierKind.LINE or i == 2 else (s.p1 if i == 0 else s.p2)
    return InkVertex(b.x-a.x,b.y-a.y,0)


def _transverse(a: BezierSegment, b: BezierSegment) -> Bool:
    # Every secant is a positive combination of control-polygon edges.
    # Requiring one cross-product sign rules out multiple intersections.
    var sign = 0
    for i in range(1 if a.kind == BezierKind.LINE else 3):
        var u = _delta(a,i)
        for j in range(1 if b.kind == BezierKind.LINE else 3):
            var v = _delta(b,j)
            var det = u.x*v.y-u.y*v.x
            var scale = max(abs(u.x),abs(u.y))*max(abs(v.x),abs(v.y))
            if scale == 0:
                continue
            if abs(det) <= 1e-8*scale or (sign and (det > 0) != (sign > 0)):
                return False
            sign = 1 if det > 0 else -1
    return sign != 0


def _unclear(first: Piece, second: Piece, adjacent: Bool) raises -> Bool:
    var a = first.s
    var b = second.s
    if adjacent:
        return not _separated(a,b)
    var band = first.margin+second.margin
    if (min(a.p0.x,a.p3.x)-band > max(b.p0.x,b.p3.x)
            or min(a.p0.y,a.p3.y)-band > max(b.p0.y,b.p3.y)
            or min(b.p0.x,b.p3.x)-band > max(a.p0.x,a.p3.x)
            or min(b.p0.y,b.p3.y)-band > max(a.p0.y,a.p3.y)):
        return False
    # An endpoint within the other chord's uncertainty band might trade
    # sides. This test also refuses coincident or touching proxy edges.
    if (_distance(a.p0,b.p0,b.p3) <= band or _distance(a.p3,b.p0,b.p3) <= band
            or _distance(b.p0,a.p0,a.p3) <= band or _distance(b.p3,a.p0,a.p3) <= band):
        return True
    return segments_intersect(a.p0,a.p3,b.p0,b.p3) and not _transverse(a,b)


def _point(p: InkVertex, x: Float64, y: Float64) raises -> InkVertex:
    if not (abs(p.x+x) <= _MAX_COORD and abs(p.y+y) <= _MAX_COORD):
        raise Error("Shape outside curve overlay range")
    return InkVertex(p.x+x,p.y+y,0)


struct Mesh(Movable):
    var sources: List[BezierSegment]
    var pieces: List[Piece]
    var ends: List[Int]
    var tolerance: Float64
    var limit: Int

    def __init__(out self, tolerance: Float64, limit: Int = MAX_BOOLEAN_INPUT):
        self.sources = List[BezierSegment]()
        self.pieces = List[Piece]()
        self.ends = List[Int]()
        self.tolerance = tolerance
        self.limit = limit

    def add(mut self, source: Int, lo: Float64, hi: Float64, s: BezierSegment, depth: Int) raises:
        if depth > MAX_DEPTH or len(self.pieces) >= self.limit:
            raise Error("Too many curve subdivisions")
        var margin = _flatness(s)+Float64(depth+1)*_guard(self.sources[source])
        var part = Piece(source,lo,hi,s,depth,margin)
        if s.kind == BezierKind.CUBIC and (margin > self.tolerance or _same(s.p0,s.p3) or not _forward(s,_unit(s))):
            self.split(part)
        else:
            self.pieces.append(part)

    def split(mut self, p: Piece) raises:
        if p.s.kind != BezierKind.CUBIC:
            raise Error("Ambiguous straight contact")
        var halves = _subdivide(p.s,SPLIT)
        var mid = p.lo+SPLIT*(p.hi-p.lo)
        self.add(p.source,p.lo,mid,halves[0],p.depth+1)
        self.add(p.source,mid,p.hi,halves[1],p.depth+1)

    def path(mut self, path: BezierPath, dx: Float64, dy: Float64) raises:
        if not path.closed or path.compound() or path.count() < 2:
            raise Error("Use two simple closed shapes")
        for i in range(path.count()):
            var s = path._segment(i)
            var a = _point(s.p0,dx,dy)
            var b = _point(s.p3,dx,dy)
            if s.kind == BezierKind.LINE:
                if _same(a,b):
                    if i == path.count()-1:
                        continue
                    raise Error("Duplicate anchor")
                s = BezierSegment(a,a,b,b,s.kind)
            else:
                s = BezierSegment(a,_point(s.p1,dx,dy),_point(s.p2,dx,dy),b,s.kind)
            self.sources.append(s)
            self.add(len(self.sources)-1,0,1,s,0)
        self.ends.append(len(self.pieces))

    def operand(mut self, path: BezierPath, dx: Float64, dy: Float64) raises:
        path.validate_loops()
        if not path.compound():
            self.path(path,dx,dy)
            return
        var start = 0
        while start < path.count():
            var loop = path.contour(start)
            self.path(loop,dx,dy)
            start += loop.count()

    def refine(mut self) raises:
        var budget = PAIR_LIMIT
        self.refine_budget(budget)

    def refine_budget(mut self, mut budget: Int) raises:
        for _ in range(MAX_DEPTH*2+1):
            var n = len(self.pieces)
            var divide = List[Bool](length=n,fill=False)
            var count = 0
            var ring = 0
            var base = 0
            for i in range(n):
                if i == self.ends[ring]:
                    base = i
                    ring += 1
                var limit = self.ends[ring]
                for j in range(i):
                    budget -= 1
                    if budget < 0:
                        raise Error("Too many curve comparisons")
                    var a = self.pieces[j]
                    var b = self.pieces[i]
                    var seam = j == base and i == limit-1
                    var adjacent = j+1 == i and i != base
                    if (_unclear(b,a,True) if seam else _unclear(a,b,adjacent)):
                        var k = i if (a.s.kind == BezierKind.LINE or
                            (b.s.kind == BezierKind.CUBIC and b.margin >= a.margin)) else j
                        if not divide[k]:
                            count += 1
                            divide[k] = True
            if not count:
                return
            var old = List[Piece]()
            swap(old,self.pieces)
            ring = 0
            for i in range(n):
                if divide[i]:
                    self.split(old[i])
                else:
                    self.pieces.append(old[i])
                if i+1 == self.ends[ring]:
                    self.ends[ring] = len(self.pieces)
                    ring += 1
            if len(self.pieces) > self.limit:
                raise Error("Too many close curves")
        raise Error("Ambiguous contact")

    def normalize(self, first: Int, stop: Int, even_odd: Bool,
                  mut ordered: List[Piece]) raises -> List[List[InkVertex]]:
        var raw = List[List[InkVertex]]()
        var base = self.ends[first-1] if first else 0
        for ring in range(first,stop):
            var loop = List[InkVertex]()
            for i in range(base,self.ends[ring]):
                loop.append(self.pieces[i].s.p0)
            raw.append(loop^)
            base = self.ends[ring]
        var directions = _directions(raw,even_odd)
        var rings = List[List[InkVertex]]()
        # The normalized proxy and the exact source intervals must have
        # identical edge order, even after skipping a redundant inner ring.
        for ring in range(first,stop):
            var direction = directions[ring-first]
            if not direction:
                continue
            var start = self.ends[ring-1] if ring else 0
            var end = self.ends[ring]
            var points = List[InkVertex](capacity=end-start)
            for i in range(end-start):
                var piece = self.pieces[start+i] if direction > 0 else self.pieces[end-1-i].backwards()
                points.append(piece.s.p0)
                ordered.append(piece)
            rings.append(points^)
        return rings^


def _velocity(s: BezierSegment, t: Float64) -> InkVertex:
    var a = _delta(s,0)
    if s.kind == BezierKind.LINE:
        return a
    var b = _delta(s,1)
    var c = _delta(s,2)
    var u = 1-t
    return InkVertex(3*(u*u*a.x+2*u*t*b.x+t*t*c.x),3*(u*u*a.y+2*u*t*b.y+t*t*c.y),0)


def _estimate(s: BezierSegment, p: InkVertex) -> Float64:
    var x = s.p3.x-s.p0.x
    var y = s.p3.y-s.p0.y
    if s.kind == BezierKind.LINE:
        return (p.x-s.p0.x)/x if abs(x) > abs(y) else (p.y-s.p0.y)/y
    # Flatness says nothing about parameter speed. The chord projection
    # is monotone by _forward, even when both handles hug one endpoint.
    var lo: Float64 = 0
    var hi: Float64 = 1
    for _ in range(18):
        var t = (lo+hi)/2
        var q = s.at(t)
        if (q.x-p.x)*x+(q.y-p.y)*y < 0:
            lo = t
        else:
            hi = t
    return (lo+hi)/2


def _refine(a: Piece, b: Piece, p: InkVertex) raises -> Tuple[Float64,Float64]:
    var t = _estimate(a.s,p)
    var u = _estimate(b.s,p)
    for _ in range(16):
        var x = a.s.at(t)
        var y = b.s.at(u)
        var v = _velocity(a.s,t)
        var w = _velocity(b.s,u)
        var det = v.x*w.y-v.y*w.x
        if abs(det) <= 1e-10*_norm(v.x,v.y)*_norm(w.x,w.y):
            break
        var dx = y.x-x.x
        var dy = y.y-x.y
        var dt = (dx*w.y-dy*w.x)/det
        var du = (dx*v.y-dy*v.x)/det
        if max(abs(dx),abs(dy)) <= 1e-9 and max(abs(dt),abs(du)) <= 1e-10:
            if t > 0 and t < 1 and u > 0 and u < 1:
                return (a.lo+t*(a.hi-a.lo),b.lo+u*(b.hi-b.lo))
            break
        var factor: Float64 = 1
        while factor >= 1.0/256 and not (0.0 < t+dt*factor < 1.0 and 0.0 < u+du*factor < 1.0):
            factor *= 0.5
        if factor < 1.0/256:
            break
        t += dt*factor
        u += du*factor
    raise Error("Cannot isolate curve crossing")


@fieldwise_init
struct Span(ImplicitlyCopyable):
    var source: Int
    var lo: Float64
    var hi: Float64
    var start: Int
    var end: Int

    def backwards(self) -> Self:
        return Self(self.source,self.hi,self.lo,self.end,self.start)


def _part(s: BezierSegment, a: Float64, b: Float64) -> BezierSegment:
    var lo = min(a,b)
    var hi = max(a,b)
    var section = s
    if hi < 1:
        section = _subdivide(section,hi)[0]
    if lo > 0:
        section = _subdivide(section,lo/hi)[1]
    if a > b:
        return BezierSegment(section.p3,section.p2,section.p1,section.p0,section.kind)
    return section


def _owners(edges: List[List[Int]], n: Int, offset: Int) raises -> List[Int]:
    var owners = _empty_links(n)
    for i in range(len(edges)):
        ref row = edges[i]
        for j in range(1,len(row)-1):
            if owners[row[j]] >= 0:
                raise Error("Repeated crossing")
            owners[row[j]] = i+offset
    return owners^


struct CurveSources(Movable):
    var sources: List[BezierSegment]
    var original: List[InkVertex]
    var exact: List[InkVertex]
    var spans: List[Span]

    def __init__(out self):
        self.sources = List[BezierSegment]()
        self.original = List[InkVertex]()
        self.exact = List[InkVertex]()
        self.spans = List[Span]()

    def index(self, k: BezierKnot) raises -> Int:
        for i in range(len(self.original)):
            if self.original[i].x == k.x and self.original[i].y == k.y:
                return i
        raise Error("Missing proxy vertex")

    def edge(self, start: Int, end: Int) raises -> Span:
        for part in self.spans:
            if part.start == start and part.end == end:
                return part
            if part.end == start and part.start == end:
                return part.backwards()
        raise Error("Missing source interval")

    def record(mut self, parts: List[Piece], edges: List[List[Int]], offset: Int, params: List[Float64]) raises:
        for i in range(len(edges)):
            ref row = edges[i]
            var p = parts[i+offset]
            var lo = p.lo
            for j in range(1,len(row)):
                var hi = p.hi if j+1 == len(row) else params[row[j]]
                if (hi-lo)*(p.hi-p.lo) <= 0:
                    raise Error("Crossings changed order")
                var a = self.exact[row[j-1]]
                var b = self.exact[row[j]]
                if max(abs(a.x-b.x),abs(a.y-b.y)) <= _MIN_EDGE:
                    raise Error("Tiny output span")
                self.spans.append(Span(p.source,lo,hi,row[j-1],row[j]))
                lo = hi

    def loop(self, proxy: BezierPath, begin: Int, end: Int, mut path: BezierPath) raises:
        var chain = List[Span]()
        var start = self.index(proxy._knots[begin])
        for i in range(begin,end):
            var stop = self.index(proxy._knots[begin if i+1 == end else i+1])
            var span = self.edge(start,stop)
            var n = len(chain)
            if n and chain[n-1].source == span.source and chain[n-1].hi == span.lo:
                chain[n-1].hi = span.hi
                chain[n-1].end = stop
            else:
                chain.append(span)
            start = stop
        var last = len(chain)-1
        if last > 0 and chain[0].source == chain[last].source and chain[0].lo == chain[last].hi:
            chain[0].lo = chain[last].lo
            chain[0].start = chain[last].start
            _ = chain.pop()
        if len(chain) < 2:
            raise Error("Degenerate curve loop")
        var first = path.count()
        for span in chain:
            var p = self.exact[span.start]
            path.append_knot(BezierKnot.anchor(p.x,p.y))
        for i in range(len(chain)):
            var span = chain[i]
            var s = self.sources[span.source]
            if s.kind == BezierKind.CUBIC:
                var piece = _part(s,span.lo,span.hi)
                var dest = first+(i+1)%len(chain)
                path._knots[first+i].outgoing = BezierKind.CUBIC
                path._knots[first+i].out_x = piece.p1.x
                path._knots[first+i].out_y = piece.p1.y
                path._knots[dest].in_x = piece.p2.x
                path._knots[dest].in_y = piece.p2.y
        if proxy.compound():
            path.close_loop(first)

    def restore(self, proxy: BezierPath) raises -> BezierPath:
        var path = BezierPath(4096)
        var start = 0
        for i in range(proxy.count()):
            if proxy._knots[i].loop or i+1 == proxy.count():
                self.loop(proxy,start,i+1,path)
                start = i+1
        path.set_closed(True)
        path.validate_loops()
        return path^

    def trace(mut self, target: BezierPath, other: BezierPath, dx: Float64, dy: Float64,
              tolerance: Float64 = 0.25) raises -> Overlay:
        if (target.count()+other.count() > MAX_BOOLEAN_INPUT or not 1e-7 <= tolerance <= 1e4
                or len(self.sources)):
            raise Error("Invalid curve overlay")
        var mesh = Mesh(tolerance)
        mesh.operand(target,0,0)
        var boundary = len(mesh.ends)
        mesh.operand(other,dx,dy)
        mesh.refine()
        var ordered = List[Piece](capacity=len(mesh.pieces))
        var a = mesh.normalize(0,boundary,target.even_odd,ordered)
        var mid = len(ordered)
        var b = mesh.normalize(boundary,len(mesh.ends),other.even_odd,ordered)
        var n = len(ordered)
        var pool = List[InkVertex]()
        var edges = _ring_edges(pool,a)
        var more = _ring_edges(pool,b)
        if len(pool) != n:
            raise Error("Shared source vertex")
        _split_pairs(pool,edges,more)
        var count = len(pool)
        var ai = _owners(edges,count,0)
        var bi = _owners(more,count,mid)
        var ta = List[Float64](length=count,fill=0)
        var tb = List[Float64](length=count,fill=0)
        self.original = pool.copy()
        self.exact = pool.copy()
        for i in range(n,count):
            if ai[i] < 0 or bi[i] < 0:
                raise Error("Unpaired crossing")
            var x = ordered[ai[i]]
            var y = ordered[bi[i]]
            var hit = _refine(x,y,pool[i])
            ta[i] = hit[0]
            tb[i] = hit[1]
            var p = mesh.sources[x.source].at(hit[0])
            var q = mesh.sources[y.source].at(hit[1])
            if max(abs(p.x-q.x),abs(p.y-q.y)) > 1e-8:
                raise Error("Imprecise crossing")
            self.exact[i] = p
        self.record(ordered,edges,0,ta)
        self.record(ordered,more,mid,tb)
        swap(self.sources,mesh.sources)
        return Overlay(pool^,a^,b^,_links(edges,count),_links(more,count))


def combine_curves(target: BezierPath, other: BezierPath, dx: Float64, dy: Float64,
                   op: BooleanOp, tolerance: Float64 = 0.25) raises -> BezierPath:
    if not 0 <= op.value <= BooleanOp.EXCLUDE.value:
        raise Error("Invalid curve operation")
    var sources = CurveSources()
    var graph = sources.trace(target,other,dx,dy,tolerance)
    if op == BooleanOp.EXCLUDE:
        return sources.restore(_exclude(graph,True))
    var proxy = BezierPath()
    var overlap = _region(graph,op,proxy,retain=True)
    if not proxy.count() or (op.value >= BooleanOp.MINUS_FRONT.value and not overlap):
        raise Error("Empty curve operation")
    return sources.restore(proxy)
