"""One stabilized, spaced or symmetric pressure gesture on a pixel layer or its mask."""
from std.math import isfinite, sqrt
from moxi.pixel_fade import BrushFade
from moxi.pixel_jitter import BrushJitter
from moxi.pixel_brush import PixelBrush, draw_from_layer
from moxi.pixel_nib import PixelNib
from moxi.pixel_tiles import PixelPlane, MAX_SIDE
from moxi.pixel_tone import OFF
from .airbrush import Airbrush, DEFAULT_SPACING, MOTION_ONLY, SprayClock
from .ink import pressure_response, speed_scale, LINEAR_PRESSURE, MIN_MIDPOINT, MAX_MIDPOINT
from .pixel_angle import NibSettings, interpolate, PEN, FOLLOW
from .tilt import TiltNib
from .symmetry import Mirror, BrushImage, MIN_SPOKES, MAX_SPOKES, MAX_TILT


comptime CONTINUOUS = 0
comptime MIN_SPACING = 1
comptime MAX_SPACING = 200
comptime MAX_STEADY = 32  # screen points
# Bound even a jump entirely outside the canvas, where no scanline
# would count against the brush work limit.
comptime _MAX_TIPS = 4096


struct SizePressure(ImplicitlyCopyable):
    """Map raw pressure to a fraction of the configured pixel diameter."""
    var midpoint: Int
    var minimum: Int
    var speed: Float64

    def __init__(out self, midpoint: Int = LINEAR_PRESSURE, minimum: Int = 0,
                 speed: Float64 = 0):
        self.midpoint = midpoint
        self.minimum = minimum
        self.speed = speed

    def active(self) -> Bool:
        return self.midpoint != LINEAR_PRESSURE or self.minimum != 0 or self.speed != 0

    def valid(self) -> Bool:
        return (MIN_MIDPOINT <= self.midpoint <= MAX_MIDPOINT
                and 0 <= self.minimum <= 100 and abs(self.speed) <= 1)

    def size(self, pressure: Float64, response: Float64 = 1) -> Float64:
        var base = Float64(self.minimum)/100
        return base+(1-base)*pressure_response(pressure,self.midpoint)*response


struct OpacityPressure(ImplicitlyCopyable):
    """Linear pen response, independent of the pressure curve for size."""
    var minimum: Int

    def __init__(out self, minimum: Int = 100):
        self.minimum = minimum

    def valid(self) -> Bool:
        return 0 <= self.minimum <= 100

    def active(self) -> Bool:
        return self.minimum != 100

    def strength(self, pressure: Float64) -> UInt8:
        # Keep half-step rounding stable when one pressure ramp is split
        # into different numbers of input packets.
        var p = max(0.0,min(1.0,pressure))
        var percent = Float64(self.minimum)+Float64(100-self.minimum)*p
        return UInt8(Int(percent*255/100+0.5+1e-9))


struct _Motion(ImplicitlyCopyable):
    """Measure the unfiltered pointer once, before spacing or symmetry."""
    var scale: Float64
    var x: Float64
    var y: Float64
    var time: Float64
    var started: Bool
    var response: Float64

    def __init__(out self, scale: Float64):
        self.scale = scale
        self.x = 0
        self.y = 0
        self.time = 0
        self.started = False
        self.response = 1

    def sample(mut self, x: Float64, y: Float64, time: Float64, speed: Float64) -> Float64:
        # An unmeasured tap starts at pressure alone. A stationary packet
        # (including a lift) retains the most recent moving diameter.
        if self.started and (x != self.x or y != self.y):
            var dx = x-self.x
            var dy = y-self.y
            self.response = speed_scale(sqrt(dx*dx+dy*dy)*self.scale,time-self.time,speed)
        self.x = x
        self.y = y
        self.time = time
        self.started = True
        return self.response


