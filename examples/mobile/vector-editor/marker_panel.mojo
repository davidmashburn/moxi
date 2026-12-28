"""Edit two independent arrowheads while the stroke preview stays in place."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.markers import MarkerKind, Marker, Markers

comptime SHOW = 570
comptime START = 571
comptime END = 572
comptime SWAP = 573
comptime SHAPE = 574
comptime LESS = 580
comptime SCALE = 581
comptime MORE = 582
comptime TIP = 583
comptime EXTEND = 584


struct MarkerPanel(ImplicitlyCopyable):
    var ends: Markers
    var editing: Bool
    var start: Bool

    def __init__(out self):
        self.ends = Markers.plain()
        self.editing = False
        self.start = False

    def current(self) -> Marker:
        return self.ends.start if self.start else self.ends.end

    def change(mut self, id: Int, x: Float32) -> Bool:
        if id == SHOW:
            self.editing = not self.editing
            return False
        if not self.editing:
            return False
        if id == START or id == END:
            self.start = id == START
            return False
        if id == SWAP:
            self.ends = Markers(self.ends.end,self.ends.start)
            return True
        var m = self.current()
        if SHAPE <= id <= SHAPE+MarkerKind.CIRCLE.value:
            m.kind = MarkerKind(id-SHAPE)
        elif not m.active():
            return False
        elif id == TIP or id == EXTEND:
            m.extend = id == EXTEND
        elif id == LESS or id == MORE:
            m.percent = min(300,max(50,m.percent+(5 if id == MORE else -5)))
        elif id == SCALE and x >= 0 and x <= 1:
            m.percent = 50+5*Int(50*x+0.5)
        else:
            return False
        if self.start:
            self.ends.start = m
        else:
            self.ends.end = m
        return True

    def controls(self, x: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var step = (rail+4)/3
        var m = self.current()
        for i in range(12):
            var id = START+i if i < 9 else TIP+i-9 if i < 11 else SHOW
            var y = bottom-254+Float32(i//3)*52 if i < 9 else bottom-46
            var label = String("Stroke")
            var active = False
            var enabled = True
            if i < 3:
                label = "Start" if id == START else "End" if id == END else "Swap"
                active = id == (START if self.start else END)
                enabled = id != SWAP or self.ends.active()
            elif i < 9:
                var kind = MarkerKind(id-SHAPE)
                label = "None" if not kind.value else "Arrow" if kind == MarkerKind.ARROW else "Swept"
                if i >= 6:
                    label = "Diamond" if kind == MarkerKind.DIAMOND else "Bar" if kind == MarkerKind.BAR else "Circle"
                active = m.kind == kind
            elif id != SHOW:
                label = "At tip" if id == TIP else "Extend"
                active = m.active() and m.extend == (id == EXTEND)
                enabled = m.active()
            h.button(Int32(id),x+Float32(i%3)*step,y,step-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(Int32(id),enabled,active)
        var y = bottom-98
        h.button(LESS,x,y,44,44,"Smaller arrow",icons.DECREASE,h.STYLE_TOOL,panel,paper,14)
        h.button(MORE,x+rail-44,y,44,44,"Larger arrow",icons.INCREASE,h.STYLE_TOOL,panel,paper,14)
        h.control_state(LESS,m.active() and m.percent > 50,False)
        h.control_state(MORE,m.active() and m.percent < 300,False)
        h.slider(SCALE,x+50,y,rail-100,44,"Arrow size",Float32(m.percent-50)/250,accent,panel)
        h.control_state(SCALE,m.active(),False)
