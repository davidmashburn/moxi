"""Compare a destructive pixel preview with its committed layer, without copying either."""
from std.math import isfinite
from moxi_vector.visibility import InkBounds
import navigation as nav
from moxi import app_host as h


comptime ORIGINAL = 1552
comptime SPLIT = 1553
comptime POSITION = 1554
comptime TURN = 1555
comptime SWAP = 1556


@fieldwise_init
struct SplitView(Equatable, ImplicitlyCopyable):
    var fraction: Float32
    var horizontal: Bool
    var swapped: Bool

    @staticmethod
    def full() -> Self:
        return Self(0,False,False)

    def active(self) -> Bool:
        return self.fraction > 0

    def must_rebuild(self, prior: Self, dirty: Bool) -> Bool:
        return (self.horizontal != prior.horizontal or self.swapped != prior.swapped
                or (prior.active() and not self.active()) or (dirty and (prior.active() or self.active())))

    def origin(self, view: InkBounds) -> Float64:
        return view.y0 if self.horizontal else view.x0

    def extent(self, view: InkBounds) -> Float64:
        return view.y1-view.y0 if self.horizontal else view.x1-view.x0

    def cut(self, view: InkBounds) -> Float64:
        return self.origin(view)+Float64(self.fraction)*self.extent(view)

    def region(self, view: InkBounds, second: Bool, previous: Optional[Float32] = None,
               pad: Float64 = 0) -> InkBounds:
        # Clip to the entire side, but visit only tiles within the swept
        # interval when refreshing an intact surface.
        var edge = self.cut(view)
        var start = self.origin(view)
        var stop = view.y1 if self.horizontal else view.x1
        if previous:
            var old = start+Float64(previous.value())*self.extent(view)
            start = max(start,old-pad) if old < edge else edge
            stop = min(stop,old+pad) if old > edge else edge
        if second:
            start = edge
        else:
            stop = edge
        if start >= stop:
            return InkBounds.empty()
        if self.horizontal:
            return InkBounds(view.x0,start,view.x1,stop)
        return InkBounds(start,view.y0,stop,view.y1)


@fieldwise_init
struct ComparisonMode(Equatable, ImplicitlyCopyable):
    var value: UInt8
    comptime PREVIEW = Self(0)
    comptime ORIGINAL = Self(1)
    comptime SPLIT = Self(2)


struct Comparison(ImplicitlyCopyable):
    var mode: ComparisonMode
    var position: Float32
    var horizontal: Bool
    var swapped: Bool

    var _source: Int
    var _pointer: Int
    var _start: Float32
    var _prior: Float32

    def __init__(out self):
        self.mode = ComparisonMode.PREVIEW
        self.position = 0.5
        self.horizontal = False
        self.swapped = False
        self._source = nav.IDLE
        self._pointer = 0
        self._start = 0
        self._prior = 0.5

    def original(self) -> Bool:
        return self.mode == ComparisonMode.ORIGINAL

    def split(self) -> Bool:
        return self.mode == ComparisonMode.SPLIT

    def fraction(self) -> Float32:
        # Keep part of each result visible even at the slider endpoints.
        return 0.05+0.90*self.position

    def view(self) -> SplitView:
        return SplitView(self.fraction(),self.horizontal,self.swapped) if self.split() else SplitView.full()

    def dragging(self) -> Bool:
        return self._source != nav.IDLE

    def cancel_drag(mut self):
        if self.dragging():
            self.position = self._prior
            self._source = nav.IDLE

    def point(mut self, id: Int, source: Int, x: Float32, left: Float32, width: Float32,
              begin: Bool, end: Bool, cancel: Bool):
        # Screen points along the page axis. Keep the original grab offset
        # even when the pointer leaves the paper or passes a slider limit.
        var valid = isfinite(x) and isfinite(left) and isfinite(width) and width > 0
        if begin:
            if self.dragging() or cancel or not self.split() or not valid:
                return
            if abs(x-(left+width*self.fraction())) > 22:
                return
            self._source = source
            self._pointer = id
            self._start = x
            self._prior = self.position
        if not self.dragging() or self._pointer != id:
            return
        # The host has a shared mouse/touch cancel event. Pen cancels
        # arrive separately and pointer IDs may overlap across those routes.
        if source != self._source and not (cancel and source != nav.PEN and self._source != nav.PEN):
            return
        if cancel or not valid:
            self.cancel_drag()
            return
        self.position = h.clamp(self._prior+(x-self._start)/(0.9*width),0,1)
        if end:
            self._source = nav.IDLE

    def editing(mut self):
        self.cancel_drag()
        if self.original():
            self.mode = ComparisonMode.PREVIEW

    def change(mut self, id: Int32, value: Float32) -> Bool:
        if id == ORIGINAL or id == SPLIT or id == POSITION or id == TURN or id == SWAP:
            self.cancel_drag()
        if id == ORIGINAL:
            self.mode = ComparisonMode.PREVIEW if self.original() else ComparisonMode.ORIGINAL
        elif id == SPLIT:
            self.mode = ComparisonMode.PREVIEW if self.split() else ComparisonMode.SPLIT
        elif id == TURN and self.split():
            self.horizontal = not self.horizontal
        elif id == SWAP and self.split():
            self.swapped = not self.swapped
        elif id == POSITION:
            if value >= 0 and value <= 1:
                self.position = value
                self.mode = ComparisonMode.SPLIT
        else:
            return False
        return True

    def direction_controls(self, x: Float32, y: Float32, width: Float32, enabled: Bool,
                           chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var half = (width-4)/2
        h.button(TURN,x,y,half,44,"Turn","",h.STYLE_TOOL,
                 accent if self.horizontal else panel,chrome if self.horizontal else paper,14)
        h.control_state(TURN,enabled,self.horizontal)
        h.button(SWAP,x+half+4,y,half,44,"Swap","",h.STYLE_TOOL,
                 accent if self.swapped else panel,chrome if self.swapped else paper,14)
        h.control_state(SWAP,enabled,self.swapped)

    def controls(self, x: Float32, y: Float32, width: Float32, enabled: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var first = min(Float32(94),width*0.4)
        var second = min(Float32(78),width*0.28)
        h.button(ORIGINAL,x,y,first,44,"Preview" if self.original() else "Original","",h.STYLE_TOOL,
                 accent if self.original() else panel,chrome if self.original() else paper,14)
        h.control_state(ORIGINAL,enabled,self.original())
        h.button(SPLIT,x+first+4,y,second,44,"Split","",h.STYLE_TOOL,
                 accent if self.split() else panel,chrome if self.split() else paper,14)
        h.control_state(SPLIT,enabled,self.split())
        h.slider(POSITION,x+first+second+10,y,width-first-second-10,44,
                 "Split position",self.position,accent,panel)
        h.control_state(POSITION,enabled,False)
