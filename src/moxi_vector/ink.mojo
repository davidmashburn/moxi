"""Portable pressure ink: retained actual samples and bounded live geometry.

The editable source is `samples`, never the disposable predictions. Each
accepted point has a round disc of radius width/2 and each adjacent pair a
filled quad. Fill their union once (nonzero winding, consistent contour
orientation) for translucent ink; painting overlapping pieces separately is
only correct for opaque ink. These are preview primitives, not a Boolean
expanded editable outline or a fitted Bezier path.
"""
from std.collections import List
from std.math import cos, isfinite, sin, sqrt


struct InkSample(ImplicitlyCopyable):
    var id: Int
    var x: Float64
    var y: Float64
    var pressure: Float64
    var time: Float64

    def __init__(out self, id: Int, x: Float64, y: Float64,
                 pressure: Float64 = 1, time: Float64 = 0):
        self.id = id
        self.x = x
        self.y = y
        self.pressure = pressure
        self.time = time

    def valid(self) -> Bool:
        # Explicitly reject inputs that could overflow geometric arithmetic.
        return (isfinite(self.x) and isfinite(self.y)
                and abs(self.x) <= 1e12 and abs(self.y) <= 1e12
                and isfinite(self.pressure) and isfinite(self.time))


@fieldwise_init
struct BrushTip(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime ROUND = Self(0)
    comptime TAPER = Self(1)
    comptime ANGLED = Self(2)


comptime SOFT_PRESSURE = 75
comptime LINEAR_PRESSURE = 50
comptime FIRM_PRESSURE = 25
comptime MIN_MIDPOINT = 10
comptime MAX_MIDPOINT = 90


def pressure_response(pressure: Float64, midpoint: Int) -> Float64:
    """Map half pressure to midpoint percent of travel, preserving both ends."""
    var p = max(0.0, min(1.0, pressure))
    if midpoint == LINEAR_PRESSURE or not MIN_MIDPOINT <= midpoint <= MAX_MIDPOINT:
        return p
    # Both coefficients are positive. This ratio increases smoothly even
    # near zero and has no roots in the denominator on the unit interval.
    var a = p*Float64(midpoint)
    return a/(a+(1-p)*Float64(100-midpoint))


def speed_scale(distance: Float64, dt: Float64, speed: Float64) -> Float64:
    """Scale travel above minimum width using screen points and seconds."""
    if speed == 0 or dt <= 0 or not (isfinite(dt) and isfinite(distance)):
        return 1
    # Half response at 600 pt/s. Avoid dividing by a tiny time interval.
    var fast = distance/(distance+600*dt)
    var attenuation = speed*fast if speed > 0 else -speed*(1-fast)
    return 1-attenuation


comptime ANGLE_DEGREES = -30
comptime ANGLE_ROUNDNESS = 20


struct AngleNib(ImplicitlyCopyable):
    """Fixed major axis and squared aspect ratio, computed once per stroke."""
    var c: Float64
    var s: Float64
    var ratio2: Float64

    def __init__(out self, degrees: Int = ANGLE_DEGREES, roundness: Int = ANGLE_ROUNDNESS):
        # Preserve the original Angle coefficients exactly for old brushes.
        self.c = 0.8660254037844386
        self.s = -0.5
        if degrees != ANGLE_DEGREES:
            var radians = Float64(max(-90,min(90,degrees)))*0.017453292519943295
            self.c = cos(radians)
            self.s = sin(radians)
        var percent = max(5,min(100,roundness))
        self.ratio2 = Float64(percent*percent)/10000

    @staticmethod
    def default_gain2(dx: Float64, dy: Float64, length2: Float64) -> Float64:
        # Use the same literal products as Tilt fallback. Contracting a
        # variable coefficient into a multiply-add can change the last bit.
        var cross = 0.5*dx+0.8660254037844386*dy
        return 0.04+0.96*cross*cross/length2

    def gain2(self, dx: Float64, dy: Float64, length2: Float64) -> Float64:
        # Project the ellipse onto the path normal. A tap has no tangent.
        if length2 <= 1e-12 or self.ratio2 == 1:
            return 1
        if self.s == -0.5 and self.ratio2 == 0.04:
            return Self.default_gain2(dx,dy,length2)
        var cross = -self.s*dx+self.c*dy
        return self.ratio2 + (1-self.ratio2)*cross*cross/length2


struct InkBrush(ImplicitlyCopyable):
    var width: Float64
    var min_width: Float64

    var tip: BrushTip
    var nib: AngleNib
    var smooth: Float64
    var speed: Float64
    var steady: Bool
    var scale: Float64
    var midpoint: Int
    var smooth_pressure: Bool

    def __init__(out self, width: Float64 = 6, min_width: Float64 = 0.5,
                 tip: BrushTip = BrushTip.ROUND, smooth: Float64 = 0,
                 speed: Float64 = 0, scale: Float64 = 1, steady: Bool = False,
                 midpoint: Int = LINEAR_PRESSURE, smooth_pressure: Bool = False):
        self.smooth_pressure = smooth_pressure
        self.midpoint = midpoint
        self.steady = steady
        self.speed = min(Float64(1),max(Float64(-1),speed)) if isfinite(speed) else 0
        self.scale = scale if 1e-6 <= scale <= 1e6 else 1
        self.tip = tip
        self.nib = AngleNib()
        self.smooth = min(Float64(1), max(Float64(0), smooth)) if isfinite(smooth) else 0
        self.width = 6
        if isfinite(width):
            self.width = max(0.001, min(1e6, width))
        self.min_width = 0.5
        if isfinite(min_width):
            self.min_width = max(0.001, min(self.width, min_width))
        self.min_width = min(self.width, self.min_width)

    def pressure_width(self, pressure: Float64) -> Float64:
        return self.min_width + (self.width-self.min_width)*pressure_response(pressure,self.midpoint)

    def response(self, a: InkSample, p: InkSample, b: InkSample, *, prediction: Bool = False) -> Float64:
        """Signed speed response in screen points per second, prior to nib shaping."""
        var pressure = p.pressure
        # The endpoints duplicate a neighbor. Leave those readings and
        # predictions untouched until two actual neighbors are available.
        if self.smooth_pressure and not prediction and a.id < p.id < b.id:
            var center = max(Float64(0),min(Float64(1),p.pressure))
            var left = max(Float64(0),min(Float64(1),a.pressure))
            var right = max(Float64(0),min(Float64(1),b.pressure))
            pressure = center*0.5+(left+right)*0.25
        var width = self.pressure_width(pressure)
        if self.speed == 0:
            return width
        var dt = b.time-a.time
        if not isfinite(dt) or dt <= 0:
            return width
        # Ignore tied segments without discarding a timed neighbor. Sum
        # lengths rather than using the chord across a direction reversal.
        var distance: Float64 = 0
        if a.time < p.time:
            distance += sqrt((p.x-a.x)**2+(p.y-a.y)**2)
        if p.time < b.time:
            distance += sqrt((b.x-p.x)**2+(b.y-p.y)**2)
        return self.min_width+(width-self.min_width)*speed_scale(distance*self.scale,dt,self.speed)


@fieldwise_init
struct InkVertex(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var width: Float64


@fieldwise_init
struct InkQuad(ImplicitlyCopyable):
    var a: InkVertex
    var b: InkVertex
    var c: InkVertex
    var d: InkVertex


def copy_vertices(points: List[InkVertex]) -> List[InkVertex]:
    """Copy just the authored vertices. List.copy also copies spare capacity."""
    var result = List[InkVertex](capacity=len(points))
    result.extend(points[:])
    return result^


def ink_vertex(sample: InkSample, brush: InkBrush) -> InkVertex:
    return InkVertex(sample.x, sample.y, brush.pressure_width(sample.pressure))


def ink_quad(start: InkVertex, end: InkVertex) -> InkQuad:
    """A bounded bevel strip; endpoint discs cover round caps and joins.

    Zero-length segments retain both samples. Their quad is degenerate and
    the two endpoint discs still preserve a pressure change at contact.
    """
    var dx = end.x-start.x
    var dy = end.y-start.y
    var length = sqrt(dx*dx+dy*dy)
    var nx: Float64 = 0
    var ny: Float64 = 1
    if length > 1e-12:
        nx = -dy/length
        ny = dx/length
    var r0 = start.width/2
    var r1 = end.width/2
    return InkQuad(InkVertex(start.x+nx*r0, start.y+ny*r0, 0),
                   InkVertex(start.x-nx*r0, start.y-ny*r0, 0),
                   InkVertex(end.x-nx*r1, end.y-ny*r1, 0),
                   InkVertex(end.x+nx*r1, end.y+ny*r1, 0))


@fieldwise_init
struct InkState(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime IDLE = Self(0)
    comptime ACTIVE = Self(1)
    comptime FINISHED = Self(2)
    comptime CANCELLED = Self(3)


struct LiveInk(ImplicitlyCopyable):
    """Append-only ink with a small, explicit late-estimate correction window.

    IDs increase for new actual samples; corrections reuse an existing ID in
    the last CORRECTION_WINDOW samples. Times must remain ordered. False from
    append means rejected input and must be surfaced by the host, not counted
    as accepted. No accepted actual samples are decimated or overwritten by
    predictions. Reserve ahead to remove list growth from input callbacks.

    begin clears the previous stroke: the owner must move/copy a finished
    stroke into its document before beginning another. finish seals actual
    geometry immediately; it starts no background work. Brush is fixed for
    one stroke. Public lists are read-only by convention.
    """
    comptime STEADY_RADIUS = 4
    comptime CORRECTION_WINDOW = 128
    comptime MAX_PREDICTIONS = 16
    var brush: InkBrush
    var state: InkState
    var samples: List[InkSample]
    var points: List[InkVertex]
    var quads: List[InkQuad]
    var predictions: List[InkSample]
    var predicted_points: List[InkVertex]
    var predicted_quads: List[InkQuad]
    var geometry_updates: Int
    var last_geometry_updates: Int

    def __init__(out self, brush: InkBrush = InkBrush()):
        self.brush = brush
        self.state = InkState.IDLE
        self.samples = List[InkSample]()
        self.points = List[InkVertex]()
        self.quads = List[InkQuad]()
        self.predictions = List[InkSample]()
        self.predicted_points = List[InkVertex]()
        self.predicted_quads = List[InkQuad]()
        self.geometry_updates = 0
        self.last_geometry_updates = 0

    def __init__(out self, *, copy: Self):
        self.brush = copy.brush
        self.state = copy.state
        self.samples = copy.samples.copy()
        self.points = copy.points.copy()
        self.quads = copy.quads.copy()
        self.predictions = copy.predictions.copy()
        self.predicted_points = copy.predicted_points.copy()
        self.predicted_quads = copy.predicted_quads.copy()
        self.geometry_updates = copy.geometry_updates
        self.last_geometry_updates = copy.last_geometry_updates

    def reserve(mut self, sample_count: Int):
        """Call outside input delivery; amortized append alone can reallocate."""
        var count = max(0, sample_count)
        self.samples.reserve(count)
        self.points.reserve(count)
        self.quads.reserve(count)
        self.predictions.reserve(Self.MAX_PREDICTIONS)
        self.predicted_points.reserve(Self.MAX_PREDICTIONS)
        self.predicted_quads.reserve(Self.MAX_PREDICTIONS)

    def clear_predictions(mut self):
        self.predictions.clear()
        self.predicted_points.clear()
        self.predicted_quads.clear()

    def begin(mut self):
        self.samples.clear()
        self.points.clear()
        self.quads.clear()
        self.clear_predictions()
        self.geometry_updates = 0
        self.last_geometry_updates = 0
        self.state = InkState.ACTIVE

    def _shape(self, i: Int) -> InkVertex:
        """A compact local filter. Pin the actual tip, endpoints and sharp corners."""
        var n = len(self.samples)
        var p = self.samples[i]
        var a = self.samples[max(0, i-1)]
        var b = self.samples[min(n-1, i+1)]
        var v = InkVertex(p.x,p.y,self.brush.response(a,p,b))
        var dx = b.x-a.x
        var dy = b.y-a.y
        if self.brush.steady:
            self._steady(i,v)
        elif i > 0 and i+1 < n and self.brush.smooth > 0:
            var ax = p.x-a.x
            var ay = p.y-a.y
            var bx = b.x-p.x
            var by = b.y-p.y
            var la = sqrt(ax*ax+ay*ay)
            var lb = sqrt(bx*bx+by*by)
            var dot = ax*bx + ay*by
            if la > 1e-9 and lb > 1e-9 and dot > 0:
                # Uneven event spacing on a straight line must not slide a node.
                var amount = 0.65*self.brush.smooth*min(1.0, dot/(la*lb))
                v.x += amount*(bx*la-ax*lb)/(la+lb)
                v.y += amount*(by*la-ay*lb)/(la+lb)
        if self.brush.tip == BrushTip.ANGLED:
            # Keep round joins and cap geometry in the editable width model.
            v.width *= sqrt(self.brush.nib.gain2(dx,dy,dx*dx+dy*dy))
        elif self.brush.tip == BrushTip.TAPER and n > 2:
            # Local finite support keeps pen-up O(1). Short taps remain dots.
            var edge = min(i, n-1-i)
            var strength = min(1.0, Float64(n-2)/5)
            v.width *= 1-0.9*strength*max(0.0, 1-Float64(edge)/4)
        return v

    def _steady(self, i: Int, mut v: InkVertex):
        # Pair samples symmetrically. Distance-weight each chord so uneven
        # sampling alone can never slide a point along a straight stroke.
        var radius = min(Self.STEADY_RADIUS,min(i,len(self.samples)-1-i))
        if not radius:
            return
        var dx: Float64 = 0
        var dy: Float64 = 0
        var weight: Float64 = 2
        for k in range(1,radius+1):
            var a = self.samples[i-k]
            var b = self.samples[i+k]
            var ax = v.x-a.x
            var ay = v.y-a.y
            var bx = b.x-v.x
            var by = b.y-v.y
            var left = sqrt(ax*ax+ay*ay)
            var right = sqrt(bx*bx+by*by)
            if left <= 1e-9 or right <= 1e-9:
                break
            var w = Float64(Self.STEADY_RADIUS+1-k)
            dx += w*(bx*left-ax*right)/(left+right)
            dy += w*(by*left-ay*right)/(left+right)
            weight += w
        # Tame fine wobble, then fall off at larger corners. The correction
        # peaks at three screen points when the unbounded shift is six.
        var strength = (0.75+0.25*self.brush.smooth)/weight
        var factor = self.brush.scale*strength/6
        var gain = strength/(1+(dx*dx+dy*dy)*factor*factor)
        v.x += gain*dx
        v.y += gain*dy

    def _reshape(mut self, index: Int):
        var n = len(self.samples)
        var first = max(0, index-1)
        var stop = min(n, index+2)
        if self.brush.tip == BrushTip.TAPER and index+1 == n:
            first = 0 if n <= 7 else max(0, n-5)
        var width_first = first
        var width_stop = stop
        if self.brush.steady:
            first = min(first,max(0,index-Self.STEADY_RADIUS))
            stop = max(stop,min(n,index+Self.STEADY_RADIUS+1))
        for i in range(first, stop):
            var v = self._shape(i)
            # The tilt adapter owns the nib width outside the three samples
            # whose pressure, direction or velocity can have changed.
            if i < width_first or i >= width_stop:
                v.width = self.points[i].width
            self.points[i] = v
        var start_edge = max(1, first)
        var stop_edge = min(n, stop+1)
        for i in range(start_edge, stop_edge):
            self.quads[i-1] = ink_quad(self.points[i-1], self.points[i])
        self.last_geometry_updates += stop-first + stop_edge-start_edge

    def append(mut self, sample: InkSample) -> Bool:
        self.last_geometry_updates = 0
        if self.state != InkState.ACTIVE or not sample.valid():
            return False
        var count = len(self.samples)
        var index = count
        if count > 0 and sample.id <= self.samples[count-1].id:
            index = -1
            for i in range(max(0, count-Self.CORRECTION_WINDOW), count):
                if self.samples[i].id == sample.id:
                    index = i
                    break
            if index < 0:
                return False
        if index > 0 and sample.time < self.samples[index-1].time:
            return False
        if index+1 < count and sample.time > self.samples[index+1].time:
            return False
        self.clear_predictions()
        var vertex = ink_vertex(sample, self.brush)
        if index == count:
            self.samples.append(sample)
            self.points.append(vertex)
            self.last_geometry_updates = 1
            if count > 0:
                self.quads.append(ink_quad(self.points[count-1], vertex))
                self.last_geometry_updates += 1
        else:
            self.samples[index] = sample
            self.points[index] = vertex
            self.last_geometry_updates = 1
            if index > 0:
                self.quads[index-1] = ink_quad(self.points[index-1], vertex)
                self.last_geometry_updates += 1
            if index+1 < count:
                self.quads[index] = ink_quad(vertex, self.points[index+1])
                self.last_geometry_updates += 1
        if (self.brush.steady or self.brush.smooth > 0 or self.brush.tip != BrushTip.ROUND
                or self.brush.speed != 0 or self.brush.smooth_pressure):
            self._reshape(index)
        self.geometry_updates += self.last_geometry_updates
        return True

    def set_predictions(mut self, predicted: List[InkSample]):
        """Replace up to 16 display-only points; never extend actual geometry."""
        self.clear_predictions()
        for i in range(min(Self.MAX_PREDICTIONS, len(predicted))):
            if not self.append_prediction(predicted[i]):
                break

    def _predicted_vertex(self, a: InkSample, p: InkSample, b: InkSample) -> InkVertex:
        var width = self.brush.response(a,p,b,prediction=True)
        if self.brush.tip == BrushTip.ANGLED:
            var dx = b.x-a.x
            var dy = b.y-a.y
            width *= sqrt(self.brush.nib.gain2(dx,dy,dx*dx+dy*dy))
        return InkVertex(p.x,p.y,width)

    def append_prediction(mut self, sample: InkSample) -> Bool:
        """Append one display-only event in O(1); False means invalid/full."""
        if self.state != InkState.ACTIVE or len(self.points) == 0:
            return False
        if not sample.valid() or len(self.predictions) >= Self.MAX_PREDICTIONS:
            return False
        var previous = self.points[len(self.points)-1]
        var prior = self.samples[len(self.samples)-1]
        if len(self.predictions) > 0:
            previous = self.predicted_points[len(self.predicted_points)-1]
            prior = self.predictions[len(self.predictions)-1]
        if sample.time < prior.time:
            return False
        # A new neighbor also changes the previous prediction's tangent.
        # Leave actual points untouched, including the last real contact.
        if self.brush.tip == BrushTip.ANGLED and len(self.predictions):
            var i = len(self.predictions)-1
            var a = self.predictions[i-1] if i else self.samples[len(self.samples)-1]
            var start = self.predicted_points[i-1] if i else self.points[len(self.points)-1]
            previous = self._predicted_vertex(a,prior,sample)
            self.predicted_points[i] = previous
            self.predicted_quads[i] = ink_quad(start,previous)
        var point = self._predicted_vertex(prior,sample,sample)
        self.predictions.append(sample)
        self.predicted_points.append(point)
        self.predicted_quads.append(ink_quad(previous, point))
        return True

    def finish(mut self):
        self.clear_predictions()
        if self.state == InkState.ACTIVE:
            self.state = InkState.FINISHED

    def take_finished(mut self) -> Self:
        """Seal and move the complete stroke out in O(1); reset self to IDLE.

        The returned owner holds samples, points and quads. It may move its
        points into a document without copying. Reserve a new live buffer
        outside input delivery (or swap in a reusable empty buffer).
        """
        self.finish()
        var result = Self(self.brush)
        swap(self, result)
        return result^

    def cancel(mut self, *, release: Bool = False):
        """Keep reserved storage for reuse unless the owner discards it."""
        if release:
            self.samples = List[InkSample]()
            self.points = List[InkVertex]()
            self.quads = List[InkQuad]()
        else:
            self.samples.clear()
            self.points.clear()
            self.quads.clear()
        self.clear_predictions()
        self.state = InkState.CANCELLED
        self.last_geometry_updates = 0


def rebuild_ink(samples: List[InkSample], brush: InkBrush,
                mut points: List[InkVertex], mut quads: List[InkQuad]) -> Int:
    """Intentionally naive baseline: reconstruct every point and segment."""
    points.clear()
    quads.clear()
    for sample in samples:
        points.append(ink_vertex(sample, brush))
        var count = len(points)
        if count > 1:
            quads.append(ink_quad(points[count-2], points[count-1]))
    return len(points)+len(quads)