struct PixelSymmetry(Movable):
    """Freeze the transforms on pointer down. Each tip has its own trail.

    Pass the pivot and every sample in layer coordinates. All tips use
    one open transaction. Intersections take maximum coverage for a normal
    brush or build up with airbrush flow. Failed samples cancel all tips.
    """
    var _images: List[BrushImage]
    var _tips: List[PixelBrush]

    var _shape: NibSettings
    var _last: PixelNib
    var _air: Airbrush
    var _clock: SprayClock
    var _motion: _Motion
    var _response: Float64
    var _size: SizePressure
    var _fade: BrushFade
    var _distance: Float64
    var _jitter: BrushJitter
    var _opacity: OpacityPressure
    var _directed: Bool
    var _stamping: Bool
    var _lag: Float64
    var _started: Bool
    var _step: Float64
    var _next: Float64
    var _x: Float64
    var _y: Float64
    var _pressure: Float64

    def __init__(out self, brush: PixelBrush, mode: Mirror, cx: Float64,
                 cy: Float64, tilt: Int = 0, spacing: Int = CONTINUOUS,
                 steady: Int = 0, scale: Float64 = 1, size: SizePressure = SizePressure(),
                 air: Airbrush = Airbrush(), shape: NibSettings = NibSettings(),
                 opacity: OpacityPressure = OpacityPressure(), jitter: BrushJitter = BrushJitter(),
                 fade: BrushFade = BrushFade()) raises:
        var directed = brush.texture.tip.active()
        var stamping = directed or air.active() or shape.active() or opacity.active() or jitter.active() or fade.active()
        var plain = spacing == CONTINUOUS and not steady and not size.active() and not stamping and not brush.fixed()
        # A fixed clone borrows distance sampling alone. Its source stays
        # anchored, even when a single pointer packet spans many marks.
        var fixed = brush.fixed() and mode == Mirror.OFF and not stamping and not steady and not size.active()
        if (mode.value < 0 or not jitter.valid() or not fade.valid() or not opacity.valid()
                or not shape.valid() or not air.valid() or not size.valid() or (mode == Mirror.OFF and (plain or tilt != 0))
                or not 0 <= steady <= MAX_STEADY or not (scale > 0 and isfinite(scale))
                or not CONTINUOUS <= spacing <= MAX_SPACING
                or (mode.rotating() and not MIN_SPOKES <= mode.sectors() <= MAX_SPOKES)
                or not -MAX_TILT <= tilt <= MAX_TILT or (mode.rotating() and tilt != 0)
                or not (abs(cx) <= 2*MAX_SIDE and abs(cy) <= 2*MAX_SIDE)
                or (brush.cloning and not fixed) or brush.tone.kind != OFF):
            raise Error("Invalid pixel symmetry")
        self._shape = shape
        self._directed = directed
        self._last = shape.resolve(TiltNib.fallback(),directed)
        self._air = air
        self._clock = SprayClock()
        self._fade = fade
        self._distance = 0
        self._jitter = jitter
        self._opacity = opacity
        self._stamping = stamping
        self._motion = _Motion(scale)
        self._response = 1
        self._size = size
        self._lag = min(Float64(MAX_SIDE),Float64(steady)/scale)
        self._started = False
        # Distance marks keep fast gestures connected even at low rates.
        var interval = DEFAULT_SPACING if (stamping or fixed) and spacing == CONTINUOUS else spacing
        self._step = Float64(0) if interval == CONTINUOUS else max(1.0,brush.diameter*Float64(interval)/100)
        self._next = 0
        self._x = 0
        self._y = 0
        self._pressure = 0
        self._images = List[BrushImage](capacity=mode.count()-1)
        # Copy only tip settings. A reused brush may already have a cursor.
        var fresh = brush
        fresh.lift()
        self._tips = List[PixelBrush](length=mode.count(),fill=fresh)
        for i in range(1,mode.count()):
            self._images.append(mode.image(i,cx,cy,tilt))

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
             pressure: Float64 = 1, end: Bool = False, now: UInt64 = 0,
             pen: TiltNib = TiltNib.fallback(), time: Float64 = 0) raises:
        """Filter once before spacing, snapping or reflecting. Send end on lift.

        Drag a tip behind the pointer at a fixed screen distance. Interpolate
        pressure at the trailing position so splitting a straight ramp into
        more events does not widen it. The last sample uses the exact input
        endpoint, still subject to normal dab spacing. Input time is in
        seconds, independent of the monotonic spray clock in nanoseconds.
        """
        if not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16 and isfinite(pressure)):
            plane.cancel()
            raise Error("Invalid brush sample")
        var response: Float64 = 1
        if self._size.speed != 0:
            response = self._motion.sample(x,y,time,self._size.speed)
        var p = max(0.0,min(1.0,pressure))
        # Some hosts reset the pen axes on lift. Finish a pending
        # stabilized segment with the last measured orientation.
        var nib = self._last
        if self._shape.mode == PEN and not (self._started and end and pen.weight == 0):
            nib = self._shape.resolve(pen,self._directed)
        var u = x
        var v = y
        if self._lag > 0 and self._started and not end:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            if length > 0:
                if length <= self._lag:
                    self.hold(plane,now)
                    return
                var t = 1-self._lag/length
                u = self._x+dx*t
                v = self._y+dy*t
                p = self._pressure+(p-self._pressure)*t
                nib = interpolate(self._last,nib,t,self._directed)
        # A hold inside the stabilizer radius repeats the previous tip.
        # Only a new segment can change its response.
        self._response = response
        _ = self._place(plane,u,v,p,now,nib)
        if end:
            self._air.rate = MOTION_ONLY

    def draw_from(mut self, mut planes: List[PixelPlane], target: Int, source: Int,
                  x: Float64, y: Float64, pressure: Float64 = 1) raises:
        """Space fixed impressions from one read-only layer, borrowing once per packet."""
        draw_from_layer[Self,Self._external](self,planes,target,source,x,y,pressure)

    def _external(mut self, mut plane: PixelPlane, source: Optional[PixelPlane],
                  x: Float64, y: Float64, pressure: Float64) raises:
        # Fixed Clone has no stabilizer, motion response, angle or clock.
        if not self._tips[0].fixed() or not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16 and isfinite(pressure)):
            plane.cancel()
            raise Error("Invalid fixed clone sample")
        var nib = self._last
        _ = self._place(plane,x,y,max(0.0,min(1.0,pressure)),0,nib,source)

    def guide_point(mut self, mut plane: PixelPlane, x: Float64, y: Float64, start: Bool) raises -> Int:
        """Follow exact geometry at full pressure without simulating a clock or pen angle."""
        if not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16):
            plane.cancel()
            raise Error("Invalid guide point")
        if start:
            self._response = 1
            self._motion = _Motion(self._motion.scale)
            self._started = False
            for i in range(len(self._tips)):
                self._tips[i].lift()
            self._last = self._shape.resolve(TiltNib.fallback(),self._directed)
            self._air.rate = MOTION_ONLY
        var nib = self._last
        return self._place(plane,x,y,1,0,nib)

    def _place(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
               p: Float64, now: UInt64, nib: PixelNib,
               source: Optional[PixelPlane] = None) raises -> Int:
        # Follow the stabilized segment before jitter, snapping and
        # symmetry. A stationary dab keeps the last heading. The first
        # dab of each contour uses the chosen angle from horizontal.
        var tip = nib
        if self._shape.mode == FOLLOW and self._shape.active(self._directed) and self._started:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            if length > 1e-12:
                var offset = self._shape.resolve(TiltNib.fallback(),self._directed)
                tip = PixelNib((dx*offset.x-dy*offset.y)/length,
                               (dy*offset.x+dx*offset.y)/length,offset.aspect)
                # Turn at the corner. Interpolating from the last angle
                # would make the turn depend on pointer packet length.
                self._last = tip
        var work = self._advance(plane,x,y,p,now,tip,source)
        self._last = tip
        self._x = x
        self._y = y
        self._pressure = p
        self._started = True
        return work

    def needs_frames(self) -> Bool:
        return self._started and self._air.timed()

    def hold(mut self, mut plane: PixelPlane, now: UInt64) raises:
        """Deposit due marks at the most recent position, without predicting motion."""
        if self.needs_frames():
            var work = 0
            var count,_,_ = self._clock.advance(now,self._air.rate,hold=True)
            var held = self._last
            for _ in range(count):
                self._emit(plane,self._x,self._y,self._pressure,held,work)

    def _advance(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
                 p: Float64, now: UInt64, nib: PixelNib,
                 source: Optional[PixelPlane]) raises -> Int:
        var work = 0
        if self._step == 0:
            self._emit(plane,x,y,p,nib,work,source=source)
            return work
        # Space marks in layer pixels along the unsnapped path. Pressure
        # never changes spacing. Carry the unused interval around corners
        # and never add an extra mark just because a sample arrived.
        if not self._started:
            self._distance = 0  # Start each guide contour with a fresh fade.
            self._emit(plane,x,y,p,nib,work,source=source)
            self._clock.start(now)
            self._next = self._step
        else:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            var limit = _MAX_TIPS//len(self._tips)
            var count = 0
            var ticks = 0
            var tick = 0
            var first: Float64 = 0
            var stride: Float64 = 0
            if self._air.timed():
                ticks,first,stride = self._clock.advance(now,self._air.rate)
            var at = self._next
            # Fractional increments can miss an exact endpoint by a few
            # ulps. Snap only at a subpixel tolerance, never a whole step.
            # Merge time and distance in path order. Applying all timed
            # marks first changes byte rounding when events are split.
            while tick < ticks or (length > 0 and at <= length+1e-8):
                if count+tick == limit:
                    plane.cancel()
                    raise Error("Too many brush marks in one sample")
                var t = max(0.0,min(1.0,first+Float64(tick)*stride))
                if tick < ticks and (length == 0 or t*length <= at):
                    tick += 1
                else:
                    t = max(0.0,min(1.0,at/length))
                    count += 1
                    at = self._next+Float64(count)*self._step
                self._emit(plane,self._x+dx*t,self._y+dy*t,self._pressure+(p-self._pressure)*t,
                           interpolate(self._last,nib,t,self._directed),work,t*length,source)
            if self._fade.active():
                self._distance += length
            self._next = at-length
        return work

    def _emit(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
              pressure: Float64, nib: PixelNib, mut work: Int, along: Float64 = 0,
              source: Optional[PixelPlane] = None) raises:
        if self._step > 0 and not self._stamping:
            for i in range(len(self._tips)):
                self._tips[i].lift()
        # Reflect the actual pencil center. Reflecting the raw input at
        # an integer boundary would put the copy one pixel too far over.
        # Interpolate raw pressure up to the dab before applying the
        # response curve. A subdivision must not change a spaced mark.
        var size = self._size.size(pressure,self._response)
        if self._stamping:
            var strength = self._opacity.strength(pressure)
            # Timed dabs use their position along the current segment.
            # A stationary spray repeats the last distance without advancing.
            size,strength = self._fade.apply(self._distance+along,size,strength)
            # Displace the dab only. The next interval still begins on
            # the unperturbed centerline, independently of input packets.
            var dx,dy = self._jitter.offset(self._tips[0].diameter)
            var a,b = self._tips[0].dab(plane,x+dx,y+dy,size,nib,work,self._air.flow,strength)
            for i in range(len(self._images)):
                var image = self._images[i]
                var copy = PixelNib(image.vector_x(nib.x,nib.y),image.vector_y(nib.x,nib.y),nib.aspect)
                _ = self._tips[i+1].dab(plane,image.x(a,b),image.y(a,b),size,copy,work,
                                          self._air.flow,strength,image.reversed())
            return
        var u,v = self._tips[0].draw_budgeted(plane,x,y,size,work,source)
        for i in range(len(self._images)):
            var m = self._images[i]
            _ = self._tips[i+1].draw_budgeted(plane,m.x(u,v),m.y(u,v),size,work)
