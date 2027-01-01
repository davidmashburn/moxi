"""Pan, rotate and zoom from the original gesture anchors, without moving the drawing."""
from moxi_vector.visibility import InkBounds
from std.math import sqrt, sin, cos, atan2

comptime QUARTER = Float32(1.5707963267948966)
comptime TURN_SLOP = QUARTER/30
comptime BOX_SLOP = 6
comptime TWIST_SPAN = 24


comptime MIN_SCALE = Float32(0.001)
comptime MAX_SCALE = Float32(64)
comptime FIT_RELATIVE = Float32(0)


def parse_zoom(value: String) -> Float32:
    """Convert a percentage to canvas units per pixel. Zero means invalid."""
    if value.byte_length() > 12:
        return 0
    var digits = 0
    var divisor = 1
    var decimal = False
    for b in value.as_bytes():
        var digit = Int(b)-48
        if 0 <= digit <= 9:
            digits = digits*10+digit
            if decimal:
                divisor *= 10
                if divisor > 100:
                    return 0
        elif not decimal and (Int(b) == 46 or Int(b) == 44):
            decimal = True
        else:
            return 0
    var scale = Float32(digits)/Float32(divisor*100)
    return scale if MIN_SCALE <= scale <= MAX_SCALE else 0


def zoom_label(scale: Float32) -> String:
    var n = Int(scale*10000+0.5)
    if n%100 == 0:
        return String(n//100)
    if n%10 == 0:
        return String(n//100, ".", n%100//10)
    return String(n//100, ".", n%100//10, n%10)


def snapped(angle: Float32) -> Float32:
    var turn = atan2(sin(angle),cos(angle))
    for i in range(-2,3):
        if abs(turn-Float32(i)*QUARTER) < TURN_SLOP:
            return Float32(i)*QUARTER
    return turn


struct Projection(ImplicitlyCopyable):
    """Rotation of the fitted paper about its center, in viewport points."""
    var angle: Float32
    var cx: Float32
    var cy: Float32
    var c: Float32
    var s: Float32

    def __init__(out self, angle: Float32 = 0, x: Float32 = 0, y: Float32 = 0):
        self.angle = angle
        self.cx = x
        self.cy = y
        self.c = 0 if abs(angle) == QUARTER else cos(angle)
        self.s = 0 if abs(angle) == 2*QUARTER else sin(angle)

    def inverse_x(self, x: Float32, y: Float32) -> Float32:
        return x if self.angle == 0 else self.cx+self.c*(x-self.cx)+self.s*(y-self.cy)

    def inverse_y(self, x: Float32, y: Float32) -> Float32:
        return y if self.angle == 0 else self.cy-self.s*(x-self.cx)+self.c*(y-self.cy)


@fieldwise_init
struct Contact(ImplicitlyCopyable):
    var id: Int
    var x: Float32
    var y: Float32


@fieldwise_init
struct SavedView(ImplicitlyCopyable):
    """A document view, without contacts, history entries or tile buffers."""
    var fit: Float32
    var absolute: Float32
    var zoom: Float32
    var angle: Float32
    var dx: Float32
    var inset: Float32
    var dy: Float32


struct Camera(ImplicitlyCopyable):
    var first: Contact
    var second: Contact
    var tracking: Bool
    var navigating: Bool
    var previous: Optional[SavedView]
    var _before: Optional[SavedView]
    var turning: Bool
    var _fit: Float32
    var _absolute: Float32
    var zoom: Float32
    var dx: Float32
    var dy: Float32
    var angle: Float32
    var _inset: Float32
    var _start_angle: Float32
    var _axis_x: Float32
    var _axis_y: Float32
    var _start_zoom: Float32
    var _distance: Float32
    var _anchor_x: Float32
    var _anchor_y: Float32
    var _center_x: Float32
    var _center_y: Float32

    def __init__(out self):
        self.first = Contact(0, 0, 0)
        self.second = self.first
        self.tracking = False
        self.navigating = False
        self.previous = None
        self._before = None
        self.turning = False
        self._fit = 1
        self._absolute = FIT_RELATIVE
        self.zoom = 1
        self.dx = 0
        self.dy = 0
        self.angle = 0
        self._inset = 0
        self._start_angle = 0
        self._axis_x = 0
        self._axis_y = 0
        self._start_zoom = 1
        self._distance = 1
        self._anchor_x = 0
        self._anchor_y = 0
        self._center_x = 0
        self._center_y = 0

    def snapshot(self) -> SavedView:
        return SavedView(self._fit,self._absolute,self.zoom,self.angle,self.dx,self._inset,self.dy)

    def remember(mut self):
        self._before = self.snapshot()
        self.turning = False

    def turn(mut self, angle: Float32, slider: Bool):
        # Native sliders publish values without press/release events.
        # Treat the visible angle control as one continuous adjustment.
        if not slider or not self.turning:
            self.remember()
        self.turning = slider
        self.angle = snapped(angle)

    def revert(mut self):
        if not self.previous:
            return
        var saved = self.previous.value()
        self.previous = self.snapshot()
        self._before = None
        self.turning = False
        self._inset = saved.inset
        self._absolute = saved.absolute
        self.angle = saved.angle
        # Relative views follow the new fit after a resize. Absolute
        # magnification keeps the original offset in canvas units.
        var relative = self._absolute == FIT_RELATIVE
        var ratio = self._fit/saved.fit if relative else Float32(1)
        self.zoom = saved.zoom if relative else saved.absolute/self._fit
        self.dx = saved.dx*ratio
        self.dy = saved.dy*ratio

    def resize(mut self, width: Float32, top: Float32, bottom: Float32,
               page_width: Float32, page_height: Float32):
        self._center_x = width/2
        self._center_y = (top+bottom)/2
        # A selection can have editing tools across the bottom. Constrain
        # the page around the center of the remaining drawing area.
        var inset = min(self._inset,max(Float32(0),bottom-top-1))
        self.dy += inset/2
        self._clamp(width,top,bottom-inset,page_width,page_height)
        self.dy -= inset/2
        # Commit once, after bounds checks. A tap or a pan against the
        # page edge must not overwrite the last useful view.
        if self._before:
            var start = self._before.value()
            if start.fit != self._fit:
                self._before = None
            elif (start.absolute != self._absolute or start.zoom != self.zoom or start.angle != self.angle
                  or start.dx != self.dx or start.dy != self.dy):
                self.previous = start
                self._before = None

    def _clamp(mut self, width: Float32, top: Float32, bottom: Float32,
               page_width: Float32, page_height: Float32):
        if self.angle != 0:
            # Keep the screen center on the paper, even at oblique angles.
            var basis = Projection(self.angle)
            if (abs(basis.inverse_x(self.dx,self.dy)) <= page_width/2 and
                    abs(basis.inverse_y(self.dx,self.dy)) <= page_height/2):
                return
            var x = min(page_width/2,max(-page_width/2,basis.inverse_x(self.dx,self.dy)))
            var y = min(page_height/2,max(-page_height/2,basis.inverse_y(self.dx,self.dy)))
            self.dx = basis.c*x-basis.s*y
            self.dy = basis.s*x+basis.c*y
            return
        # Allow panning to the edge, but never lose the page offscreen.
        var max_x = max(Float32(0), (page_width-width)/2)
        var max_y = max(Float32(0), (page_height-(bottom-top))/2)
        self.dx = min(max_x, max(-max_x, self.dx))
        self.dy = min(max_y, max(-max_y, self.dy))

    def page_scale(mut self, fit: Float32) -> Float32:
        self._fit = fit
        if self._absolute != FIT_RELATIVE:
            self.zoom = self._absolute/fit
            return self._absolute
        return fit*self.zoom

    def set_scale(mut self, scale: Float32):
        if not MIN_SCALE <= scale <= MAX_SCALE:
            return
        self.remember()
        self._scale(scale)

    def _scale(mut self, scale: Float32):
        # Preserve the document point at the viewport center before edge clamping.
        var ratio = scale/(self._fit*self.zoom)
        self.dx *= ratio
        self.dy *= ratio
        self._inset = 0
        self._absolute = scale
        self.zoom = scale/self._fit

    def frame_area(mut self, area: InkBounds, page_width: Float32, page_height: Float32,
                   width: Float32, height: Float32, inset: Float32 = 0):
        """Center a page-space subject and fit its rotated extent on screen."""
        if not area.valid() or width <= 0 or height <= 0:
            return
        var w = Float32(area.x1-area.x0)
        var h = Float32(area.y1-area.y0)
        if w <= 0 or h <= 0:
            return
        var basis = Projection(self.angle)
        var sx = width/(abs(basis.c)*w+abs(basis.s)*h)
        var sy = height/(abs(basis.s)*w+abs(basis.c)*h)
        var scale = min(MAX_SCALE,max(MIN_SCALE,min(sx,sy)))
        self.set_scale(scale)
        var x = (page_width-Float32(area.x0+area.x1))*scale/2
        var y = (page_height-Float32(area.y0+area.y1))*scale/2
        self.dx = basis.c*x-basis.s*y
        self._inset = inset
        self.dy = basis.s*x+basis.c*y-inset/2

    def zoom_box(mut self, start: Contact, finish: Contact, width: Float32, height: Float32):
        """Fit a viewport rectangle while preserving the paper rotation."""
        var w = abs(start.x-finish.x)
        var h = abs(start.y-finish.y)
        var factor = Float32(2)
        if max(w,h) >= BOX_SLOP:
            # A horizontal or vertical drag still has one limiting axis.
            factor = min(width/max(w,Float32(1)),height/max(h,Float32(1)))
        var scale = self._fit*self.zoom
        if scale > MAX_SCALE or width <= 0 or height <= 0:
            return
        self.remember()
        self.dx += self._center_x-(start.x+finish.x)/2
        self.dy += self._center_y-(start.y+finish.y)/2
        self._scale(min(MAX_SCALE,max(MIN_SCALE,scale*factor)))

    def at_fit(self) -> Bool:
        return self._absolute == FIT_RELATIVE and self.zoom == 1 and self.angle == 0

    def toggle(mut self):
        var double = self.at_fit()
        self.reset()
        if double:
            self.zoom = 2

    def reset(mut self):
        self.remember()
        self.tracking = False
        self.navigating = False
        self.zoom = 1
        self._inset = 0
        self._absolute = FIT_RELATIVE
        self.angle = 0
        self.dx = 0
        self.dy = 0

    def span(self) -> Float32:
        var dx = self.first.x-self.second.x
        var dy = self.first.y-self.second.y
        return max(Float32(8), sqrt(dx*dx+dy*dy))

    def begin(mut self, contact: Contact, continuing: Bool = False):
        if not continuing:
            self.remember()
        self.tracking = False
        self.navigating = True
        self.second = contact
        self._distance = self.span()
        self._start_zoom = self.zoom
        self._start_angle = self.angle
        self._axis_x = contact.x-self.first.x
        self._axis_y = contact.y-self.first.y
        var basis = Projection(self.angle,self._center_x+self.dx,self._center_y+self.dy)
        var x = (self.first.x+contact.x)/2
        var y = (self.first.y+contact.y)/2
        self._anchor_x = (basis.inverse_x(x,y)-basis.cx)/self.zoom
        self._anchor_y = (basis.inverse_y(x,y)-basis.cy)/self.zoom

    def move(mut self, contact: Contact):
        if contact.id == self.first.id:
            self.first = contact
        elif contact.id == self.second.id:
            self.second = contact
        else:
            return
        var limit = max(Float32(2), MAX_SCALE/self._fit)
        self.zoom = max(MIN_SCALE/self._fit, min(limit, self._start_zoom*self.span()/self._distance))
        if self._absolute != FIT_RELATIVE:
            self._absolute = self._fit*self.zoom
        if self._distance >= TWIST_SPAN and self.span() >= TWIST_SPAN:
            var x = self.second.x-self.first.x
            var y = self.second.y-self.first.y
            var delta = atan2(self._axis_x*y-self._axis_y*x,self._axis_x*x+self._axis_y*y)
            self.angle = self._start_angle if abs(delta) < TURN_SLOP else snapped(self._start_angle+delta)
        var basis = Projection(self.angle)
        self.dx = (self.first.x+self.second.x)/2-self._center_x-(basis.c*self._anchor_x-basis.s*self._anchor_y)*self.zoom
        self.dy = (self.first.y+self.second.y)/2-self._center_y-(basis.s*self._anchor_x+basis.c*self._anchor_y)*self.zoom

    def end(mut self, id: Int):
        if id == self.first.id or id == self.second.id:
            self.navigating = False


comptime TAP_SLOP = 8
comptime TAP_JOIN_NS = 180_000_000
comptime TAP_RELEASE_NS = 350_000_000
comptime UNDO_FINGERS = 2
comptime REDO_FINGERS = 3


struct HistoryTap(ImplicitlyCopyable):
    """A chord must finish with all fingers up before a history command fires."""
    var first: Contact
    var second: Contact
    var third: Contact
    var started: Int
    var count: Int
    var held: Int
    var possible: Bool

    def __init__(out self):
        self.first = Contact(0, 0, 0)
        self.second = self.first
        self.third = self.first
        self.started = 0
        self.count = 0
        self.held = 0
        self.possible = False

    def origin(self, index: Int) -> Contact:
        if index == 0:
            return self.first
        return self.second if index == 1 else self.third

    def start(mut self, contact: Contact, now: Int):
        self.first = contact
        self.started = now
        self.count = 1
        self.held = 1
        self.possible = True

    def join(mut self, contact: Contact, now: Int):
        if (self.count >= REDO_FINGERS or now-self.started > TAP_JOIN_NS
                or self.held != (1 << self.count)-1):
            self.possible = False
            return
        for i in range(self.count):
            if contact.id == self.origin(i).id:
                self.possible = False
                return
        if self.count == 1:
            self.second = contact
        else:
            self.third = contact
        self.held |= 1 << self.count
        self.count += 1

    def update(mut self, contact: Contact, now: Int, release: Bool = False,
               cancelled: Bool = False) -> Int:
        if cancelled or now-self.started > TAP_RELEASE_NS:
            self.possible = False
        for i in range(self.count):
            var origin = self.origin(i)
            if contact.id != origin.id or (self.held & (1 << i)) == 0:
                continue
            var dx = origin.x-contact.x
            var dy = origin.y-contact.y
            if dx*dx+dy*dy > TAP_SLOP*TAP_SLOP:
                self.possible = False
            if release:
                self.held &= ~(1 << i)
                if self.possible and not self.held:
                    self.possible = False
                    return self.count
            break
        return 0
