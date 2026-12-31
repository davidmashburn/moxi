"""Split a simple closed path at successive entries and exits of a blade."""
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, _halves, flatten_bezier
from .polygon import _MAX_COORD, _MIN_EDGE, _same, _turn, _validate
from .predicates import segments_intersect
from .boolean import BooleanOp, MAX_BOOLEAN_INPUT
from .curve_mix import combine_curves
from .nib import Nib
from .reduce import reduce_ink, InkReductionOptions
from .ink import InkVertex

comptime MAX_SOURCE = 256
comptime MAX_BLADE = 256
comptime MAX_PIECES = 17
comptime MAX_RESULT = MAX_SOURCE+4*(MAX_PIECES-1)+2*MAX_BLADE
comptime MAX_TESTS = 131072
comptime MAX_EDGES = 512


@fieldwise_init
struct Crossing(ImplicitlyCopyable):
    var edge: Int
    var fraction: Float64
    var segment: Int
    var t: Float64
    var side: Int
    var point: InkVertex


def erase_fill(path: BezierPath, blade: List[InkVertex], scale: Float64,
               tip: Nib = Nib(0,100)) raises -> BezierPath:
    """Remove one local sweep. Preserve exact surviving cubics and hole winding."""
    if (not path.closed or path.count() > MAX_SOURCE
            or not 1 <= len(blade) <= 4096 or not 0.001 <= scale <= 1e6):
        raise Error("Choose a closed fill and a short cut")
    var reduced = reduce_ink(blade,List[Int](),InkReductionOptions(0.25/scale,0.25/scale,128))
    var brush = tip.outline(reduced.points,MAX_BOOLEAN_INPUT)
    # Distant holes need few chords. Start coarser on compounds and let
    # Mesh.refine certify every close pair before restoring exact cubics.
    var result = combine_curves(path,brush,0,0,BooleanOp.MINUS_FRONT,
                                2.0 if path.compound() else 0.25)
    result.even_odd = path.even_odd
    return result^


def _side(a: InkVertex, b: InkVertex, s: BezierSegment, start: Bool) -> Int:
    # At a boundary anchor, use the first nonzero signed control on
    # each side. A tangent has equal signs and cannot start a slice.
    if s.kind == BezierKind.CUBIC:
        var near = _turn(a,b,s.p1 if start else s.p2)
        if near:
            return near
        near = _turn(a,b,s.p2 if start else s.p1)
        if near:
            return near
    return _turn(a,b,s.p3 if start else s.p0)


