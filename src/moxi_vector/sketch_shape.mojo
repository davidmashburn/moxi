"""Conservative Pencil recognition on lift. An empty path means keep drawing freehand."""
from std.math import atan2, cos, sin, sqrt
from .bezier import BezierPath, BezierKnot
from .ink import InkVertex
from .shapes import ShapeKind, shape_path

comptime MAX_SAMPLES = 4096
comptime MIN_SPAN = 16
comptime MIN_SIDE = 10


def _distance2(a: InkVertex, b: InkVertex) -> Float64:
    return (b.x-a.x)**2+(b.y-a.y)**2


def _farthest(p: List[InkVertex], start: Int) -> Int:
    var best = Float64(0)
    var index = start
    for i in range(len(p)):
        var d = _distance2(p[i],p[start])
        if d > best:
            best = d
            index = i
    return index


def _peak(p: List[InkVertex], a: Int, b: Int) -> Int:
    # Between two opposing extremities, find the largest departure in order.
    var dx = p[b].x-p[a].x
    var dy = p[b].y-p[a].y
    var best = Float64(0)
    var index = a
    for j in range(a+1,b if b > a else b+len(p)):
        var i = j%len(p)
        var cross = abs(dx*(p[i].y-p[a].y)-dy*(p[i].x-p[a].x))
        if cross > best:
            best = cross
            index = i
    return index


def _edge(p: List[InkVertex], first: Int, last: Int, a: InkVertex, b: InkVertex,
          tolerance: Float64) -> Bool:
    """Test all positions, including the seam. Limit cumulative backtracking
    from the furthest progress so a slow retrace cannot pass in small steps.
    """
    var dx = b.x-a.x
    var dy = b.y-a.y
    var length2 = dx*dx+dy*dy
    if length2 <= 0:
        return False
    var margin = tolerance*sqrt(length2)
    var progress = Float64(0)
    for j in range(first,1+(last if last > first else last+len(p))):
        var i = j%len(p)
        var x = p[i].x-a.x
        var y = p[i].y-a.y
        var along = dx*x+dy*y
        if abs(dx*y-dy*x) > margin or along < progress-margin or along > length2+margin:
            return False
        progress = max(progress,along)
    return True


def _square_up(mut v: List[InkVertex], tolerance: Float64) -> Bool:
    # Average opposing edge vectors. Fit two perpendicular directions,
    # weighting each measured direction by its edge length squared.
    var ux = (v[1].x-v[0].x+v[2].x-v[3].x)/2
    var uy = (v[1].y-v[0].y+v[2].y-v[3].y)/2
    var vx = (v[3].x-v[0].x+v[2].x-v[1].x)/2
    var vy = (v[3].y-v[0].y+v[2].y-v[1].y)/2
    var uu = ux*ux+uy*uy
    var vv = vx*vx+vy*vy
    var dot = ux*vx+uy*vy
    if uu <= 0 or vv <= 0 or dot*dot > 0.025*uu*vv:
        return False
    var angle = atan2(2*(ux*uy-vx*vy),ux*ux-uy*uy+vy*vy-vx*vx)/2
    var c = cos(angle)
    var s = sin(angle)
    var w = (ux*c+uy*s)/2
    var h = (vy*c-vx*s)/2
    var cx = v[0].x+((v[1].x-v[0].x)+(v[2].x-v[0].x)+(v[3].x-v[0].x))/4
    var cy = v[0].y+((v[1].y-v[0].y)+(v[2].y-v[0].y)+(v[3].y-v[0].y))/4
    for i in range(4):
        var u = w if i == 1 or i == 2 else -w
        var t = h if i >= 2 else -h
        var q = InkVertex(cx+c*u-s*t,cy+s*u+c*t,0)
        if _distance2(q,v[i]) > tolerance*tolerance:
            return False
        v[i] = q
    return True


def _polygon(p: List[InkVertex], scale: Float64) raises -> BezierPath:
    var a = _farthest(p,0)
    var b = _farthest(p,a)
    var span = sqrt(_distance2(p[a],p[b]))
    if span*scale < MIN_SPAN:
        return BezierPath()
    var t = min(10.0/scale,max(1.75/scale,0.035*span))
    var ids: List[Int] = [a]
    if not _edge(p,a,b,p[a],p[b],t):
        ids.append(_peak(p,a,b))
    ids.append(b)
    if not _edge(p,b,a,p[b],p[a],t):
        ids.append(_peak(p,b,a))
    var n = len(ids)
    if n < 3:
        return BezierPath()
    var v = List[InkVertex](capacity=n)
    var shortest = span
    var first = 0
    for i in range(n):
        v.append(p[ids[i]])
        shortest = min(shortest,sqrt(_distance2(p[ids[i]],p[ids[(i+1)%n]])))
        if _distance2(v[i],p[0]) < _distance2(v[first],p[0]):
            first = i
    if shortest*scale < MIN_SIDE:
        return BezierPath()
    t = min(t,0.105*shortest)
    if n == 4:
        if not _square_up(v,t):
            return BezierPath()
    else:
        var area2 = abs((v[1].x-v[0].x)*(v[2].y-v[0].y)-(v[1].y-v[0].y)*(v[2].x-v[0].x))
        if area2 < span*max(2*t,MIN_SIDE/scale):
            return BezierPath()
    var path = BezierPath()
    for i in range(n):
        var j = (first+i)%n
        var k = (j+1)%n
        if not _edge(p,ids[j],ids[k],v[j],v[k],t):
            return BezierPath()
        path.append_line(v[j].x,v[j].y)
    path.set_closed(True)
    return path^

