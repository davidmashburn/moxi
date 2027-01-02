"""Conservative Pencil recognition on lift. An empty path means keep drawing freehand."""
from std.math import atan2, ceil, cos, sin, sqrt
from .arcs import EllipticArc, PI
from .bezier import BezierPath, BezierKnot
from .ink import InkSample, InkVertex
from .predicates import segments_intersect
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


def _peak(p: List[InkVertex], a: Int, b: Int, regular: Bool = False) -> Int:
    # Between two opposing extremities, find the largest departure in order.
    var dx = p[b].x-p[a].x
    var dy = p[b].y-p[a].y
    var best = Float64(0)
    var index = a
    for j in range(a+1,b if b > a else b+len(p)):
        var i = j%len(p)
        var cross = abs(dx*(p[i].y-p[a].y)-dy*(p[i].x-p[a].x))
        if regular:
            # On a three-side arc the middle edge parallels the chord.
            # Favor its ends over a noisy sample halfway along that edge.
            # The slope stays below tan(pi/8) to keep the middle corner
            # on a four-side arc of an octagon.
            var along = dx*(p[i].x-p[a].x)+dy*(p[i].y-p[a].y)
            var norm = dx*dx+dy*dy
            cross += 0.30*max(0.0,abs(along-0.5*norm)-0.1*norm)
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


def _regular(p: List[InkVertex], left: Int, right: Int, scale: Float64,
             tolerance: Float64) raises -> BezierPath:
    # The two extreme points split a regular 5..8-gon into arcs of at
    # most four edges. Each half of those arcs has at most one more turn.
    var quarters: List[Int] = [left,_peak(p,left,right,True),right,_peak(p,right,left,True)]
    var ids = List[Int](capacity=8)
    for i in range(4):
        var a = quarters[i]
        var b = quarters[(i+1)%4]
        if a == b:
            return BezierPath()
        ids.append(a)
        if not _edge(p,a,b,p[a],p[b],tolerance):
            var corner = _peak(p,a,b)
            if corner == a:
                return BezierPath()
            ids.append(corner)
    var n = len(ids)
    if n < 5:
        return BezierPath()

    # Refine each turn against the chord through its two neighbors.
    # Do this simultaneously, so the choice of first edge has no effect.
    var corners = List[Int](capacity=n)
    for i in range(n):
        var prev = ids[(i+n-1)%n]
        var corner = _peak(p,prev,ids[(i+1)%n])
        if corner == prev:
            return BezierPath()
        corners.append(corner)
    return _fit_radial[False](p,corners,scale,tolerance)


def _star(p: List[InkVertex], a: Int, b: Int, scale: Float64,
          tolerance: Float64) raises -> BezierPath:
    """Fit alternating tips and valleys to a single closed outline."""
    # The diameter joins two tips. Split each arc at its deepest turn.
    # Stop after 16 corners regardless of the length of a scribble.
    comptime MAX_CORNERS = 16
    var ids: List[Int] = [a,b]
    var edge = 0
    while edge < len(ids):
        var first = ids[edge]
        var last = ids[(edge+1)%len(ids)]
        if _edge(p,first,last,p[first],p[last],tolerance):
            edge += 1
            continue
        if len(ids) >= MAX_CORNERS:
            return BezierPath()
        var corner = _peak(p,first,last)
        if corner == first:
            return BezierPath()
        ids.insert(edge+1,corner)
    var n = len(ids)
    if n < 8 or n%2:
        return BezierPath()

    return _fit_radial[True](p,ids,scale,tolerance)


