"""Open intervals of a pointer segment inside bounded vector cells."""
from .boolean import _crossing
from .cell_fit import BoundaryFit
from .cells import Cells
from .faces import Faces
from .ink import InkVertex
from .polygon import _same, _turn


@fieldwise_init
struct _Cut(ImplicitlyCopyable):
    var t: Float64
    var blocked: Float64  # A collinear edge occupies [t,blocked].


def _insert(mut cuts: List[_Cut], t: Float64, blocked: Float64 = 0):
    if t < 0 or t >= 1:
        return
    var low = 0
    var high = len(cuts)
    while low < high:
        var mid = (low+high)//2
        if cuts[mid].t < t:
            low = mid+1
        else:
            high = mid
    if low < len(cuts) and cuts[low].t == t:
        cuts[low].blocked = max(blocked,cuts[low].blocked)
        return
    cuts.insert(low,_Cut(t,blocked))


def _along(p: InkVertex, q: InkVertex, v: InkVertex) -> Float64:
    if abs(q.x-p.x) >= abs(q.y-p.y):
        return (v.x-p.x)/(q.x-p.x)
    return (v.y-p.y)/(q.y-p.y)


def _cuts(graph: Cells, p: InkVertex, q: InkVertex) raises -> List[_Cut]:
    var cuts: List[_Cut] = [_Cut(0,0)]
    var left = min(p.x,q.x)
    var right = max(p.x,q.x)
    var top = min(p.y,q.y)
    var bottom = max(p.y,q.y)
    for loop in graph.loops:
        var a = loop[len(loop)-1]
        for b in loop:
            if (max(a.x,b.x) >= left and min(a.x,b.x) <= right
                    and max(a.y,b.y) >= top and min(a.y,b.y) <= bottom):
                var u = _turn(p,q,a)
                var v = _turn(p,q,b)
                if not u and not v:
                    # Midpoints computed on a diagonal seam can round into
                    # either neighbor. Exclude the overlap explicitly.
                    var s = _along(p,q,a)
                    var t = _along(p,q,b)
                    var start = max(Float64(0),min(s,t))
                    var stop = min(Float64(1),max(s,t))
                    if start < stop:
                        _insert(cuts,start,stop)
                        _insert(cuts,stop)
                elif not u or not v:
                    _insert(cuts,_along(p,q,a if not u else b))
                elif u != v and _turn(a,b,p)*_turn(a,b,q) < 0:
                    # Visit either direction of a shared side identically.
                    var hit = _crossing(p,q,a,b) if u < 0 else _crossing(p,q,b,a)
                    _insert(cuts,_along(p,q,hit))
            a = b
    cuts.append(_Cut(1,0))
    return cuts^


def sweep_cells(graph: Cells, fit: BoundaryFit, p: InkVertex, q: InkVertex) raises -> UInt64:
    """At most 64 faces. Every hit needs a witness away from uncertain curves."""
    if _same(p,q) or not len(graph.loops):
        return 0
    var cuts = _cuts(graph,p,q)
    var mask: UInt64 = 0
    var blocked: Float64 = 0
    for i in range(len(cuts)-1):
        blocked = max(blocked,cuts[i].blocked)
        var a = cuts[i].t
        var b = cuts[i+1].t
        if a < blocked or b-a <= 1e-14:
            continue
        # Every point in this open interval belongs to the same polygonal
        # cell. A short interval near a curved edge may be ambiguous.
        for j in range(3):
            var t = (a+b)/2
            if j:
                t = (t+(a if j == 1 else b))/2
            var x = p.x+t*(q.x-p.x)
            var y = p.y+t*(q.y-p.y)
            if fit.uncertain(x,y):
                continue
            var cell = graph.hit(x,y)
            if cell >= 0:
                mask |= Faces.bit(cell)
            break
    return mask
