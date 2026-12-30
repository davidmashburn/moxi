"""Cut the centerline where its interpolated round cap overlaps a swept disk."""
from std.math import sqrt
from .ink import InkVertex
from .pick import InkSweep
from .trim import Gap, MAX_CUTS


struct Contact(Movable):
    var lo: Float64
    var hi: Float64

    def __init__(out self):
        self.lo = 1
        self.hi = 0

    def include(mut self, a: Float64, b: Float64):
        if a < b:
            self.lo = min(self.lo,a)
            self.hi = max(self.hi,b)

    def disk(mut self, x: Float64, y: Float64, vx: Float64, vy: Float64,
             radius: Float64, dr: Float64):
        # |p+t*v|^2 < (r+t*dr)^2. Radius stays positive throughout the segment.
        # If the cap grows faster than it travels the disks are nested. Checking
        # the two endpoints decides which side of a single crossing to retain.
        var a = vx*vx+vy*vy-dr*dr
        var b = x*vx+y*vy-radius*dr
        var c = x*x+y*y-radius*radius
        var end = (x+vx)**2+(y+vy)**2-(radius+dr)**2
        if c <= 0 and end <= 0:
            if c < 0 or end < 0 or a > 0:
                self.include(0,1)
            return
        if a <= 0 and c >= 0 and end >= 0:
            return
        if a == 0:
            if b != 0:
                var t = -c/(2*b)
                self.include(0 if b > 0 else t,t if b > 0 else 1)
            return
        # Use the cross product for the discriminant. This preserves small
        # contacts on very long lines that pass close to the disk center.
        var disc = (radius*vx-dr*x)**2+(radius*vy-dr*y)**2-(x*vy-y*vx)**2
        if disc <= 0:
            return
        var root = sqrt(disc)
        var q = -b-root if b >= 0 else -b+root
        var u = q/a
        var v = c/q
        var left = min(u,v)
        var right = max(u,v)
        if a > 0:
            self.include(max(0.0,left),min(1.0,right))
        elif c < 0:
            self.include(0,min(1.0,left))
        else:
            self.include(max(0.0,right),1)

    def strip(mut self, x: Float64, y: Float64, vx: Float64, vy: Float64,
              radius: Float64, dr: Float64, dx: Float64, dy: Float64):
        var n = dx*dx+dy*dy
        if n == 0:
            return
        var length = sqrt(n)
        var along = x*dx+y*dy
        var advance = vx*dx+vy*dy
        var side = x*dy-y*dx
        var motion = vx*dy-vy*dx
        var lo = Float64(0)
        var hi = Float64(1)
        # Projection onto the sweep must be inside the segment. The other
        # two half planes enclose its sides, expanded by the varying cap.
        for i in range(4):
            var base = along
            var rate = advance
            if i == 1:
                base = n-along
                rate = -advance
            elif i == 2:
                base = radius*length-side
                rate = dr*length-motion
            elif i == 3:
                base = radius*length+side
                rate = dr*length+motion
            if rate > 0:
                lo = max(lo,-base/rate)
            elif rate < 0:
                hi = min(hi,-base/rate)
            elif base < 0 or (i >= 2 and base == 0):
                return
        self.include(lo,hi)


def contact(a: InkVertex, b: InkVertex, sweep: InkSweep) -> Contact:
    var hit = Contact()
    var r = sweep.radius+max(a.width,b.width)/2
    if (max(a.x,b.x)+r <= min(sweep.x0,sweep.x1) or min(a.x,b.x)-r >= max(sweep.x0,sweep.x1)
            or max(a.y,b.y)+r <= min(sweep.y0,sweep.y1) or min(a.y,b.y)-r >= max(sweep.y0,sweep.y1)):
        return hit^
    var x = a.x-sweep.x0
    var y = a.y-sweep.y0
    var vx = b.x-a.x
    var vy = b.y-a.y
    var radius = a.width/2+sweep.radius
    var dr = (b.width-a.width)/2
    var dx = sweep.x1-sweep.x0
    var dy = sweep.y1-sweep.y0
    # All contacts form one interval by convexity of distance to a segment
    # minus a linear radius. The sweep is the union of two disks and a strip.
    hit.disk(x,y,vx,vy,radius,dr)
    if (dx != 0 or dy != 0) and (hit.lo > 0 or hit.hi < 1):
        hit.disk(a.x-sweep.x1,a.y-sweep.y1,vx,vy,radius,dr)
        hit.strip(x,y,vx,vy,radius,dr,dx,dy)
    return hit^


def add_gap(mut gaps: List[Gap], var g: Gap) raises:
    """Order by descending paint slot, then increasing sample index. Coalesce touches."""
    var lo = 0
    var hi = len(gaps)
    while lo < hi:
        var mid = (lo+hi)//2
        if gaps[mid].slot > g.slot or (gaps[mid].slot == g.slot and gaps[mid].last < g.first):
            lo = mid+1
        else:
            hi = mid
    var end = lo
    while end < len(gaps) and gaps[end].slot == g.slot and gaps[end].first <= g.last:
        g.first = min(g.first,gaps[end].first)
        g.last = max(g.last,gaps[end].last)
        end += 1
    if end == lo:
        if len(gaps) >= MAX_CUTS:
            raise Error("Too many separate eraser intervals")
        gaps.append(g)
        for i in range(len(gaps)-1,lo,-1):
            gaps[i] = gaps[i-1]
    elif end > lo+1:
        for i in range(end,len(gaps)):
            gaps[lo+1+i-end] = gaps[i]
        for _ in range(end-lo-1):
            _ = gaps.pop()
    gaps[lo] = g