def _fit_radial[star: Bool](p: List[InkVertex], ids: List[Int], scale: Float64,
                            tolerance: Float64) raises -> BezierPath:
    var n = len(ids)
    var tips = n//2 if star else n
    # Fit translation, rotation and uniform scale to the ordered corners.
    # Working relative to the first vertex also keeps distant drawings stable.
    var o = p[ids[0]]
    var cx = Float64(0)
    var cy = Float64(0)
    var area = Float64(0)
    var first = 0
    for i in range(n):
        var q = p[ids[i]]
        var r = p[ids[(i+1)%n]]
        cx += q.x-o.x
        cy += q.y-o.y
        area += (q.x-o.x)*(r.y-o.y)-(q.y-o.y)*(r.x-o.x)
        if _distance2(q,p[0]) < _distance2(p[ids[first]],p[0]):
            first = i
    cx /= Float64(n)
    cy /= Float64(n)
    var step = (2*PI if area > 0 else -2*PI)/Float64(n)
    var ux = Float64(0)
    var uy = Float64(0)
    var v = List[InkVertex](capacity=n)
    for i in range(n):
        var c = cos(step*Float64(i))
        var s = sin(step*Float64(i))
        v.append(InkVertex(c,s,0))
        if not star or i%2 == 0:
            var x = (p[ids[i]].x-o.x)-cx
            var y = (p[ids[i]].y-o.y)-cy
            ux += c*x+s*y
            uy += c*y-s*x
    ux /= Float64(tips)
    uy /= Float64(tips)
    var radius2 = ux*ux+uy*uy
    if radius2 <= 0:
        return BezierPath()
    var ratio = Float64(1)
    for i in range(n):
        var u = v[i]
        v[i] = InkVertex(ux*u.x-uy*u.y,uy*u.x+ux*u.y,0)
    var side = 2*sqrt(radius2)*sin(PI/Float64(n))
    comptime if star:
        # The tips give the orientation. Project the valleys onto their
        # bisectors to estimate a common inner radius.
        ratio = 0
        for i in range(1,n,2):
            var x = (p[ids[i]].x-o.x)-cx
            var y = (p[ids[i]].y-o.y)-cy
            ratio += x*v[i].x+y*v[i].y
        ratio /= radius2*Float64(tips)
        # Require distinct, concave valleys. A circle, a regular polygon
        # or a retraced five-line pentagram must keep its usual fit.
        if not 0.2 <= ratio <= min(0.72,cos(step)-0.12):
            return BezierPath()
        side = sqrt(radius2*(1+ratio*ratio-2*ratio*cos(step)))
    if side*scale < MIN_SIDE:
        return BezierPath()
    var t = min(tolerance,(0.10 if star else 0.06)*side)
    for i in range(n):
        var factor = ratio if i%2 else Float64(1)
        v[i] = InkVertex(o.x+(cx+factor*v[i].x),o.y+(cy+factor*v[i].y),0)
        if _distance2(v[i],p[ids[i]]) > t*t:
            return BezierPath()
    comptime if not star:
        # A wobbly circle can put all eight peaks on an octagon while
        # bowing just inside the per-sample tolerance on every side.
        var trace_area = Float64(0)
        for i in range(len(p)):
            var q = p[i]
            var r = p[(i+1)%len(p)]
            trace_area += (q.x-o.x)*(r.y-o.y)-(q.y-o.y)*(r.x-o.x)
        if abs(trace_area-area) > 0.04*abs(area):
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
    if n == 4:
        var regular = _regular(p,a,b,scale,t)
        if regular.count():
            return regular^
        if len(p) >= 8:
            var star = _star(p,a,b,scale,t)
            if star.count():
                return star^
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


def _straight_end(p: List[InkVertex], start: Int, epsilon: Float64) -> Int:
    """Find the last sample in a straight run, ignoring interpolation noise."""
    var a = p[start]
    var i = start+1
    while i < len(p) and _distance2(a,p[i]) <= 16*epsilon*epsilon:
        i += 1
    if i >= len(p):
        return len(p)-1
    # Measure slopes in the frame of the first distinct displacement. A
    # straight run must admit one slope through every sample's tolerance band.
    var ux = p[i].x-a.x
    var uy = p[i].y-a.y
    var length = sqrt(ux*ux+uy*uy)
    var band = epsilon*length
    var low = -epsilon/length
    var high = -low
    var reach = length*length
    for j in range(i+1,len(p)):
        var x = p[j].x-a.x
        var y = p[j].y-a.y
        var along = ux*x+uy*y
        if along < reach-band:
            return j-1
        reach = max(reach,along)
        var across = ux*y-uy*x
        low = max(low,(across-band)/along)
        high = min(high,(across+band)/along)
        if low > high:
            return j-1
    return len(p)-1


