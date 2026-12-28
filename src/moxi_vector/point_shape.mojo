"""Change selected tangents or edges without touching the path topology."""
from .anchor_set import AnchorSet, copy_geometry
from .bezier import BezierKind, BezierPath
from .reshape import Tangent, shape_node
from .studio import Studio, measure_curve


@fieldwise_init
struct PointShape(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime CORNER = Self(0)
    comptime SMOOTH = Self(1)
    comptime SYMMETRIC = Self(2)
    comptime LINE = Self(3)
    comptime CURVE = Self(4)


def _convert(mut path: BezierPath, i: Int, j: Int, straight: Bool):
    var a = path._knots[i]
    var b = path._knots[j]
    if straight:
        path._knots[i].outgoing = BezierKind.LINE
    elif a.outgoing == BezierKind.LINE:
        # Ignore any handles left over from an old cubic on this edge.
        path._knots[i].outgoing = BezierKind.CUBIC
        path._knots[i].out_x = a.x+(b.x-a.x)/3
        path._knots[i].out_y = a.y+(b.y-a.y)/3
        path._knots[j].in_x = b.x+(a.x-b.x)/3
        path._knots[j].in_y = b.y+(a.y-b.y)/3


def shape_points(mut draft: AnchorSet, book: Studio, slot: Int, mode: PointShape) raises -> Int:
    if not PointShape.CORNER.value <= mode.value <= PointShape.CURVE.value:
        raise Error("Unknown handle operation")
    var result = copy_geometry(draft.path)
    if mode == PointShape.LINE or mode == PointShape.CURVE:
        for i in range(result.segment_count()):
            var j = result.next_index(i)
            if draft.chosen[i] and draft.chosen[j]:
                _convert(result,i,j,mode == PointShape.LINE)
    else:
        # Always derive directions from the input. An adjacent selected
        # anchor may already have promoted the outgoing edge in result.
        for i in range(result.count()):
            if not draft.chosen[i]:
                continue
            var patch = shape_node(draft.path,i,Tangent(mode.value),True)
            var k = patch.b
            if patch.a.outgoing == BezierKind.CUBIC and (result.closed or i):
                result._knots[patch.index].outgoing = BezierKind.CUBIC
            if result._knots[i].outgoing == BezierKind.CUBIC:
                k.outgoing = BezierKind.CUBIC
            result._knots[i] = k
        # At the far end of a newly curved segment an unselected knot
        # may still have a dormant control. Leave that end retracted.
        for i in range(result.segment_count()):
            if (draft.path._knots[i].outgoing == BezierKind.LINE
                    and result._knots[i].outgoing == BezierKind.CUBIC):
                var j = result.next_index(i)
                if not draft.chosen[i]:
                    result._knots[i].out_x = result._knots[i].x
                    result._knots[i].out_y = result._knots[i].y
                if not draft.chosen[j]:
                    result._knots[j].in_x = result._knots[j].x
                    result._knots[j].in_y = result._knots[j].y
    var changes = 0
    for i in range(result.count()):
        changes += Int(result._knots[i] != draft.path._knots[i])
    if not changes:
        return 0
    result.revision = draft.path.revision+1
    var paint = book.path_paint(slot)
    _ = measure_curve(result,paint.width,paint.filled,paint.outline)
    draft.path = result^
    draft._basis = draft.path._knots.copy()
    draft.recount(book.curves[Int(book.marks[slot].curve)])
    return changes
