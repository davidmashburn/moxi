"""Whole-contour operations on author knots. Coordinates are never flattened."""
from .bezier import BezierPath, BezierKnot, BezierKind


def oriented(path: BezierPath, i: Int, reverse: Bool) -> BezierKnot:
    if not reverse:
        return path._knots[i]
    var n = path.count()
    var source = n-1-i
    var knot = path._knots[source]
    swap(knot.in_x,knot.out_x)
    swap(knot.in_y,knot.out_y)
    # Even an open path has a dormant outgoing kind at the last anchor.
    # On reversal the original first anchor becomes the last in its loop.
    # Its predecessor owns both the closing segment and the boundary length.
    var prev = path.previous_index(source)
    knot.outgoing = path._knots[prev].outgoing
    knot.loop = path._knots[prev].loop
    return knot


def reverse_direction(mut path: BezierPath):
    var knots = List[BezierKnot](capacity=path.count())
    for i in range(path.count()):
        knots.append(oriented(path,i,True))
    path._knots = knots^
    path.revision += 1


def shifted(var k: BezierKnot, x: Float64, y: Float64) -> BezierKnot:
    k.x += x
    k.in_x += x
    k.out_x += x
    k.y += y
    k.in_y += y
    k.out_y += y
    return k


def cut(path: BezierPath, index: Int, x: Float64, y: Float64,
        mut a: BezierPath, mut b: BezierPath) raises:
    var n = path.count()
    if path.compound() or not 0 <= index < n or (not path.closed and (index == 0 or index == n-1)):
        raise Error("Cut at an interior node")
    if path.closed:
        # Duplicate the selected anchor so even a cubic closing edge survives.
        for i in range(n+1):
            a.append_knot(path._knots[(index+i)%n])
    else:
        for i in range(index+1):
            a.append_knot(path._knots[i])
        # The appended object starts without a placement record.
        for i in range(index,n):
            b.append_knot(shifted(path._knots[i],x,y))


def nearest_ends(a: BezierPath, b: BezierPath, dx: Float64, dy: Float64) -> Int:
    """Bit 0 reverses the first path. Bit 1 reverses the second."""
    var best = 0
    var distance = Float64(0)
    for bits in range(4):
        var p = a._knots[0 if (bits&1)!=0 else a.count()-1]
        var q = b._knots[b.count()-1 if (bits&2)!=0 else 0]
        var x = p.x-(q.x+dx)
        var y = p.y-(q.y+dy)
        var d = x*x+y*y
        if bits == 0 or d < distance:
            best = bits
            distance = d
    return best


def connect(a: BezierPath, b: BezierPath, dx: Float64, dy: Float64,
            bits: Int, limit: Int) raises -> BezierPath:
    if a.closed or b.closed or not 0 <= bits < 4:
        raise Error("Join two open outlines")
    var joined = BezierPath(limit)
    for i in range(a.count()):
        joined.append_knot(oriented(a,i,(bits&1)!=0))
    for i in range(b.count()):
        var k = shifted(oriented(b,i,(bits&2)!=0),dx,dy)
        if i == 0:
            ref last = joined._knots[a.count()-1]
            if last.x == k.x and last.y == k.y:
                last.out_x = k.out_x
                last.out_y = k.out_y
                last.outgoing = k.outgoing
                continue
            last.outgoing = BezierKind.LINE
        joined.append_knot(k)
    return joined^