def _open_arc(p: List[InkVertex], scale: Float64, chord: Float64) raises -> BezierPath:
    """Fit a circle through contact and lift, with its center on the chord bisector."""
    var n = len(p)
    if n < 7 or chord*scale < MIN_SPAN:
        return BezierPath()
    var a = p[0]
    var b = p[n-1]
    var dx = b.x-a.x
    var dy = b.y-a.y
    var nx = -dy/chord
    var ny = dx/chord
    # In contact-relative coordinates, each point gives one linear equation
    # for the center offset h: q dot (q - chord vector) = 2 h (q dot normal).
    # Weight by the adjacent travel so repeated samples cannot steer the fit.
    var top = Float64(0)
    var bottom = Float64(0)
    var before = sqrt(_distance2(a,p[1]))
    var distance = before
    var peak = Float64(0)
    for i in range(1,n-1):
        var after = sqrt(_distance2(p[i],p[i+1]))
        var x = p[i].x-a.x
        var y = p[i].y-a.y
        var height = nx*x+ny*y
        if abs(height) > abs(peak):
            peak = height
        var weight = (before+after)*height
        top += weight*(x*(x-dx)+y*(y-dy))
        bottom += weight*height
        distance += after
        before = after
    if bottom <= 0:
        return BezierPath()
    var h = top/(2*bottom)
    # Ignore shallow bends before computing the squared radius.
    if abs(h) > 2*chord:
        return BezierPath()
    var cx = dx/2+h*nx
    var cy = dy/2+h*ny
    var r = sqrt(cx*cx+cy*cy)
    var direction = Float64(1 if peak < 0 else -1)
    var angle = 2*atan2(chord/2,direction*h)
    if (not PI/4 <= angle <= 5*PI/3 or distance > 1.16*r*angle):
        return BezierPath()
    var tolerance = min(8.0/scale,min(0.05*r,0.25*(r-direction*h)))
    var last_x = -cx
    var last_y = -cy
    var sweep = Float64(0)
    var high = Float64(0)
    var epsilon = max(0.001*r,1e-15*max(abs(a.x),abs(a.y)))
    var inner2 = (r-tolerance)**2
    var end = _straight_end(p,0,epsilon)
    var edges = 0
    for i in range(1,n):
        var x = (p[i].x-a.x)-cx
        var y = (p[i].y-a.y)-cy
        if abs(sqrt(x*x+y*y)-r) > tolerance:
            return BezierPath()
        # A long chord between two good samples may still cut visibly
        # inside the proposed arc. Check the nearest point on its segment.
        var u = p[i-1].x-p[i].x
        var v = p[i-1].y-p[i].y
        var dot = -(x*u+y*v)
        var span2 = u*u+v*v
        if 0.0 < dot < span2 and (x*v-y*u)**2 < inner2*span2:
            return BezierPath()
        if i < end:
            continue
        var turn = atan2(last_x*y-last_y*x,last_x*x+last_y*y)
        if abs(turn) > PI/6:
            return BezierPath()
        sweep += direction*turn
        high = max(high,sweep)
        if sweep < high-0.08:
            return BezierPath()
        last_x = x
        last_y = y
        if i < n-1:
            end = _straight_end(p,i,epsilon)
        if abs(turn) > 0.0001:
            edges += 1
    if edges < 6 or abs(sweep-angle) > 1e-6:
        return BezierPath()
    var arc = EllipticArc(a.x+cx,a.y+cy,r,0,0,r)
    var path = BezierPath()
    path.append_line(a.x,a.y)
    arc.append(path,(-cx/r,-cy/r),direction*angle,Int(ceil(angle*4/PI)),b.x,b.y)
    return path^