def _oval(p: List[InkVertex], scale: Float64) raises -> BezierPath:
    # Polygon area moments in local coordinates give equal weight to a
    # region whether a contact paused, skated or delivered coalesced samples.
    var n = len(p)
    if n < 10:
        return BezierPath()
    var ox = p[0].x
    var oy = p[0].y
    var area = Float64(0)
    var mx = Float64(0)
    var my = Float64(0)
    var xx = Float64(0)
    var yy = Float64(0)
    var xy = Float64(0)
    for i in range(1,n-1):
        var x = p[i].x-ox
        var y = p[i].y-oy
        var u = p[i+1].x-ox
        var v = p[i+1].y-oy
        var cross = x*v-y*u
        area += cross
        mx += cross*(x+u)
        my += cross*(y+v)
        xx += cross*(x*x+x*u+u*u)
        yy += cross*(y*y+y*v+v*v)
        xy += cross*((x+u)*(y+v)+x*y+u*v)
    if abs(area)*scale*scale < MIN_SIDE*MIN_SPAN:
        return BezierPath()
    mx /= 3*area
    my /= 3*area
    xx = xx/(6*area)-mx*mx
    yy = yy/(6*area)-my*my
    xy = xy/(12*area)-mx*my
    var diff = sqrt((xx-yy)**2+4*xy*xy)
    var major2 = 2*(xx+yy+diff)
    var minor2 = 2*(xx+yy-diff)
    if minor2 <= 0 or major2*scale*scale < 0.25*MIN_SPAN*MIN_SPAN or minor2*scale*scale < 0.25*MIN_SIDE*MIN_SIDE:
        return BezierPath()
    var angle = atan2(2*xy,xx-yy)/2 if diff > 0 else Float64(0)
    var c = cos(angle)
    var s = sin(angle)
    var rx = sqrt(major2)
    var ry = sqrt(minor2)
    var direction = Float64(1 if area > 0 else -1)
    var last_x = Float64(0)
    var last_y = Float64(0)
    var last_r = Float64(0)
    var travel = Float64(0)
    var furthest = Float64(0)
    var weight = Float64(0)
    var radius = Float64(0)
    var first_x = Float64(0)
    var first_y = Float64(0)
    var previous = 0
    for i in range(n+1):
        # Integrate from corner to corner. Subdividing a straight chord
        # must not shrink the fitted axes or disguise an angular gap.
        if 0 < i < n:
            var dx = p[i].x-p[previous].x
            var dy = p[i].y-p[previous].y
            var ex = p[(i+1)%n].x-p[i].x
            var ey = p[(i+1)%n].y-p[i].y
            if abs(dx*ey-dy*ex) <= 1e-8*(dx*ex+dy*ey):
                continue
        previous = i
        var x = (p[i%n].x-ox)-mx
        var y = (p[i%n].y-oy)-my
        var u = (x*c+y*s)/rx
        var v = (y*c-x*s)/ry
        var r = sqrt(u*u+v*v)
        if not 0.88 <= r <= 1.12:
            return BezierPath()
        if i == 0:
            first_x = u/r
            first_y = v/r
        else:
            var dot = u*last_x+v*last_y
            if dot < 0.77*r*last_r:
                return BezierPath()
            var delta = direction*atan2(v*last_x-u*last_y,dot)
            travel += delta
            if travel < furthest-0.14:
                return BezierPath()
            furthest = max(furthest,travel)
            weight += abs(delta)
            radius += abs(delta)*(r+last_r)/2
        last_x = u
        last_y = v
        last_r = r
    # Reject a scribble made of many individually small reversals.
    if not 6.28 < travel < 6.29 or weight > 1.25*travel:
        return BezierPath()
    # Compensate for the area lost to straight chords. Carry the start
    # position and winding through the unit-circle template into the fit.
    rx *= radius/weight
    ry *= radius/weight
    var unit = shape_path(ShapeKind.ELLIPSE,-1,-1,1,1)
    var ax = direction*(-rx*first_y*c-ry*first_x*s)
    var ay = direction*(-rx*first_y*s+ry*first_x*c)
    var bx = -rx*first_x*c+ry*first_y*s
    var by = -rx*first_x*s-ry*first_y*c
    var cx = ox+mx
    var cy = oy+my
    for i in range(unit.count()):
        var k = unit._knots[i]
        unit.set_knot(i,BezierKnot(cx+ax*k.x+bx*k.y,cy+ay*k.x+by*k.y,
                                   cx+ax*k.in_x+bx*k.in_y,cy+ay*k.in_x+by*k.in_y,
                                   cx+ax*k.out_x+bx*k.out_y,cy+ay*k.out_x+by*k.out_y,k.outgoing))
    return unit^


def recognize(points: List[InkVertex], scale: Float64, closed: Bool) raises -> BezierPath:
    """Recognize only the closure the caller already accepted."""
    var n = len(points)
    if not 2 <= n <= MAX_SAMPLES or not 1e-6 <= scale <= 1e6:
        return BezierPath()
    for p in points:
        if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12):
            return BezierPath()
    if closed:
        var path = _polygon(points,scale)
        if path.count():
            return path^
        return _oval(points,scale)
    var a = points[0]
    var b = points[n-1]
    var length = sqrt(_distance2(a,b))
    var t = min(6.0/scale,max(1.5/scale,length*0.025))
    var line = BezierPath()
    if length*scale >= MIN_SPAN and _edge(points,0,n-1,a,b,t):
        line.append_line(a.x,a.y)
        line.append_line(b.x,b.y)
    return line^