struct Scan(Movable):
    var hits: List[Crossing]
    var tests: Int
    var joint: Optional[Crossing]
    var next_joint: Optional[Crossing]

    def __init__(out self):
        self.hits = List[Crossing]()
        self.tests = 0
        self.joint = None
        self.next_joint = None

    def add(mut self, a: InkVertex, b: InkVertex, edge: Int, segment: Int,
            t: Float64, p: InkVertex, before: Int, after: Int) raises:
        var u = (p.x-a.x)/(b.x-a.x) if abs(b.x-a.x) >= abs(b.y-a.y) else (p.y-a.y)/(b.y-a.y)
        if u < -1e-10 or u > 1+1e-10:
            return
        if not before or not after or before == after:
            raise Error("Cross the edge cleanly")
        # A bend can lie exactly on the outline. Count a single crossing
        # only when both incident edges see the same change of side.
        if u >= 1-1e-10:
            if self.next_joint:
                raise Error("Ambiguous bend")
            self.next_joint = Crossing(edge,1,segment,t,after,p)
            return
        if u <= 1e-10:
            if not self.joint:
                raise Error("Start outside the edge")
            var prior = self.joint.value()
            if (prior.edge+1 != edge or prior.side != after or prior.segment != segment
                    or abs(prior.t-t) > 1e-8 or not _same(prior.point,p)):
                raise Error("Cross the bend cleanly")
            self.joint = None
            u = 0
        if len(self.hits) >= 2*(MAX_PIECES-1):
            raise Error("Too many cuts")
        var i = len(self.hits)
        self.hits.append(Crossing(edge,u,segment,t,after,p))
        while i and self.hits[i-1].edge == edge and self.hits[i-1].fraction > u:
            self.hits[i] = self.hits[i-1]
            i -= 1
        self.hits[i] = Crossing(edge,u,segment,t,after,p)

    def roots(mut self, a: InkVertex, b: InkVertex, edge: Int, segment: Int,
              s: BezierSegment, start: Float64, end: Float64, depth: Int) raises:
        self.tests += 1
        if self.tests > MAX_TESTS or depth > 28:
            raise Error("Simplify the cut")
        var x = _turn(a,b,s.p0)
        var y = _turn(a,b,s.p3)
        if s.kind == BezierKind.CUBIC:
            var c = _turn(a,b,s.p1)
            var d = _turn(a,b,s.p2)
            # Signed distance is itself a cubic in Bernstein form.
            # If there is more than one sign change, isolate the roots.
            if min(x,y,c,d) >= 0 or max(x,y,c,d) <= 0:
                return
            if not x or not y or x == y or (c == y and d == x):
                var halves = _halves(s)
                var mid = (start+end)/2
                if not _turn(a,b,halves[0].p3):
                    self.add(a,b,edge,segment,mid,halves[0].p3,
                             _side(a,b,halves[0],False),_side(a,b,halves[1],True))
                self.roots(a,b,edge,segment,halves[0],start,mid,depth+1)
                self.roots(a,b,edge,segment,halves[1],mid,end,depth+1)
                return
        elif not x or not y or x == y:
            return
        var lo: Float64 = 0
        var hi: Float64 = 1
        for _ in range(52):
            var mid = (lo+hi)/2
            var sign = _turn(a,b,s.at(mid))
            if sign == x:
                lo = mid
            else:
                hi = mid
                if not sign:
                    lo = mid
                    break
        var t = (lo+hi)/2
        self.add(a,b,edge,segment,start+t*(end-start),s.at(t),x,y)

    def intersect(mut self, path: BezierPath, blade: List[InkVertex]) raises:
        for j in range(len(blade)-1):
            var a = blade[j]
            var b = blade[j+1]
            for i in range(path.count()):
                var s = path._segment(i)
                if (max(a.x,b.x) < min(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
                        or min(a.x,b.x) > max(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
                        or max(a.y,b.y) < min(s.p0.y,s.p1.y,s.p2.y,s.p3.y)
                        or min(a.y,b.y) > max(s.p0.y,s.p1.y,s.p2.y,s.p3.y)):
                    continue
                if not _turn(a,b,s.p0):
                    var prior = path._segment((i+path.count()-1)%path.count())
                    self.add(a,b,j,i,0,s.p0,_side(a,b,prior,False),_side(a,b,s,True))
                self.roots(a,b,j,i,s,0,1,0)

            if self.joint:
                raise Error("Unpaired bend")
            swap(self.joint,self.next_joint)
        if self.joint:
            raise Error("End outside the edge")

    def split(mut self, path: BezierPath, first: Int, end: Int) raises -> BezierPath:
        # Insert later parameters first. This preserves the segment indices
        # and the local parameter scale of every earlier intersection.
        var result = BezierPath()
        for k in path._knots:
            result.append_knot(k)
        result.set_closed(True)
        result.even_odd = path.even_odd
        var order = List[Int]()
        for i in range(first,end):
            var j = len(order)
            order.append(i)
            while j:
                var a = self.hits[order[j-1]]
                var b = self.hits[i]
                if a.segment > b.segment or (a.segment == b.segment and a.t > b.t):
                    break
                order[j] = order[j-1]
                j -= 1
            order[j] = i
        var segment = -1
        var limit: Float64 = 1
        for i in order:
            var h = self.hits[i]
            if segment != h.segment:
                limit = 1
                segment = h.segment
            if h.t:
                _ = result.split(segment,h.t/limit)
                self.hits[i].point = result._segment(segment).p3
                limit = h.t
        return result^


def _index(path: BezierPath, point: InkVertex) -> Int:
    for i in range(path.count()):
        if path._knots[i].x == point.x and path._knots[i].y == point.y:
            return i
    return -1


def _piece(path: BezierPath, first: Int, last: Int, blade: List[InkVertex],
           a: Int, b: Int, forward: Bool) raises -> BezierPath:
    var result = BezierPath()
    var i = first
    while True:
        var k = path._knots[i]
        if i == first:
            k.in_x = k.x
            k.in_y = k.y
        if i == last:
            k.out_x = k.x
            k.out_y = k.y
            k.outgoing = BezierKind.LINE
        result.append_knot(k)
        if i == last:
            break
        i = (i+1)%path.count()
    for j in range(b-a):
        var p = blade[a+1+j if forward else b-j]
        result.append_line(p.x,p.y)
    result.set_closed(True)
    result.even_odd = path.even_odd
    return result^


def _simple(path: BezierPath, scale: Float64) raises -> Int:
    var points = flatten_bezier(path,0.125,scale,1,MAX_EDGES+1)
    _ = points.pop()
    return _validate(points)


def slice_path(path: BezierPath, blade: List[InkVertex], scale: Float64) raises -> List[BezierPath]:
    """A simple blade may go in and out many times. Ignore incomplete passes."""
    if (not path.closed or path.compound() or not 2 <= path.count() <= MAX_SOURCE
            or not 2 <= len(blade) <= MAX_BLADE or not 1e-6 <= scale <= 1e6):
        raise Error("Choose one simple shape and swipe across")
    for k in path._knots:
        if not k.valid() or max(abs(k.x),abs(k.y),abs(k.in_x),abs(k.in_y),abs(k.out_x),abs(k.out_y)) > _MAX_COORD:
            raise Error("Shape outside Knife range")
    for i in range(len(blade)):
        var p = blade[i]
        if not (abs(p.x) <= _MAX_COORD and abs(p.y) <= _MAX_COORD):
            raise Error("Invalid blade position")
        if i:
            var q = blade[i-1]
            if max(abs(p.x-q.x),abs(p.y-q.y)) <= _MIN_EDGE:
                raise Error("Tiny blade step")
            if i > 1 and not _turn(blade[i-2],q,p) and ((p.x-q.x)*(q.x-blade[i-2].x)
                    +(p.y-q.y)*(q.y-blade[i-2].y) <= 0):
                raise Error("Reversing cut")
            for j in range(i-2):
                if segments_intersect(q,p,blade[j],blade[j+1]):
                    raise Error("Do not cross the blade")
    var sign = _simple(path,scale)
    var scan = Scan()
    scan.intersect(path,blade)
    for i in range(1,len(scan.hits)):
        if scan.hits[i].side == scan.hits[i-1].side or _same(scan.hits[i].point,scan.hits[i-1].point):
            raise Error("Ambiguous crossing")
    var first = 1 if len(scan.hits) and scan.hits[0].side == sign else 0
    var end = len(scan.hits)-(len(scan.hits)-first)%2
    if end <= first:
        raise Error("Swipe through the shape")
    var pieces = List[BezierPath]()
    pieces.append(scan.split(path,first,end))
    for j in range(first,end,2):
        var enter = scan.hits[j]
        var leave = scan.hits[j+1]
        var n = len(pieces)
        for i in range(n):
            var a = _index(pieces[i],enter.point)
            var b = _index(pieces[i],leave.point)
            if a >= 0 and b >= 0 and a != b:
                var last = leave.edge-Int(leave.fraction == 0)
                var left = _piece(pieces[i],a,b,blade,enter.edge,last,False)
                var right = _piece(pieces[i],b,a,blade,enter.edge,last,True)
                pieces[i] = left^
                pieces.append(right^)
                break
        if len(pieces) == n:
            raise Error("Ambiguous cut order")
    for index in range(len(pieces)):
        ref piece = pieces[index]
        if _simple(piece,scale) != sign:
            raise Error("Narrow cut, zoom in")
    return pieces^
