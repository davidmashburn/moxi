"""Remove one anchor only when its two edges admit a close replacement."""
from std.math import isfinite, sqrt
from .bezier import BezierKind, BezierSegment, BezierPath, _halves, _mix
from .ink import InkVertex
from .reshape import PathPatch, PathChange


def _length(a: InkVertex, b: InkVertex) -> Float64:
    var x = a.x-b.x
    var y = a.y-b.y
    return sqrt(x*x+y*y)


def _elevate(s: BezierSegment) -> BezierSegment:
    if s.kind == BezierKind.CUBIC:
        return s
    return BezierSegment(s.p0,_mix(s.p0,s.p3,1.0/3),_mix(s.p3,s.p0,1.0/3),s.p3,BezierKind.CUBIC)


def _difference(a: InkVertex, b: InkVertex) -> InkVertex:
    return InkVertex(a.x-b.x,a.y-b.y,0)


def _squared(p: InkVertex) -> Float64:
    return p.x*p.x+p.y*p.y


def _bound(s: BezierSegment) -> Float64:
    return max(max(_squared(s.p0),_squared(s.p1)),max(_squared(s.p2),_squared(s.p3)))


def _error(a: BezierSegment, b: BezierSegment) -> Float64:
    # The difference is itself cubic. Its convex hull bounds the deviation
    # everywhere, including between the samples used to estimate controls.
    var d = BezierSegment(_difference(a.p0,b.p0),_difference(a.p1,b.p1),
                          _difference(a.p2,b.p2),_difference(a.p3,b.p3),BezierKind.CUBIC)
    var halves = _halves(d)
    return max(_bound(halves[0]),_bound(halves[1]))


def _residual(a: BezierSegment, b: BezierSegment, s: BezierSegment, t: Float64) -> Float64:
    var l = _mix(s.p0,s.p1,t)
    var m = _mix(s.p1,s.p2,t)
    var r = _mix(s.p2,s.p3,t)
    var p = _mix(l,m,t)
    var q = _mix(m,r,t)
    var node = _mix(p,q,t)
    return max(_error(a,BezierSegment(s.p0,l,p,node,s.kind)),
               _error(b,BezierSegment(node,q,r,s.p3,s.kind)))


def _fit(a: BezierSegment, b: BezierSegment, t: Float64) -> BezierSegment:
    # Constrain both end tangent directions. Solve only for their lengths.
    # Subtract a common origin before the fit to handle translated artwork.
    var left = _difference(a.p1,a.p0)
    var right = _difference(b.p2,b.p3)
    var chord = _difference(b.p3,a.p0)
    var ll = Float64(0)
    var lr = Float64(0)
    var rr = Float64(0)
    var lq = Float64(0)
    var rq = Float64(0)
    for i in range(1,16):
        var u = Float64(i)/16
        var v = 1-u
        var source = a.at(u/t) if u < t else b.at((u-t)/(1-t))
        var w = u*u*(3-2*u)
        var qx = (source.x-a.p0.x)-w*chord.x
        var qy = (source.y-a.p0.y)-w*chord.y
        var l = 3*v*v*u
        var r = 3*u*u*v
        ll += l*l*_squared(left)
        lr += l*r*(left.x*right.x+left.y*right.y)
        rr += r*r*_squared(right)
        lq += l*(left.x*qx+left.y*qy)
        rq += r*(right.x*qx+right.y*qy)
    var det = ll*rr-lr*lr
    # An untouched subdivision can be inverted even at a stationary endpoint.
    var x = 1/t
    var y = 1/(1-t)
    if det > 0:
        x = max(0.0,(lq*rr-rq*lr)/det)
        y = max(0.0,(rq*ll-lq*lr)/det)
    return BezierSegment(a.p0,_mix(a.p0,a.p1,x),_mix(b.p3,b.p2,y),b.p3,BezierKind.CUBIC)


def smart_delete(path: BezierPath, index: Int, tolerance: Float64) raises -> PathPatch:
    var n = path.count()
    if (n <= 2 or not 0 <= index < n or not isfinite(tolerance) or tolerance <= 0 or tolerance > 1e12
            or (not path.closed and (index == 0 or index == n-1))):
        raise Error("Select a node between two segments")
    var error = Float64(0)
    var candidate = try_refit(path,index,tolerance,error)
    if not candidate:
        raise Error("Keep this node to preserve the curve")
    return candidate.value()


def try_refit(path: BezierPath, index: Int, tolerance: Float64,
              mut error: Float64) -> Optional[PathPatch]:
    """Caller supplies an interior node. Return the actual conservative bound."""
    var n = path.count()
    if path.compound():
        return None
    var before = path._segment((index+n-1)%n)
    var after = path._segment(index)
    var a = _elevate(before)
    var b = _elevate(after)
    var patch = PathPatch.at(path,index,PathChange.REFIT)
    if before.kind == BezierKind.LINE and after.kind == BezierKind.LINE:
        # The displacement varies linearly on each side of the projection.
        # Its maximum occurs at the deleted node, even for a zero-length chord.
        var u = _difference(b.p3,a.p0)
        var v = _difference(a.p3,a.p0)
        var norm = _squared(u)
        var t = max(0.0,min(1.0,(v.x*u.x+v.y*u.y)/norm)) if norm > 0 else Float64(0)
        error = _length(v,InkVertex(t*u.x,t*u.y,0))
        if t > 0 and t < 1 and error <= tolerance:
            return patch
        return None
    var score = tolerance*tolerance
    var found = False
    for i in range(5):
        # At a true subdivision the two middle handles give t : (1-t).
        var l = _length(a.p2,a.p3)
        var r = _length(b.p1,b.p0)
        if i == 1:
            l = _length(a.p0,a.p3)
            r = _length(b.p0,b.p3)
        elif i == 2 or i == 3:
            # For a stationary join try higher derivatives. At a true split
            # their magnitudes scale as t² and t³ on the left and likewise
            # with (1-t) on the right. Differences avoid a large origin.
            var la = _difference(a.p3,a.p2)
            var lb = _difference(a.p2,a.p1)
            var ra = _difference(b.p0,b.p1)
            var rb = _difference(b.p1,b.p2)
            if i == 2:
                l = sqrt(_length(la,lb))
                r = sqrt(_length(ra,rb))
            else:
                l = _length(_difference(la,lb),_difference(lb,_difference(a.p1,a.p0)))**(1.0/3)
                r = _length(_difference(ra,rb),_difference(rb,_difference(b.p2,b.p3)))**(1.0/3)
        var t = l/(l+r) if i < 4 and l+r > 0 else Float64(0.5)
        if t <= 0 or t >= 1:
            continue
        var joined = _fit(a,b,t)
        var residual = _residual(a,b,joined,t)
        if residual <= score:
            patch.b.outgoing = BezierKind.CUBIC
            patch.b.out_x = joined.p1.x
            patch.b.out_y = joined.p1.y
            patch.b.in_x = joined.p2.x
            patch.b.in_y = joined.p2.y
            score = residual
            found = True
    if not found or not patch.valid(path):
        return None
    error = sqrt(score)
    return patch
