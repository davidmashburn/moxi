"""Four-corner Perspective and Envelope, resolved to an editable path."""
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, BEZIER_MAX_KNOTS, bezier_geometry_bounds, _halves, _mix
from .ink import InkVertex
from .visibility import InkBounds

comptime MAX_DEPTH = 18
comptime MAX_VISITS = 16384
comptime FIT_ERROR = 0.04


@fieldwise_init
struct Corner(ImplicitlyCopyable, Equatable):
    var x: Float64
    var y: Float64

    def valid(self) -> Bool:
        return abs(self.x) <= 1e12 and abs(self.y) <= 1e12


@fieldwise_init
struct Frame(ImplicitlyCopyable, Equatable):
    """Clockwise in page coordinates, starting at the top left."""
    var a: Corner
    var b: Corner
    var c: Corner
    var d: Corner

    @staticmethod
    def rectangle(box: InkBounds) -> Self:
        return Self(Corner(box.x0,box.y0),Corner(box.x1,box.y0),
                    Corner(box.x1,box.y1),Corner(box.x0,box.y1))

    def point(self, i: Int) -> Corner:
        return self.a if i == 0 else self.b if i == 1 else self.c if i == 2 else self.d

    def place(mut self, i: Int, p: Corner):
        if i == 0:
            self.a = p
        elif i == 1:
            self.b = p
        elif i == 2:
            self.c = p
        elif i == 3:
            self.d = p

    def convex(self) -> Bool:
        for i in range(4):
            var p = self.point(i)
            var q = self.point((i+1)%4)
            var r = self.point((i+2)%4)
            var dx = q.x-p.x
            var dy = q.y-p.y
            var ex = r.x-q.x
            var ey = r.y-q.y
            var size = max(abs(dx),abs(dy),abs(ex),abs(ey))
            if not p.valid() or dx*ey-dy*ex <= max(1e-12,1e-7*size*size):
                return False
        return True


