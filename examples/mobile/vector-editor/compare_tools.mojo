"""Compare a destructive pixel preview with its committed layer, without copying either."""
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

    def __init__(out self):
        self.mode = ComparisonMode.PREVIEW
        self.position = 0.5

    def original(self) -> Bool:
        return self.mode == ComparisonMode.ORIGINAL

    def split(self) -> Bool:
        return self.mode == ComparisonMode.SPLIT

    def fraction(self) -> Float32:
        # Keep part of each result visible even at the slider endpoints.
        return 0.05+0.90*self.position

    def editing(mut self):
        if self.original():
            self.mode = ComparisonMode.PREVIEW

    def change(mut self, id: Int32, value: Float32) -> Bool:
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