comptime MAX_OPEN_SIDES = 8


def _angular(p: List[InkVertex], scale: Float64) raises -> BezierPath:
    """Straighten a short chain of sharp turns. Keep the sampled vertices.

    Split only a failed edge, at its greatest deviation. Each split adds one
    corner and each successful edge is retired, bounding work even on scribbles.
    """
    var last = len(p)-1
    if last < 4 or _distance2(p[0],p[last])*scale*scale < MIN_SPAN*MIN_SPAN:
        return BezierPath()
    var ids = List[Int](capacity=MAX_OPEN_SIDES+1)
    ids.append(0)
    ids.append(last)
    var i = 0
    while i+1 < len(ids):
        var first = ids[i]
        var end = ids[i+1]
        var a = p[first]
        var b = p[end]
        var length = sqrt(_distance2(a,b))
        var tolerance = min(4.0/scale,max(1.25/scale,length*0.025))
        if not _edge(p,first,end,a,b,tolerance):
            if len(ids) > MAX_OPEN_SIDES or end-first < 4:
                return BezierPath()
            var peak = _peak(p,first,end)
            if peak-first < 2 or end-peak < 2:
                return BezierPath()
            ids.insert(i+1,peak)
            continue
        if length*scale < MIN_SPAN:
            return BezierPath()
        # Require evidence along every side, away from the pen pauses.
        var middle = False
        for j in range(first+1,end):
            var along = (p[j].x-a.x)*(b.x-a.x)+(p[j].y-a.y)*(b.y-a.y)
            if length*length*0.2 <= along <= length*length*0.8:
                middle = True
                break
        if not middle:
            return BezierPath()
        if i:
            # Reject gradual turns and near reversals. A rounded arc should
            # not acquire a handful of corners when it misses the circle fit.
            var prev = p[ids[i-1]]
            var dot = (a.x-prev.x)*(b.x-a.x)+(a.y-prev.y)*(b.y-a.y)
            if abs(dot) > 0.75*length*sqrt(_distance2(prev,a)):
                return BezierPath()
        for j in range(i-1):
            if segments_intersect(p[ids[j]],p[ids[j+1]],a,b):
                return BezierPath()
        i += 1
    if len(ids) < 3:
        return BezierPath()
    var path = BezierPath()
    for index in ids:
        path.append_line(p[index].x,p[index].y)
    return path^


def recognize(points: List[InkVertex], scale: Float64, closed: Bool,
              samples: List[InkSample] = List[InkSample]()) raises -> BezierPath:
    """Recognize only the closure the caller already accepted."""
    var n = len(points)
    if not 2 <= n <= MAX_SAMPLES or not 1e-6 <= scale <= 1e6:
        return BezierPath()
    for p in points:
        if not (abs(p.x) <= 1e12 and abs(p.y) <= 1e12):
            return BezierPath()
    if closed:
        # Local smoothing can soften a sharp turn enough to turn a sparse
        # hexagon into an oval. Look for polygons and stars on the raw
        # stroke first. Keep the filtered fit for all other shapes.
        if n >= 5 and len(samples) == n:
            var raw = List[InkVertex](capacity=n)
            for sample in samples:
                if not sample.valid():
                    break
                raw.append(InkVertex(sample.x,sample.y,0))
            if len(raw) == n:
                var regular = _polygon(raw,scale)
                if regular.count() >= 5:
                    return regular^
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
    var arc = _open_arc(points,scale,length)
    if arc.count() or n < 5 or length*scale < MIN_SPAN:
        return arc^
    # A smoothing pass can round a corner. Test the actual samples when
    # available, without replacing the previous line or circular arc fits.
    if len(samples) == n:
        var raw = List[InkVertex](capacity=n)
        for sample in samples:
            if not sample.valid():
                return BezierPath()
            raw.append(InkVertex(sample.x,sample.y,0))
        return _angular(raw,scale)
    return _angular(points,scale)