@fieldwise_init
struct Mapping(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime PERSPECTIVE = Self(0)
    comptime ENVELOPE = Self(1)


@fieldwise_init
struct _Sample(ImplicitlyCopyable):
    var u: Float64
    var v: Float64
    var w: Float64
    var x: Float64
    var y: Float64


struct FourCorners(ImplicitlyCopyable):
    # Relative to the first destination corner:
    # (A*u + B*v + C*u*v) / (1 + g*u + h*v).
    # Perspective has C=0. Envelope has g=h=0.
    var box: InkBounds
    var origin: Corner
    var a: Corner
    var b: Corner
    var c: Corner
    var g: Float64
    var h: Float64

    def __init__(out self, box: InkBounds, frame: Frame, mode: Mapping) raises:
        if (not box.valid() or box.x1-box.x0 <= 1e-6 or box.y1-box.y0 <= 1e-6
                or not frame.convex() or (mode != Mapping.PERSPECTIVE and mode != Mapping.ENVELOPE)):
            raise Error("Use a convex frame and a nonempty source box")
        self.box = box
        self.origin = frame.a
        self.a = Corner(frame.b.x-frame.a.x,frame.b.y-frame.a.y)
        self.b = Corner(frame.d.x-frame.a.x,frame.d.y-frame.a.y)
        self.c = Corner(frame.c.x-frame.d.x-self.a.x,frame.c.y-frame.d.y-self.a.y)
        self.g = 0
        self.h = 0
        if mode == Mapping.PERSPECTIVE:
            var u = Corner(frame.b.x-frame.c.x,frame.b.y-frame.c.y)
            var v = Corner(frame.d.x-frame.c.x,frame.d.y-frame.c.y)
            var det = u.x*v.y-u.y*v.x
            self.g = (self.c.x*v.y-self.c.y*v.x)/det
            self.h = (u.x*self.c.y-u.y*self.c.x)/det
            var low = min(1.0,1+self.g,1+self.h,1+self.g+self.h)
            var high = max(1.0,1+self.g,1+self.h,1+self.g+self.h)
            if low < high*1e-5:
                raise Error("Frame too close to the perspective horizon")
            self.a = Corner(self.a.x*(1+self.g),self.a.y*(1+self.g))
            self.b = Corner(self.b.x*(1+self.h),self.b.y*(1+self.h))
            self.c = Corner(0,0)

    def _sample(self, p: InkVertex) -> _Sample:
        var u = (p.x-self.box.x0)/(self.box.x1-self.box.x0)
        var v = (p.y-self.box.y0)/(self.box.y1-self.box.y0)
        return _Sample(u,v,1+self.g*u+self.h*v,self.a.x*u+self.b.x*v,self.a.y*u+self.b.y*v)

    def _position(self, p: _Sample) raises -> InkVertex:
        if p.w <= 0:
            raise Error("Projection crosses horizon")
        return InkVertex(self.origin.x+(p.x+self.c.x*p.u*p.v)/p.w,
                         self.origin.y+(p.y+self.c.y*p.u*p.v)/p.w,0)

    def map(self, p: InkVertex) raises -> InkVertex:
        return self._position(self._sample(p))

    def _handle(self, p: _Sample, q: _Sample, at: InkVertex) -> InkVertex:
        # One third of the mapped endpoint derivative, by the quotient rule.
        var mixed = (q.u-p.u)*p.v+(q.v-p.v)*p.u
        return InkVertex(at.x+(q.x-p.x+self.c.x*mixed-(at.x-self.origin.x)*(q.w-p.w))/p.w,
                         at.y+(q.y-p.y+self.c.y*mixed-(at.y-self.origin.y)*(q.w-p.w))/p.w,0)

    def _residual(self, a: _Sample, b: _Sample, fit: InkVertex) -> Corner:
        return Corner(a.x+self.c.x*a.u*b.v-a.w*(fit.x-self.origin.x),
                      a.y+self.c.y*a.u*b.v-a.w*(fit.y-self.origin.y))

    def _fit(self, s: BezierSegment) raises -> Optional[BezierSegment]:
        var p = self._sample(s.p0)
        var q = self._sample(s.p1)
        var r = self._sample(s.p2)
        var t = self._sample(s.p3)
        var w = min(p.w,q.w,r.w,t.w)
        if w <= 0:
            return None
        var a = self._position(p)
        var d = self._position(t)
        var b = self._handle(p,q,a)
        var c = self._handle(t,r,d)
        # N - W*fit has degree six. Its end values and derivatives vanish
        # by construction. Bound the other three Bernstein coefficients
        # using choose(3,i)*choose(3,j)/choose(6,i+j). W is at least w.
        var bound = FIT_ERROR*w
        if not _second(self._residual(p,r,c),self._residual(q,q,b),self._residual(r,p,a),bound):
            return None
        if not _second(self._residual(t,q,b),self._residual(r,r,c),self._residual(q,t,d),bound):
            return None
        var f = self._residual(p,t,d)
        var g = self._residual(q,r,c)
        var h = self._residual(r,q,b)
        var k = self._residual(t,p,a)
        var x = f.x+9*(g.x+h.x)+k.x
        var y = f.y+9*(g.y+h.y)+k.y
        if x*x+y*y > 400*bound*bound:
            return None
        return BezierSegment(a,b,c,d,BezierKind.CUBIC)


def _second(a: Corner, b: Corner, c: Corner, bound: Float64) -> Bool:
    var x = a.x+3*b.x+c.x
    var y = a.y+3*b.y+c.y
    return x*x+y*y <= 25*bound*bound


@fieldwise_init
struct _Node(ImplicitlyCopyable):
    var segment: BezierSegment
    var depth: Int


def distort(path: BezierPath, frame: Frame, mode: Mapping, limit: Int = 4096) raises -> BezierPath:
    if not 2 <= path.count() <= limit <= BEZIER_MAX_KNOTS:
        raise Error("Invalid source path or limit")
    path.validate_loops()
    var box = bezier_geometry_bounds(path)
    var field = FourCorners(box,frame,mode)
    if frame == Frame.rectangle(box):
        raise Error("Move a corner first")
    var result = BezierPath(limit)
    result._knots = List[BezierKnot](capacity=path.count())
    result.even_odd = path.even_odd
    var pending = List[_Node](capacity=MAX_DEPTH+1)
    var start = 0
    var visits = 0
    var count = path.count()
    var previous = BezierKnot.anchor(0,0)
    for i in range(path.segment_count()):
        var original = path._segment(i)
        if original.kind == BezierKind.LINE:
            original.p1 = _mix(original.p0,original.p3,1.0/3)
            original.p2 = _mix(original.p3,original.p0,1.0/3)
        pending.append(_Node(original,0))
        while len(pending):
            visits += 1
            if visits > MAX_VISITS:
                raise Error("Too much distortion work")
            var node = pending.pop()
            var s = node.segment
            if s.kind == BezierKind.LINE and (mode == Mapping.PERSPECTIVE or
                    s.p0.x == s.p3.x or s.p0.y == s.p3.y or (field.c.x == 0 and field.c.y == 0)):
                var a = field.map(s.p0)
                var b = field.map(s.p3)
                s = BezierSegment(a,a,b,b,BezierKind.LINE)
            else:
                var piece = field._fit(s)
                if not piece:
                    if node.depth >= MAX_DEPTH or count >= limit:
                        raise Error("Too many nodes for this frame")
                    count += 1
                    var halves = _halves(s)
                    pending.append(_Node(halves[1],node.depth+1))
                    pending.append(_Node(halves[0],node.depth+1))
                    continue
                s = piece.value()
            if result.count() == start:
                previous = BezierKnot.anchor(s.p0.x,s.p0.y)
            previous.outgoing = s.kind
            previous.out_x = s.p1.x
            previous.out_y = s.p1.y
            result.append_knot(previous)
            previous = BezierKnot(s.p3.x,s.p3.y,s.p2.x,s.p2.y,s.p3.x,s.p3.y)
        if path.closed and path.next_index(i) <= i:
            var first = result._knots[start]
            first.in_x = previous.in_x
            first.in_y = previous.in_y
            result.set_knot(start,first)
            if path.compound():
                result.close_loop(start)
            start = result.count()
    if not path.closed:
        result.append_knot(previous)
    result.set_closed(path.closed)
    return result^
