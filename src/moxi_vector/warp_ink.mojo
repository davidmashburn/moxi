"""Bend a pressure centerline while keeping original samples and nib widths."""
from .ink import InkVertex
from .warp import WarpBrush, MAX_DEPTH
from .widths import WIDTH_LIMIT


def _map(p: InkVertex, field: WarpBrush) -> InkVertex:
    var moved = field.move(p)
    return InkVertex(moved.x,moved.y,p.width)


def _mix(a: InkVertex, b: InkVertex, t: Float64) -> InkVertex:
    return InkVertex(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.width+(b.width-a.width)*t)


@fieldwise_init
struct _Interval(ImplicitlyCopyable):
    var a: InkVertex
    var b: InkVertex
    var end: InkVertex
    var depth: Int


def warp_ink(source: List[InkVertex], field: WarpBrush, scale: Float64,
             limit: Int = WIDTH_LIMIT) raises -> List[InkVertex]:
    if not (1 <= len(source) <= limit <= WIDTH_LIMIT and field.valid() and 1e-6 <= scale <= 1e6):
        raise Error("Invalid ink brush")
    var result = List[InkVertex](capacity=len(source))
    var stack = List[_Interval](capacity=MAX_DEPTH+1)
    var tolerance = (0.10/scale)**2
    var radius2 = field.radius*field.radius
    var first = _map(source[0],field)
    var changed = first.x != source[0].x or first.y != source[0].y
    result.append(first)
    for i in range(1,len(source)):
        var end = _map(source[i],field)
        stack.append(_Interval(source[i-1],source[i],end,0))
        while len(stack):
            var part = stack.pop()
            var a = part.a
            var b = part.b
            var start = result[len(result)-1]
            var dx = b.x-a.x
            var dy = b.y-a.y
            var d2 = dx*dx+dy*dy
            var split = False
            if d2 > 0:
                var t = max(0.0,min(1.0,((field.x-a.x)*dx+(field.y-a.y)*dy)/d2))
                var x = a.x+t*dx-field.x
                var y = a.y+t*dy-field.y
                if x*x+y*y < radius2:
                    # Endpoints and midpoint alone can miss the entire brush.
                    split = d2 > radius2/16
                    if not split:
                        for k in range(1,4):
                            var u = Float64(k)/4
                            var expected = _map(_mix(a,b,u),field)
                            var linear = _mix(start,part.end,u)
                            var ex = expected.x-linear.x
                            var ey = expected.y-linear.y
                            if ex*ex+ey*ey > tolerance:
                                split = True
                                break
            if split:
                # Leave room for every pending endpoint and untouched sample.
                # Thus the binary tree has fewer than 2*limit visits in total.
                if part.depth >= MAX_DEPTH or len(result)+len(stack)+2+len(source)-1-i > limit:
                    raise Error("Too many pressure samples")
                var m = _mix(a,b,0.5)
                stack.append(_Interval(m,b,part.end,part.depth+1))
                stack.append(_Interval(a,m,_map(m,field),part.depth+1))
            else:
                changed = changed or part.end.x != b.x or part.end.y != b.y
                result.append(part.end)
    if not changed:
        raise Error("Drag closer to the stroke")
    for p in result:
        if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12 and p.width > 0 and p.width <= 1e6):
            raise Error("Invalid pressure sample")
    return result^
