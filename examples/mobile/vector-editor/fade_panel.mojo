"""Distance controls inside the shared pixel tip panel."""
from std.math import sqrt
from moxi import app_host as h
from moxi import pixel_fade as f


comptime OPEN = 1340
comptime TARGET = OPEN+1
comptime IN = TARGET+f.BOTH+1
comptime OUT = IN+1
comptime MODE = OUT+1
comptime LENGTH = MODE+f.TRIANGLE+1


struct FadePanel(ImplicitlyCopyable):
    var expanded: Bool
    var brush: f.BrushFade

    def __init__(out self):
        self.expanded = False
        self.brush = f.BrushFade()

    def action(mut self, id: Int, x: Float32) -> Bool:
        if TARGET <= id <= TARGET+f.BOTH:
            self.brush.target = id-TARGET
        elif id == IN or id == OUT:
            self.brush.reverse = id == OUT
        elif MODE <= id <= MODE+f.TRIANGLE:
            self.brush.repeat = id-MODE
        elif id == LENGTH:
            var t = h.clamp(x,0,1)
            self.brush.length = 1+Int(t*t*(f.MAX_LENGTH-1)+0.5)
        else:
            return False
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.text(9,left,bottom-294,rail,44,"Fade along stroke",16,align=h.ALIGN_CENTER,color=paper)
        for i in range(f.OFF,f.BOTH+1):
            var cell = (rail+4)/4
            var chosen = self.brush.target == i
            var label = String("Off" if i == f.OFF else "Opacity" if i == f.OPACITY else "Size" if i == f.SIZE else "Both")
            h.button(Int32(TARGET+i),left+Float32(i)*cell,bottom-244,cell-4,44,label^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(TARGET+i),idle,chosen)
        for id in range(IN,OUT+1):
            var cell = (rail+4)/2
            var chosen = self.brush.reverse == (id == OUT)
            var label = String("Fade in" if id == IN else "Fade out")
            h.button(Int32(id),left+Float32(id-IN)*cell,bottom-194,cell-4,44,label^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(id),idle,chosen)
        for mode in range(f.ONCE,f.TRIANGLE+1):
            var cell = (rail+4)/3
            var chosen = self.brush.repeat == mode
            var label = String("Once" if mode == f.ONCE else "Repeat" if mode == f.REPEAT else "Triangle")
            h.button(Int32(MODE+mode),left+Float32(mode)*cell,bottom-144,cell-4,44,label^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(MODE+mode),idle,chosen)
        h.text(5,left,bottom-94,124,44,String("Length ",self.brush.length," px"),14,color=paper)
        h.slider(LENGTH,left+124,bottom-94,rail-124,44,"Fade length",
                 sqrt(Float32(self.brush.length-1)/(f.MAX_LENGTH-1)),accent,panel)
        h.control_state(LENGTH,idle,False)
        var hint = String("Fade off" if not self.brush.active() else "Fade out" if self.brush.reverse else "Fade in")
        h.text(7,left+76,bottom-44,rail-152,44,hint^,14,align=h.ALIGN_CENTER,color=paper)
