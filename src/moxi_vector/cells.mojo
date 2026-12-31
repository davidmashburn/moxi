"""Bounded planar cells traced from a drawing's open and closed centerlines."""
from .ink import InkVertex
from .polygon import _MAX_COORD, _turn, _validate
from .bezier import BezierPath
from .boolean import _add_node, _split, _crossing, MAX_BOOLEAN_VERTICES
from .faces import Side, _next, MAX_FACES
from .fill import contour_winding
from .predicates import segments_intersect, point_on_segment

comptime SEGMENTS = 384
comptime MAX_LINKS = 3*MAX_BOOLEAN_VERTICES
comptime MAX_SPLITS = 8192


@fieldwise_init
struct Line(ImplicitlyCopyable):
    var a: Int
    var b: Int


struct Boundaries(Movable):
    var pool: List[InkVertex]
    var lines: List[Line]

    def __init__(out self):
        self.pool = List[InkVertex]()
        self.lines = List[Line]()

    def point(mut self, x: Float64, y: Float64) raises -> Int:
        if not (abs(x) <= _MAX_COORD and abs(y) <= _MAX_COORD):
            raise Error("Out of range")
        return _add_node(self.pool,InkVertex(x,y,0))

    def link(mut self, a: Int, b: Int) raises:
        if a == b:
            return
        if len(self.lines) >= SEGMENTS:
            raise Error("Too many boundary segments")
        self.lines.append(Line(a,b))

    def add(mut self, points: List[InkVertex], closed: Bool = False, dx: Float64 = 0, dy: Float64 = 0) raises:
        if len(points) < 2:
            return
        if len(points) > SEGMENTS+1:
            raise Error("Simplify the stroke first")
        var first = self.point(points[0].x+dx,points[0].y+dy)
        var prev = first
        for i in range(1,len(points)):
            var node = self.point(points[i].x+dx,points[i].y+dy)
            self.link(prev,node)
            prev = node
        if closed:
            self.link(prev,first)

    def _cut(self, mut pool: List[InkVertex]) raises -> List[List[Int]]:
        var cuts = List[List[Int]]()
        for line in self.lines:
            var row: List[Int] = [line.a,line.b]
            cuts.append(row^)
        var cost = 2*len(self.lines)
        for i in range(len(self.lines)):
            var s = self.lines[i]
            var a = pool[s.a]
            var b = pool[s.b]
            for j in range(i):
                var t = self.lines[j]
                var c = pool[t.a]
                var d = pool[t.b]
                if not segments_intersect(a,b,c,d):
                    continue
                var contact = False
                cost -= len(cuts[i])+len(cuts[j])
                if point_on_segment(a.x,a.y,b.x,b.y,c.x,c.y):
                    _split(cuts[i],pool,a,t.a)
                    contact = True
                if point_on_segment(a.x,a.y,b.x,b.y,d.x,d.y):
                    _split(cuts[i],pool,a,t.b)
                    contact = True
                if point_on_segment(c.x,c.y,d.x,d.y,a.x,a.y):
                    _split(cuts[j],pool,c,s.a)
                    contact = True
                if point_on_segment(c.x,c.y,d.x,d.y,b.x,b.y):
                    _split(cuts[j],pool,c,s.b)
                    contact = True
                if not contact:
                    var p = _crossing(a,b,c,d)
                    # Preserve exact axes when rebuilding a grid in either order.
                    if c.x == d.x:
                        p.x = c.x
                    if c.y == d.y:
                        p.y = c.y
                    var node = _add_node(pool,p)
                    _split(cuts[i],pool,a,node)
                    _split(cuts[j],pool,c,node)
                cost += len(cuts[i])+len(cuts[j])
                if cost > MAX_SPLITS:
                    raise Error("Too many overlapping cuts")
        return cuts^


def _connect(mut sides: List[Side], mut outgoing: List[List[Int]], a: Int, b: Int) raises:
    for i in outgoing[a]:
        if sides[i].b == b:
            return
    var k = len(sides)
    if k >= 2*MAX_LINKS:
        raise Error("Too many links")
    outgoing[a].append(k)
    outgoing[b].append(k+1)
    sides.append(Side(a,b,k+1,-1))
    sides.append(Side(b,a,k,-1))


