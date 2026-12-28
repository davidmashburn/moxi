"""Pan and zoom from the original gesture anchors, without moving the drawing."""
from std.math import sqrt


@fieldwise_init
struct Contact(ImplicitlyCopyable):
    var id: Int
    var x: Float32
    var y: Float32


struct Camera(ImplicitlyCopyable):
    var first: Contact
    var second: Contact
    var tracking: Bool
    var navigating: Bool
    var zoom: Float32
    var dx: Float32
    var dy: Float32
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
        self.zoom = 1
        self.dx = 0
        self.dy = 0
        self._start_zoom = 1
        self._distance = 1
        self._anchor_x = 0
        self._anchor_y = 0
        self._center_x = 0
        self._center_y = 0

    def resize(mut self, width: Float32, top: Float32, bottom: Float32,
               page_width: Float32, page_height: Float32):
        self._center_x = width/2
        self._center_y = (top+bottom)/2
        # Allow panning to the edge, but never lose the page offscreen.
        var max_x = max(Float32(0), (page_width-width)/2)
        var max_y = max(Float32(0), (page_height-(bottom-top))/2)
        self.dx = min(max_x, max(-max_x, self.dx))
        self.dy = min(max_y, max(-max_y, self.dy))

    def toggle(mut self):
        self.zoom = 2 if self.zoom == 1 else 1
        self.dx = 0
        self.dy = 0

    def span(self) -> Float32:
        var dx = self.first.x-self.second.x
        var dy = self.first.y-self.second.y
        return max(Float32(8), sqrt(dx*dx+dy*dy))

    def begin(mut self, contact: Contact):
        self.tracking = False
        self.navigating = True
        self.second = contact
        self._distance = self.span()
        self._start_zoom = self.zoom
        self._anchor_x = ((self.first.x+contact.x)/2-self._center_x-self.dx)/self.zoom
        self._anchor_y = ((self.first.y+contact.y)/2-self._center_y-self.dy)/self.zoom

    def move(mut self, contact: Contact):
        if contact.id == self.first.id:
            self.first = contact
        elif contact.id == self.second.id:
            self.second = contact
        else:
            return
        self.zoom = max(Float32(1), min(Float32(64), self._start_zoom*self.span()/self._distance))
        self.dx = (self.first.x+self.second.x)/2-self._center_x-self._anchor_x*self.zoom
        self.dy = (self.first.y+self.second.y)/2-self._center_y-self._anchor_y*self.zoom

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
