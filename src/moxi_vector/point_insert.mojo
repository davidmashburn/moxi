"""Add working points to selected edges without refitting the curves."""
from .anchor_set import AnchorSet
from .arc_length import cubic_parameter
from .bezier import BezierKind, BezierKnot, BezierPath, BezierSegment, _subdivide, axis_roots
from .ink import InkVertex
from .studio import MAX_PATH_KNOTS, Studio, measure_curve


comptime MAX_EDGE_PARTS = 32


@fieldwise_init
struct Insertion(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime MIDPOINT = Self(0)
    comptime LEFT = Self(1)
    comptime RIGHT = Self(2)
    comptime TOP = Self(3)
    comptime BOTTOM = Self(4)
    comptime EQUAL_LENGTH = Self(5)
    comptime HALF_LENGTH = Self.EQUAL_LENGTH


def parameter(s: BezierSegment, mode: Insertion, fraction: Float64 = 0.5) -> Float64:
    if mode == Insertion.EQUAL_LENGTH and s.kind == BezierKind.CUBIC:
        return cubic_parameter(s,fraction)
    if mode == Insertion.MIDPOINT or mode == Insertion.EQUAL_LENGTH:
        if (s.p0.x == s.p3.x and s.p0.y == s.p3.y
                and (s.kind == BezierKind.LINE or (s.p0.x == s.p1.x == s.p2.x and s.p0.y == s.p1.y == s.p2.y))):
            return 0
        return fraction if mode == Insertion.EQUAL_LENGTH else 0.5
    if s.kind == BezierKind.LINE:
        return 0
    var vertical = mode == Insertion.TOP or mode == Insertion.BOTTOM
    var high = mode == Insertion.RIGHT or mode == Insertion.BOTTOM
    var a = s.p0.y if vertical else s.p0.x
    var b = s.p1.y if vertical else s.p1.x
    var c = s.p2.y if vertical else s.p2.x
    var d = s.p3.y if vertical else s.p3.x
    var roots,n = axis_roots(a,b,c,d)
    var best = max(a,d) if high else min(a,d)
    var scale = max(max(abs(a),abs(d)),max(abs(b),abs(c)))
    var tolerance = 16e-15*scale
    var result: Float64 = 0
    for j in range(n):
        var t = roots[j]
        if t <= 1e-12 or t >= 1-1e-12:
            continue
        var v = s.at(t)
        var point = v.y if vertical else v.x
        if (point-best if high else best-point) > tolerance:
            best = point
            result = t
    return result


def insert_points(mut draft: AnchorSet, book: Studio, slot: Int,
                  mode: Insertion, new_only: Bool, parts: Int = 2) raises -> Int:
    if not 2 <= parts <= MAX_EDGE_PARTS or (parts != 2 and mode != Insertion.EQUAL_LENGTH):
        raise Error("Invalid edge division count")
    # Emit each old anchor once. A split updates its own outgoing handle
    # and the next anchor's incoming handle, wrapping within this loop.
    ref path = draft.path
    var result = BezierPath(MAX_PATH_KNOTS)
    var selected = List[Bool]()
    var start = 0
    var focus = 0
    var pending = False
    var incoming = InkVertex(0,0,0)
    var added = 0
    for i in range(path.count()):
        var old = path._knots[i]
        var closing = old.loop != 0 or (path.closed and i+1 == path.count())
        old.loop = 0
        if pending:
            old.in_x = incoming.x
            old.in_y = incoming.y
            pending = False
        if i == draft.focus:
            focus = result.count()
        result.append_knot(old)
        selected.append(draft.chosen[i] and not new_only)
        if i < path.segment_count() and draft.chosen[i] and draft.chosen[path.next_index(i)]:
            var s = path._segment(i)
            var rest = s
            var previous: Float64 = 0
            for j in range(1,parts):
                # Measure against the original curve. The remaining cubic
                # spans [previous,1], so its local parameter is different.
                var cut = parameter(s,mode,Float64(j)/Float64(parts))
                if not cut and j == 1:
                    break
                if not previous < cut < 1.0:
                    raise Error("Cannot distinguish division points")
                if j == 1 and path.count()+added+parts-1 > MAX_PATH_KNOTS:
                    raise Error("Too many division points")
                if s.kind == BezierKind.LINE:
                    var middle = s.at(cut)
                    result.append_knot(BezierKnot.anchor(middle.x,middle.y))
                else:
                    var left,right = _subdivide(rest,(cut-previous)/(1-previous))
                    var at = result.count()-1
                    result._knots[at].out_x = left.p1.x
                    result._knots[at].out_y = left.p1.y
                    result.append_knot(BezierKnot(left.p3.x,left.p3.y,left.p2.x,left.p2.y,
                                                  right.p1.x,right.p1.y,BezierKind.CUBIC))
                    rest = right
                previous = cut
                selected.append(True)
                added += 1
            if previous and s.kind == BezierKind.CUBIC:
                if closing:
                    result._knots[start].in_x = rest.p2.x
                    result._knots[start].in_y = rest.p2.y
                else:
                    pending = True
                    incoming = rest.p2
        if closing and path.compound():
            result.close_loop(start)
            start = result.count()
    if not added:
        return 0
    result.closed = path.closed
    result.even_odd = path.even_odd
    result.revision = path.revision+1
    var paint = book.path_paint(slot)
    _ = measure_curve(result,paint.width,paint.filled,paint.outline)
    draft.focus = focus
    draft.path = result^
    draft.chosen = selected^
    draft.count = added if new_only else draft.count+added
    draft._basis = draft.path._knots.copy()
    draft.changed = draft.path.count()
    return added
