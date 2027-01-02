"""Compare a destructive pixel preview with its committed layer, without copying either."""
from std.math import isfinite
import navigation as nav
from moxi import app_host as h


comptime ORIGINAL = 1552
comptime SPLIT = 1553
comptime POSITION = 1554


@fieldwise_init
struct ComparisonMode(Equatable, ImplicitlyCopyable):
    var value: UInt8
    comptime PREVIEW = Self(0)
    comptime ORIGINAL = Self(1)
    comptime SPLIT = Self(2)


struct Comparison(ImplicitlyCopyable):
    var mode: ComparisonMode
    var position: Float32

    var _source: Int
    var _pointer: Int
    var _start: Float32
    var _prior: Float32

    def __init__(out self):
        self.mode = ComparisonMode.PREVIEW
        self.position = 0.5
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
        if id == ORIGINAL or id == SPLIT or id == POSITION:
            self.cancel_drag()
        if id == ORIGINAL:
            self.mode = ComparisonMode.PREVIEW if self.original() else ComparisonMode.ORIGINAL
        elif id == SPLIT:
            self.mode = ComparisonMode.PREVIEW if self.split() else ComparisonMode.SPLIT
        elif id == POSITION:
            if value >= 0 and value <= 1:
                self.position = value
                self.mode = ComparisonMode.SPLIT
        else:
            return False
        return True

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
