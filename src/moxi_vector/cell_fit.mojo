"""Refine approximate chords near other strokes before tracing cells."""
from .bezier import BezierKind, BezierPath, BezierSegment, _distance, _flatness, _guard, _halves, _subdivide, _extreme
from .cells import Boundaries, SEGMENTS
from .predicates import point_on_segment
from .ink import InkVertex
from .polygon import _same

comptime MAX_DEPTH = 24


@fieldwise_init
struct Chord(ImplicitlyCopyable):
    var s: BezierSegment
    var depth: Int
    var roundoff: Float64
    var error: Float64


def _near(p: InkVertex, chord: Chord, margin: Float64) -> Bool:
    var a = chord.s.p0
    var b = chord.s.p3
    if (p.x < min(a.x,b.x)-margin or p.x > max(a.x,b.x)+margin
            or p.y < min(a.y,b.y)-margin or p.y > max(a.y,b.y)+margin):
        return False
    if _same(p,a) or _same(p,b):
        return False
    if not chord.error and point_on_segment(a.x,a.y,b.x,b.y,p.x,p.y):
        return False
    return _distance(p,a,b) <= margin


def _covers(line: Chord, arc: Chord) -> Bool:
    # Endpoints on the interior of a longer straight line are exact
    # contacts, but the portion between them may bow away from that line.
    if line.error:
        return False
    var a = line.s.p0
    var b = line.s.p3
    return (point_on_segment(a.x,a.y,b.x,b.y,arc.s.p0.x,arc.s.p0.y)
            and point_on_segment(a.x,a.y,b.x,b.y,arc.s.p3.x,arc.s.p3.y))


def _uncertain(a: Chord, b: Chord) -> Bool:
    var margin = a.error+b.error
    if not margin:
        return False
    # Two arcs can have the same endpoints but enclose a lens.
    if ((_same(a.s.p0,b.s.p0) and _same(a.s.p3,b.s.p3)) or
            (_same(a.s.p0,b.s.p3) and _same(a.s.p3,b.s.p0))):
        return True
    return (_covers(a,b) or _covers(b,a)
            or _near(a.s.p0,b,margin) or _near(a.s.p3,b,margin)
            or _near(b.s.p0,a,margin) or _near(b.s.p3,a,margin))


def _offset(p: InkVertex, dx: Float64, dy: Float64) -> InkVertex:
    return InkVertex(p.x+dx,p.y+dy,0)


def _duplicate(a: BezierSegment, b: BezierSegment) -> Bool:
    if a.kind != b.kind:
        return False
    var line = a.kind == BezierKind.LINE
    return ((_same(a.p0,b.p0) and _same(a.p3,b.p3) and (line or (_same(a.p1,b.p1) and _same(a.p2,b.p2))))
            or (_same(a.p0,b.p3) and _same(a.p3,b.p0) and (line or (_same(a.p1,b.p2) and _same(a.p2,b.p1)))))


struct BoundaryFit(Movable):
    var originals: List[BezierSegment]
    var parts: List[Chord]
    var tolerance: Float64

    def __init__(out self, scale: Float64) raises:
        if not (scale >= 1e-6 and scale <= 1e6):
            raise Error("Invalid zoom")
        self.tolerance = 0.25/scale
        self.originals = List[BezierSegment]()
        self.parts = List[Chord]()

    def source(mut self, s: BezierSegment) raises:
        if _same(s.p0,s.p3) and s.kind == BezierKind.LINE:
            return
        for original in self.originals:
            if _duplicate(original,s):
                return
        if len(self.originals) >= SEGMENTS:
            raise Error("Simplify the lines first")
        self.originals.append(s)
        if s.kind == BezierKind.CUBIC:
            var t = _extreme(s.p0.y,s.p1.y,s.p2.y,s.p3.y)
            if not t:
                t = _extreme(s.p0.x,s.p1.x,s.p2.x,s.p3.x)
            if 1e-7 < t < 1-1e-7:
                var parts = _subdivide(s,t)
                self.add(parts[0],1,_guard(s))
                self.add(parts[1],1,_guard(s))
                return
        self.add(s)

    def add(mut self, s: BezierSegment, depth: Int = 0, roundoff: Float64 = 0) raises:
        if len(self.parts) >= SEGMENTS:
            raise Error("Simplify the lines first")
        var error = _flatness(s)+roundoff
        if error > self.tolerance or (error and _same(s.p0,s.p3)):
            self.split(s,depth,roundoff)
        elif not _same(s.p0,s.p3):
            self.parts.append(Chord(s,depth,roundoff,error))

    def split(mut self, s: BezierSegment, depth: Int, roundoff: Float64) raises:
        if depth >= MAX_DEPTH:
            raise Error("Ambiguous curve contact")
        var halves = _halves(s)
        var guard = roundoff+_guard(s)
        self.add(halves[0],depth+1,guard)
        self.add(halves[1],depth+1,guard)

    def path(mut self, path: BezierPath, dx: Float64, dy: Float64) raises:
        if path.compound() or path.count() > SEGMENTS+1:
            raise Error("Select simpler paths")
        for i in range(path.segment_count()):
            var s = path.segment(i)
            self.source(BezierSegment(_offset(s.p0,dx,dy),_offset(s.p1,dx,dy),
                                   _offset(s.p2,dx,dy),_offset(s.p3,dx,dy),s.kind))

    def ink(mut self, points: List[InkVertex], dx: Float64, dy: Float64) raises:
        if len(points) > SEGMENTS+1:
            raise Error("Simplify the stroke first")
        for i in range(1,len(points)):
            var a = _offset(points[i-1],dx,dy)
            var b = _offset(points[i],dx,dy)
            self.source(BezierSegment(a,a,b,b,BezierKind.LINE))

    def resolve(mut self) raises -> Boundaries:
        # Compare the old set once per pass. Splitting one side may expose
        # a new contact only on the next pass. Keep a hard synchronous cap.
        for _ in range(MAX_DEPTH+1):
            var n = len(self.parts)
            var divide = List[Bool](length=n,fill=False)
            var count = 0
            for i in range(n):
                for j in range(i):
                    if _uncertain(self.parts[i],self.parts[j]):
                        var k = i if self.parts[i].error >= self.parts[j].error else j
                        if not divide[k]:
                            count += 1
                            divide[k] = True
            if not count:
                var graph = Boundaries()
                for part in self.parts:
                    var a = graph.point(part.s.p0.x,part.s.p0.y)
                    var b = graph.point(part.s.p3.x,part.s.p3.y)
                    graph.link(a,b)
                return graph^
            if n+count > SEGMENTS:
                raise Error("Too many close curves")
            for i in range(n-1,-1,-1):
                if divide[i]:
                    var part = self.parts[i]
                    self.parts[i] = self.parts[len(self.parts)-1]
                    _ = self.parts.pop()
                    self.split(part.s,part.depth,part.roundoff)
        raise Error("Ambiguous curve contact")

    def uncertain(self, x: Float64, y: Float64) -> Bool:
        var p = InkVertex(x,y,0)
        for part in self.parts:
            if part.error and _distance(p,part.s.p0,part.s.p3) <= part.error:
                return True
        return False