@fieldwise_init
struct Bridge(ImplicitlyCopyable):
    var a: InkVertex
    var b: InkVertex


@fieldwise_init
struct Target(ImplicitlyCopyable):
    var side: Int
    var node: Int
    var p: InkVertex


def _target(pool: List[InkVertex], sides: List[Side], outgoing: List[List[Int]],
            i: Int, radius2: Float64) -> Target:
    var p = pool[i]
    var none = Target(-1,-1,p)
    if len(outgoing[i]) != 1:
        return none
    var found = none
    var neighbor = sides[outgoing[i][0]].b
    for k in range(0,len(sides),2):
        var s = sides[k]
        if s.a == i or s.b == i:
            continue
        var a = pool[s.a]
        var b = pool[s.b]
        var dx = b.x-a.x
        var dy = b.y-a.y
        var t = ((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy)
        var node = s.a if t <= 0 else (s.b if t >= 1 else -1)
        var q = pool[node] if node >= 0 else InkVertex(a.x+t*dx,a.y+t*dy,0)
        var u = q.x-p.x
        var v = q.y-p.y
        if u*u+v*v > radius2:
            continue
        # Only a local distance minimum is a candidate. Extra samples
        # along either line mustn't compete with the nearest endpoint.
        # Keep true junctions as blockers, including short overshoots.
        if node >= 0 and len(outgoing[node]) == 2:
            var closer = False
            for edge in outgoing[node]:
                var r = pool[sides[edge].b]
                if u*(r.x-q.x)+v*(r.y-q.y) < 0:
                    closer = True
            if closer:
                continue
        # A short overshoot beyond an existing join isn't a gap. Don't
        # close a triangle back onto an adjacent edge or guess at a fork.
        if s.a == neighbor or s.b == neighbor or (found.side >= 0 and
                (node < 0 or found.node != node)):
            return none
        found = Target(k,node,q)
    return found


def _bridge(mut pool: List[InkVertex], mut sides: List[Side], mut outgoing: List[List[Int]],
            radius: Float64) raises -> List[Bridge]:
    var result = List[Bridge]()
    var targets = List[Target]()
    for i in range(len(pool)):
        targets.append(_target(pool,sides,outgoing,i,radius*radius))
    var cuts = List[List[Int]]()
    for k in range(0,len(sides),2):
        var row: List[Int] = [sides[k].a,sides[k].b]
        cuts.append(row^)
    var links = List[Line]()
    for i in range(len(targets)):
        var target = targets[i]
        if target.side < 0:
            continue
        var j = target.node
        if j >= 0 and len(outgoing[j]) == 1:
            if j < i or targets[j].node != i:
                continue
        var a = pool[i]
        var b = target.p
        for prior in result:
            if segments_intersect(a,b,prior.a,prior.b):
                raise Error("Overlapping gap repairs")
        if j < 0:
            # Split the projected side directly. Rounding a point on a
            # slant can otherwise leave an almost invisible open end.
            j = _add_node(pool,b)
            _split(cuts[target.side//2],pool,pool[sides[target.side].a],j)
        links.append(Line(i,j))
        result.append(Bridge(a,b))
    if len(links):
        sides = List[Side]()
        outgoing = List[List[Int]]()
        for _ in range(len(pool)):
            outgoing.append(List[Int]())
        for row in cuts:
            for k in range(1,len(row)):
                _connect(sides,outgoing,row[k-1],row[k])
        for link in links:
            _connect(sides,outgoing,link.a,link.b)
    return result^


def _walk(mut loops: List[List[InkVertex]], pool: List[InkVertex],
          mut sides: List[Side], outgoing: List[List[Int]], start: Int) raises:
    # A bridge is followed out and back on the same face. Split the walk
    # at repeated vertices to keep rings and discard the two-edge returns.
    var stack = List[Int]()
    var at = List[Int](length=len(pool),fill=-1)
    var i = start
    while True:
        if sides[i].face >= 0:
            raise Error("Ambiguous boundary walk")
        sides[i].face = start
        var a = sides[i].a
        var b = sides[i].b
        at[a] = len(stack)
        stack.append(a)
        if at[b] >= 0:
            var base = at[b]
            if len(stack)-base >= 3:
                var loop = List[InkVertex]()
                for k in range(base,len(stack)):
                    loop.append(pool[stack[k]])
                if _validate(loop) > 0:
                    if len(loops) >= MAX_FACES:
                        raise Error("Too many paintable cells")
                    loops.append(loop^)
            while len(stack) > base:
                at[stack.pop()] = -1
        i = sides[i].twin if len(outgoing[b]) == 1 else _next(pool,sides,outgoing[b],i)
        if i == start:
            break
    if len(stack):
        raise Error("Incomplete boundary walk")


def _contains(outer: List[InkVertex], inner: List[InkVertex]) raises -> Bool:
    # Walked rings never cross. A boundary point alone cannot distinguish
    # a neighboring cell from an inscribed cell touching the same vertex.
    for p in inner:
        var w = contour_winding(outer,p.x,p.y)
        if not w[1]:
            return w[0] != 0
    for i in range(len(inner)):
        var a = inner[i]
        var b = inner[(i+1)%len(inner)]
        var w = contour_winding(outer,(a.x+b.x)/2,(a.y+b.y)/2)
        if not w[1]:
            return w[0] != 0
    raise Error("Coincident cells")


struct Cells(Movable):
    var loops: List[List[InkVertex]]
    var parent: List[Int]
    var depth: List[Int]

    var bridges: List[Bridge]

    def __init__(out self, source: Boundaries, radius: Float64 = 0) raises:
        if not (radius >= 0 and radius <= _MAX_COORD):
            raise Error("Invalid gap distance")
        var pool = source.pool.copy()
        var cuts = source._cut(pool)
        var sides = List[Side]()
        var outgoing = List[List[Int]]()
        for _ in range(len(pool)):
            outgoing.append(List[Int]())
        for row in cuts:
            for j in range(1,len(row)):
                _connect(sides,outgoing,row[j-1],row[j])
        self.bridges = List[Bridge]()
        if radius:
            self.bridges = _bridge(pool,sides,outgoing,radius)
        self.loops = List[List[InkVertex]]()
        for i in range(len(sides)):
            if sides[i].face < 0:
                _walk(self.loops,pool,sides,outgoing,i)
        var n = len(self.loops)
        self.parent = List[Int](length=n,fill=-1)
        self.depth = List[Int](length=n,fill=0)
        var inside = List[Bool](length=n*n,fill=False)
        for i in range(n):
            for j in range(n):
                if i != j and _contains(self.loops[j],self.loops[i]):
                    inside[i*n+j] = True
                    self.depth[i] += 1
        for i in range(n):
            if self.depth[i]:
                for j in range(n):
                    if inside[i*n+j] and self.depth[j]+1 == self.depth[i]:
                        if self.parent[i] >= 0:
                            raise Error("Ambiguous cell nesting")
                        self.parent[i] = j
                if self.parent[i] < 0:
                    raise Error("Missing enclosing cell")

    def hit(self, x: Float64, y: Float64) -> Int:
        var cell = -1
        for i in range(len(self.loops)):
            var w = contour_winding(self.loops[i],x,y)
            if w[1]:
                return -1
            if w[0] != 0 and (cell < 0 or self.depth[i] > self.depth[cell]):
                cell = i
        return cell

    def path(self, cell: Int) raises -> BezierPath:
        if not 0 <= cell < len(self.loops):
            raise Error("No bounded cell here")
        var path = BezierPath()
        var start = 0
        for pass_id in range(2):
            for i in range(len(self.loops)):
                if (i != cell if pass_id == 0 else self.parent[i] != cell):
                    continue
                if path.count():
                    path.close_loop(start)
                    start = path.count()
                ref loop = self.loops[i]
                var n = len(loop)
                for k in range(n):
                    var j = k if pass_id == 0 else n-k-1
                    var p = loop[j]
                    if _turn(loop[(j+n-1)%n],p,loop[(j+1)%n]) != 0:
                        if path.count() == 4096:
                            raise Error("Oversized cell")
                        path.append_line(p.x,p.y)
        if start:
            path.close_loop(start)
        path.set_closed(True)
        return path^
