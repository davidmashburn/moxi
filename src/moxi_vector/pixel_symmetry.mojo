"""One stabilized, spaced or symmetric pressure gesture on a pixel layer or its mask."""
from std.math import isfinite, sqrt
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, MAX_SIDE
from moxi.pixel_tone import OFF
from .ink import pressure_response, LINEAR_PRESSURE, MIN_MIDPOINT, MAX_MIDPOINT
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

    def __init__(out self, midpoint: Int = LINEAR_PRESSURE, minimum: Int = 0):
        self.midpoint = midpoint
        self.minimum = minimum

    def active(self) -> Bool:
        return self.midpoint != LINEAR_PRESSURE or self.minimum != 0

    def valid(self) -> Bool:
        return MIN_MIDPOINT <= self.midpoint <= MAX_MIDPOINT and 0 <= self.minimum <= 100

    def size(self, pressure: Float64) -> Float64:
        var base = Float64(self.minimum)/100
        return base+(1-base)*pressure_response(pressure,self.midpoint)


struct PixelSymmetry(Movable):
    """Freeze the transforms on pointer down. Each tip has its own trail.

    Pass the pivot and every sample in layer coordinates. All tips use
    one open transaction, so intersections take maximum coverage and a
    failed sample rolls back the entire gesture.
    """
    var _images: List[BrushImage]
    var _tips: List[PixelBrush]

    var _size: SizePressure
    var _lag: Float64
    var _started: Bool
    var _step: Float64
    var _next: Float64
    var _x: Float64
    var _y: Float64
    var _pressure: Float64

    def __init__(out self, brush: PixelBrush, mode: Mirror, cx: Float64,
                 cy: Float64, tilt: Int = 0, spacing: Int = CONTINUOUS,
                 steady: Int = 0, scale: Float64 = 1, size: SizePressure = SizePressure()) raises:
        var plain = spacing == CONTINUOUS and not steady and not size.active()
        if (mode.value < 0 or not size.valid() or (mode == Mirror.OFF and (plain or tilt != 0))
                or not 0 <= steady <= MAX_STEADY or not (scale > 0 and isfinite(scale))
                or not CONTINUOUS <= spacing <= MAX_SPACING
                or (mode.rotating() and not MIN_SPOKES <= mode.sectors() <= MAX_SPOKES)
                or not -MAX_TILT <= tilt <= MAX_TILT or (mode.rotating() and tilt != 0)
                or not (abs(cx) <= 2*MAX_SIDE and abs(cy) <= 2*MAX_SIDE)
                or brush.cloning or brush.tone.kind != OFF):
            raise Error("Invalid pixel symmetry")
        self._size = size
        self._lag = min(Float64(MAX_SIDE),Float64(steady)/scale)
        self._started = False
        self._step = Float64(0) if spacing == CONTINUOUS else max(1.0,brush.diameter*Float64(spacing)/100)
        self._next = 0
        self._x = 0
        self._y = 0
        self._pressure = 0
        self._images = List[BrushImage](capacity=mode.count()-1)
        # Copy only tip settings. A reused brush may already have a cursor.
        var fresh = PixelBrush.start(brush.diameter,brush.color,brush.erase,brush.pencil,brush.hardness)
        self._tips = List[PixelBrush](length=mode.count(),fill=fresh)
        for i in range(1,mode.count()):
            self._images.append(mode.image(i,cx,cy,tilt))

    def draw(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
             pressure: Float64 = 1, end: Bool = False) raises:
        """Filter once before spacing, snapping or reflecting. Send end on lift.

        Drag a tip behind the pointer at a fixed screen distance. Interpolate
        pressure at the trailing position so splitting a straight ramp into
        more events does not widen it. The last sample uses the exact input
        endpoint, still subject to normal dab spacing.
        """
        if not (abs(x) <= MAX_SIDE*16 and abs(y) <= MAX_SIDE*16 and isfinite(pressure)):
            plane.cancel()
            raise Error("Invalid brush sample")
        var p = max(0.0,min(1.0,pressure))
        var u = x
        var v = y
        if self._lag > 0 and self._started and not end:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            if length > 0:
                if length <= self._lag:
                    return
                var t = 1-self._lag/length
                u = self._x+dx*t
                v = self._y+dy*t
                p = self._pressure+(p-self._pressure)*t
        self._advance(plane,u,v,p)
        self._x = u
        self._y = v
        self._pressure = p
        self._started = True

    def _advance(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
                 p: Float64) raises:
        var work = 0
        if self._step == 0:
            self._emit(plane,x,y,p,work)
            return
        # Space marks in layer pixels along the unsnapped path. Pressure
        # changes the radius only. Carry the unused interval around corners
        # and never add an extra mark just because a sample arrived.
        if not self._started:
            self._emit(plane,x,y,p,work)
            self._next = self._step
        else:
            var dx = x-self._x
            var dy = y-self._y
            var length = sqrt(dx*dx+dy*dy)
            var limit = _MAX_TIPS//len(self._tips)
            var count = 0
            var at = self._next
            # Fractional increments can miss an exact endpoint by a few
            # ulps. Snap only at a subpixel tolerance, never a whole step.
            while length > 0 and at <= length+1e-8:
                if count == limit:
                    plane.cancel()
                    raise Error("Too many brush marks in one sample")
                var t = min(1.0,at/length)
                self._emit(plane,self._x+dx*t,self._y+dy*t,self._pressure+(p-self._pressure)*t,work)
                count += 1
                at = self._next+Float64(count)*self._step
            self._next = at-length

    def _emit(mut self, mut plane: PixelPlane, x: Float64, y: Float64,
              pressure: Float64, mut work: Int) raises:
        if self._step > 0:
            for i in range(len(self._tips)):
                self._tips[i].lift()
        # Reflect the actual pencil center. Reflecting the raw input at
        # an integer boundary would put the copy one pixel too far over.
        # Interpolate raw pressure up to the dab before applying the
        # response curve. A subdivision must not change a spaced mark.
        var size = self._size.size(pressure)
        var u,v = self._tips[0].draw_budgeted(plane,x,y,size,work)
        for i in range(len(self._images)):
            var m = self._images[i]
            _ = self._tips[i+1].draw_budgeted(plane,m.x(u,v),m.y(u,v),size,work)
