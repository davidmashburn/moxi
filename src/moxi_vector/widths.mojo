"""Width envelopes and pressure sample insertion in author space."""
from std.math import sqrt
from .ink import InkVertex

comptime WIDTH_LIMIT = 32768
comptime WIDTH_HISTORY = 2*1024*1024  # Float64 words, including a per-entry charge.


@fieldwise_init
struct Profile(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime PRESSURE = Self(0)
    comptime UNIFORM = Self(1)
    comptime GROW = Self(2)
    comptime FADE = Self(3)
    comptime BOTH = Self(4)
    comptime LOCAL = Self(5)


@fieldwise_init
struct WidthEdit(Movable):
    var slot: Int
    var widths: List[Float64]

    def cost(self) -> Int:
        return self.widths.capacity()+16

    def exchange(mut self, mut points: List[InkVertex]):
        # The inactive side of the edit lives here. Repeated undo/redo never
        # inverts a scale or has to recover pressure from a uniform stroke.
        for i in range(len(points)):
            swap(self.widths[i],points[i].width)


def _measure(points: List[InkVertex], mut positions: List[Float64]) raises -> Float64:
    var n = len(points)
    if not 1 <= n <= WIDTH_LIMIT:
        raise Error("Invalid sample count")
    positions = List[Float64](capacity=n)
    var distance: Float64 = 0
    var peak: Float64 = 0
    for i in range(n):
        var p = points[i]
        if not (p.width > 0 and p.width <= 1e6 and abs(p.x) <= 1e12 and abs(p.y) <= 1e12):
            raise Error("Invalid stroke")
        peak = max(peak,p.width)
        if i:
            var dx = p.x-points[i-1].x
            var dy = p.y-points[i-1].y
            distance += sqrt(dx*dx+dy*dy)
        positions.append(distance)
    return peak


@fieldwise_init
struct WidthSplit(ImplicitlyCopyable):
    var index: Int  # Final sample index.
    var fraction: Float64  # Relative to the original surrounding samples.


def refine_widths(points: List[InkVertex], widths: List[Float64],
                  splits: List[WidthSplit]) raises -> List[InkVertex]:
    """Shared by preview, commit and replay. Keep every author point in order."""
    var n = len(widths)
    if not 2 <= len(points) < n <= WIDTH_LIMIT or len(splits) != n-len(points):
        raise Error("Invalid width subdivision")
    var result = List[InkVertex](capacity=n)
    var next = 0
    var previous: Float64 = 0
    for i in range(n):
        var width = widths[i]
        if not (width > 0 and width <= 1e6):
            raise Error("Width out of range")
        var j = i-next
        if j >= len(points):
            raise Error("Missing width subdivision")
        var p = points[j]
        if next < len(splits) and splits[next].index == i:
            var u = splits[next].fraction
            if not j or not previous < u < 1:
                raise Error("Invalid width position")
            var a = points[j-1]
            var x = a.x+u*(p.x-a.x)
            var y = a.y+u*(p.y-a.y)
            if (not (abs(x) <= 1e12 and abs(y) <= 1e12)
                    or (x == result[i-1].x and y == result[i-1].y)
                    or (x == p.x and y == p.y)):
                raise Error("Width points too close")
            p.x = x
            p.y = y
            previous = u
            next += 1
        else:
            previous = 0
        p.width = width
        result.append(p)
    if next != len(splits):
        raise Error("Unordered width positions")
    return result^


struct WidthStamp(Movable):
    """One pressure profile independent of document, direction and brush size."""
    var positions: List[Float64]
    var levels: List[Float64]

    def __init__(out self):
        self.positions = List[Float64]()
        self.levels = List[Float64]()

    def ready(self) -> Bool:
        return len(self.positions) >= 2

    def capture(mut self, points: List[InkVertex]) raises:
        # Build the alternate off to the side. Bad input keeps the prior stamp.
        var positions = List[Float64]()
        var peak = _measure(points,positions)
        var total = positions[len(points)-1]
        if not total > 0:
            raise Error("Capture needs distinct samples")
        var levels = List[Float64](capacity=len(points))
        for i in range(len(points)):
            var t = positions[i]/total
            var level = points[i].width/peak
            if not level > 0:
                raise Error("Width ratio out of range")
            var last = len(levels)-1
            if last >= 0 and positions[last] == t:
                levels[last] = max(levels[last],level)
            else:
                positions[last+1] = t
                levels.append(level)
        while len(positions) > len(levels):
            _ = positions.pop()
        self.positions = positions^
        self.levels = levels^

    def fit(self, points: List[InkVertex], percent: Int, reverse: Bool) raises -> List[Float64]:
        if not self.ready() or not 1 <= percent <= 400:
            raise Error("Invalid width transfer")
        var values = List[Float64]()
        var peak = _measure(points,values)
        var n = len(points)
        var total = values[n-1]
        if not total > 0:
            raise Error("Transfer needs distinct samples")
        # Visit destination samples backwards when reversed. The source
        # cursor still only advances, even for a pair of 32K-point strokes.
        var right = 1
        var scale = peak*(Float64(percent)/100)
        for k in range(n):
            var i = n-k-1 if reverse else k
            var t = values[i]/total
            if reverse:
                t = 1-t
            while right+1 < len(self.positions) and t > self.positions[right]:
                right += 1
            var base = self.positions[right-1]
            var u = (t-base)/(self.positions[right]-base)
            var width = scale*((1-u)*self.levels[right-1]+u*self.levels[right])
            if not (width > 0 and width <= 1e6):
                raise Error("Width out of range")
            values[i] = width
        return values^

    def detailed(self, points: List[InkVertex], percent: Int, reverse: Bool,
                 mut splits: List[WidthSplit]) raises -> List[Float64]:
        """Merge both sorted sets of arc distances without walking any edge twice."""
        var sampled = self.fit(points,percent,reverse)
        var distances = List[Float64]()
        var scale = _measure(points,distances)*(Float64(percent)/100)
        var n = len(points)
        var total = distances[n-1]
        var count = len(self.positions)
        var values = List[Float64](capacity=min(WIDTH_LIMIT,n+count-2))
        var added = List[WidthSplit]()
        var j = 1
        values.append(sampled[0])
        for k in range(1,count-1):
            var index = count-1-k if reverse else k
            var t = self.positions[index]
            if reverse:
                t = 1-t
            var width = scale*self.levels[index]
            if (not (t > 0 and t < 1 and width > 0 and width <= 1e6)
                    or (reverse and t <= 1-self.positions[index+1])):
                raise Error("Width point out of range")
            # Reversing can move a match by a few ulps. Only allow that
            # correction for isolated knots so two peaks cannot coalesce.
            var slack: Float64 = 0
            if (reverse and self.positions[index]-self.positions[index-1] > 1e-15
                    and self.positions[index+1]-self.positions[index] > 1e-15):
                slack = 4e-16
            while j < n-1 and distances[j]/total < t-slack:
                values.append(sampled[j])
                j += 1
            var matched = False
            while j < n-1 and distances[j]/total <= t+slack:
                sampled[j] = width
                values.append(width)
                matched = True
                j += 1
            if matched:
                continue
            var a = distances[j-1]/total
            var b = distances[j]/total
            if n+len(added) >= WIDTH_LIMIT or not a < t < b:
                raise Error("Too many or coincident width points")
            added.append(WidthSplit(len(values),(t-a)/(b-a)))
            values.append(width)
        if not len(added):
            splits = List[WidthSplit]()
            return sampled^
        for i in range(j,n):
            values.append(sampled[i])
        splits = added^
        return values^


def local_width(width: Float64, offset: Float64, radius: Float64, percent: Int) raises -> Float64:
    var u = max(Float64(0),1-abs(offset)/radius)
    var weight = u*u*(3-2*u)
    var adjusted = width*(1+Float64(percent-100)*0.01*weight)
    if not (adjusted > 0 and adjusted <= 1e6):
        raise Error("Width out of range")
    return adjusted


def taper_factor(profile: Profile, t: Float64, floor_ratio: Float64) -> Float64:
    # Smooth the slope at the thin tip and at the shoulder.
    var u = t if profile == Profile.GROW else 1-t
    if profile == Profile.BOTH:
        u = min(Float64(1),min(t,1-t)*4)
    return floor_ratio+(1-floor_ratio)*u*u*(3-2*u)


def profile_widths(points: List[InkVertex], profile: Profile, percent: Int,
                   minimum: Int = 10, center: Int = 0, reach: Int = 25) raises -> List[Float64]:
    """Tapers modulate the drawn pressure. Uniform uses the original peak."""
    var n = len(points)
    if (not 1 <= n <= WIDTH_LIMIT or not 1 <= percent <= 400 or not 1 <= minimum <= 100
            or not Profile.PRESSURE.value <= profile.value <= Profile.LOCAL.value
            or (profile == Profile.LOCAL and (not 0 <= center < n or not 1 <= reach <= 100))):
        raise Error("Invalid width options")
    var widths = List[Float64]()
    var peak = _measure(points,widths)
    var distance = widths[n-1]
    if profile == Profile.LOCAL:
        if distance == 0:
            raise Error("Local width needs distinct samples")
        # Freeze the arc coordinate before reusing the distance array.
        var origin = widths[center]
        var radius = distance*Float64(reach)/100
        if radius <= 0:
            raise Error("Width region too small")
        for i in range(n):
            widths[i] = local_width(points[i].width,widths[i]-origin,radius,percent)
        return widths^
    var taper = profile.value >= Profile.GROW.value
    if taper and (distance == 0 or (profile == Profile.BOTH and widths[n-2] == 0)):
        raise Error("Taper needs distinct samples")
    var interior = False
    var scale = Float64(percent)/100
    var floor_ratio = Float64(minimum)/100
    for i in range(n):
        var width = peak if profile == Profile.UNIFORM else points[i].width
        if taper:
            var t = widths[i]/distance
            interior = interior or (t > 0 and t < 1)
            width *= taper_factor(profile,t,floor_ratio)
        width *= scale
        if not (width > 0 and width <= 1e6):
            raise Error("Width out of range")
        widths[i] = width
    if profile == Profile.BOTH and not interior:
        raise Error("Two tips need an interior sample")
    return widths^


struct WidthGrips(ImplicitlyCopyable):
    """Symmetric width handles. Distances are in screen points in the page basis."""
    var nx: Float64
    var ny: Float64
    var travel: Float64

    def __init__(out self, points: List[InkVertex], center: Int, scale: Float64, along: Float64 = 0):
        # Use the angle bisector, independent of sampling density. At a
        # reversal use the outgoing segment. Skip stationary pressure events.
        var p = points[center]
        if along > 0:
            var b = points[center+1]
            p.width += along*(b.width-p.width)
            var dx = b.x-p.x
            var dy = b.y-p.y
            var length = sqrt(dx*dx+dy*dy)
            self.nx = -dy/length
            self.ny = dx/length
            self.travel = max(Float64(16),p.width*scale/2)
            return
        var tx = Float64(0)
        var ty = Float64(0)
        for j in range(2):
            var side = 2*j-1
            var i = center+side
            while 0 <= i < len(points):
                var dx = Float64(side)*(points[i].x-p.x)
                var dy = Float64(side)*(points[i].y-p.y)
                var d = sqrt(dx*dx+dy*dy)
                if d > 0:
                    dx /= d
                    dy /= d
                    if tx*dx+ty*dy < -0.99999:
                        tx = dx
                        ty = dy
                    else:
                        tx += dx
                        ty += dy
                    break
                i += side
        var length = sqrt(tx*tx+ty*ty)
        self.nx = -ty/length if length > 0 else 0
        self.ny = tx/length if length > 0 else 1
        self.travel = max(Float64(16),p.width*scale/2)

    def reach(self, percent: Int) -> Float64:
        return 24+self.travel*Float64(percent)/100

    def hit(self, x: Float64, y: Float64, percent: Int) -> Int:
        var distance = self.reach(percent)
        var side = 1 if x*self.nx+y*self.ny >= 0 else -1
        var dx = x-Float64(side)*distance*self.nx
        var dy = y-Float64(side)*distance*self.ny
        return side if dx*dx+dy*dy <= 22*22 else 0

    def pull(self, initial: Int, dx: Float64, dy: Float64) -> Int:
        # A tap or small movement along the stroke only changes the focus.
        var distance = max(Float64(0),abs(dx*self.nx+dy*self.ny)-4)
        return Int(min(Float64(400),Float64(initial)+distance*100/self.travel)+0.5)

    def adjust(self, initial: Int, side: Int, dx: Float64, dy: Float64) -> Int:
        var change = Float64(side*100)*(dx*self.nx+dy*self.ny)/self.travel
        return Int(max(Float64(25),min(Float64(400),Float64(initial)+change))+0.5)
