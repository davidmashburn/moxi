"""Compact path commands. Local changes carry at most two author knots."""
from .contours import reverse_direction
from std.math import sqrt
from .bezier import BezierPath, BezierKnot, BezierKind


@fieldwise_init
struct Tangent(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime FREE = Self(0)
    comptime SMOOTH = Self(1)
    comptime SYMMETRIC = Self(2)


@fieldwise_init
struct PathChange(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime PAIR = Self(0)
    comptime REMOVE = Self(1)
    comptime CLOSE = Self(2)
    comptime OPEN = Self(3)
    comptime REVERSE = Self(4)
    comptime REFIT = Self(5)


@fieldwise_init
struct PathPatch(ImplicitlyCopyable):
    var kind: PathChange
    var index: Int
    var a: BezierKnot
    var b: BezierKnot

    @staticmethod
    def at(path: BezierPath, index: Int, kind: PathChange) -> Self:
        if kind == PathChange.REFIT:
            # Keep the removed knot and just the four neighboring coordinates
            # that can change. The outgoing control belongs to the left end,
            # the incoming control to the right end of the joined segment.
            var left = path._knots[(index+path.count()-1)%path.count()]
            var right = path._knots[(index+1)%path.count()]
            var controls = BezierKnot(0,0,right.in_x,right.in_y,left.out_x,left.out_y,left.outgoing)
            return Self(kind,index,path._knots[index],controls)
        return Self(kind, index, path._knots[index], path._knots[(index+1)%path.count()])

    def valid(self, path: BezierPath) -> Bool:
        if path.compound() or not 0 <= self.index < path.count() or path.count() < 2:
            return False
        var current = Self.at(path, self.index, self.kind)
        if self.kind == PathChange.PAIR:
            return (self.a.valid() and self.b.valid()
                    and (current.a != self.a or current.b != self.b))
        if self.kind == PathChange.REFIT:
            return (path.count() > 2 and (path.closed or 0 < self.index < path.count()-1)
                    and self.a == current.a and self.b.valid() and self.b.x == 0 and self.b.y == 0)
        if self.kind == PathChange.REMOVE:
            return path.count() > 2
        if self.kind == PathChange.REVERSE:
            return True
        return ((self.kind == PathChange.OPEN and path.closed)
                or (self.kind == PathChange.CLOSE and not path.closed))

    def apply(self, mut path: BezierPath, undo: Bool):
        if self.kind == PathChange.PAIR:
            path._knots[self.index] = self.a
            path._knots[(self.index+1)%path.count()] = self.b
        elif self.kind == PathChange.REVERSE:
            reverse_direction(path)
            return
        elif self.kind == PathChange.REMOVE or self.kind == PathChange.REFIT:
            if undo:
                path._knots.append(self.a)
                for j in range(path.count()-1,self.index,-1):
                    path._knots[j] = path._knots[j-1]
                path._knots[self.index] = self.a
            if self.kind == PathChange.REFIT:
                var left = (self.index+path.count()-1)%path.count()
                var right = (self.index+1)%path.count()
                path._knots[left].outgoing = self.b.outgoing
                path._knots[left].out_x = self.b.out_x
                path._knots[left].out_y = self.b.out_y
                path._knots[right].in_x = self.b.in_x
                path._knots[right].in_y = self.b.in_y
            if not undo:
                _ = path.delete_knot(self.index, False)
                return
        else:
            path.closed = (self.kind == PathChange.CLOSE) != undo
        path.revision += 1


def _length(x: Float64, y: Float64) -> Float64:
    return sqrt(x*x+y*y)


def link_handle(mut k: BezierKnot, incoming: Bool, mode: Tangent):
    """Called on a fresh copy of the drag origin after moving one handle."""
    if mode == Tangent.FREE:
        return
    var x = (k.in_x if incoming else k.out_x)-k.x
    var y = (k.in_y if incoming else k.out_y)-k.y
    var size = _length(x,y)
    if mode == Tangent.SMOOTH:
        if size == 0:
            return
        var opposite = _length((k.out_x if incoming else k.in_x)-k.x,
                               (k.out_y if incoming else k.in_y)-k.y)
        x = x/size*opposite
        y = y/size*opposite
    if incoming:
        k.out_x = k.x-x
        k.out_y = k.y-y
    else:
        k.in_x = k.x-x
        k.in_y = k.y-y


def shape_node(path: BezierPath, index: Int, mode: Tangent, live_only: Bool = False) -> PathPatch:
    """Retract handles or make a tangent. Keep authored lengths where possible."""
    var n = path.count()
    var prev = path.previous_index(index)
    var patch = PathPatch(PathChange.PAIR,prev,path._knots[prev],path._knots[index])
    ref k = patch.b
    if mode == Tangent.FREE:
        if not live_only or path.uses_handle(index,True):
            k.in_x = k.x
            k.in_y = k.y
        if not live_only or path.uses_handle(index,False):
            k.out_x = k.x
            k.out_y = k.y
        return patch
    var left = path.closed or index > 0
    var right = path.closed or index < n-1
    var a = patch.a if left else k
    var b = path._knots[path.next_index(index)] if right else k
    if live_only:
        if left and a.outgoing == BezierKind.LINE:
            k.in_x = k.x
            k.in_y = k.y
        if right and k.outgoing == BezierKind.LINE:
            k.out_x = k.x
            k.out_y = k.y
    var incoming = _length(k.x-k.in_x,k.y-k.in_y) if left else Float64(0)
    var outgoing = _length(k.out_x-k.x,k.out_y-k.y) if right else Float64(0)
    # Prefer a real control vector, then the chord, then one incident edge
    # (the chord vanishes on a closed two-knot path).
    var dx = b.x-a.x
    var dy = b.y-a.y
    if outgoing > 0:
        dx = k.out_x-k.x
        dy = k.out_y-k.y
    elif incoming > 0:
        dx = k.x-k.in_x
        dy = k.y-k.in_y
    elif dx == 0 and dy == 0:
        dx = b.x-k.x
        dy = b.y-k.y
    var size = _length(dx,dy)
    if size == 0:
        return patch
    dx /= size
    dy /= size
    if incoming == 0:
        incoming = _length(k.x-a.x,k.y-a.y)/3
    if outgoing == 0:
        outgoing = _length(b.x-k.x,b.y-k.y)/3
    if mode == Tangent.SYMMETRIC and left and right:
        incoming = (incoming+outgoing)/2
        outgoing = incoming
    if left:
        patch.a.outgoing = BezierKind.CUBIC
        k.in_x = k.x-incoming*dx
        k.in_y = k.y-incoming*dy
    if right:
        k.outgoing = BezierKind.CUBIC
        k.out_x = k.x+outgoing*dx
        k.out_y = k.y+outgoing*dy
    return patch


def bend_segment(var pair: PathPatch, t: Float64, dx: Float64, dy: Float64) -> PathPatch:
    """Keep the endpoints fixed. Move B(t) by delta with least control motion."""
    var u = 1-t
    var a = 3*u*u*t
    var b = 3*u*t*t
    var norm = a*a+b*b
    # Avoid huge control motion near endpoints, including degenerate hits.
    if pair.kind != PathChange.PAIR or not (t > 0 and t < 1 and norm >= 0.01):
        return pair
    if pair.a.outgoing == BezierKind.LINE:
        # A straightened edge can still contain dormant controls. Its actual
        # geometry is a line, so start at the degree-elevated chord.
        pair.a.outgoing = BezierKind.CUBIC
        pair.a.out_x = pair.a.x+(pair.b.x-pair.a.x)/3
        pair.a.out_y = pair.a.y+(pair.b.y-pair.a.y)/3
        pair.b.in_x = pair.b.x+(pair.a.x-pair.b.x)/3
        pair.b.in_y = pair.b.y+(pair.a.y-pair.b.y)/3
    pair.a.out_x += dx*(a/norm)
    pair.a.out_y += dy*(a/norm)
    pair.b.in_x += dx*(b/norm)
    pair.b.in_y += dy*(b/norm)
    return pair


def shape_segment(path: BezierPath, index: Int, curve: Bool) -> PathPatch:
    var patch = PathPatch.at(path, min(index,path.segment_count()-1), PathChange.PAIR)
    ref a = patch.a
    ref b = patch.b
    a.outgoing = BezierKind.CUBIC if curve else BezierKind.LINE
    # Straightening leaves dormant controls in place. A new curve starts
    # with grabbable handles along the source line, without changing its locus.
    if curve and a.out_x == a.x and a.out_y == a.y and b.in_x == b.x and b.in_y == b.y:
        a.out_x = a.x+(b.x-a.x)/3
        a.out_y = a.y+(b.y-a.y)/3
        b.in_x = b.x+(a.x-b.x)/3
        b.in_y = b.y+(a.y-b.y)/3
    return patch
