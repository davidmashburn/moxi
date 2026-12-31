"""Pixel stroke settings share symmetry guides with vector tools."""
from moxi import app_host as h
from moxi_vector.pixel_symmetry import MAX_STEADY
from moxi_vector.symmetry import Mirror
import spokes


comptime OPEN = 1070
comptime MODE = OPEN+1
comptime DONE = MODE+Mirror.BOTH.value+1
comptime STEADY = DONE+1
comptime HEIGHT = 152


def label(mode: Mirror) -> String:
    return ("Off" if mode == Mirror.OFF else "Flip X" if mode == Mirror.X else
            "Flip Y" if mode == Mirror.Y else "Both" if mode == Mirror.BOTH else
            String(mode.count(),"×"))


struct PixelMirror(ImplicitlyCopyable):
    var mode: Mirror
    var rays: spokes.Spokes
    var expanded: Bool
    var steady: Int

    def __init__(out self):
        self.mode = Mirror.OFF
        self.rays = spokes.Spokes()
        self.steady = 0
        self.expanded = False

    def close(mut self):
        self.expanded = False
        self.rays.picking = False

    def action(mut self, id: Int32, x: Float32) -> Bool:
        if id == OPEN:
            self.expanded = True
            return True
        if not self.expanded:
            return False
        if Int(id) == DONE:
            self.close()
        elif Int(id) == STEADY:
            self.steady = Int(h.clamp(x,0,1)*MAX_STEADY+0.5)
        elif MODE <= Int(id) < DONE:
            self.mode = Mirror(Int(id)-MODE)
            self.rays.picking = False
        elif id == spokes.RADIAL or (self.mode != Mirror.OFF and
                (spokes.FEWER <= Int(id) <= spokes.RESET or id == spokes.PAIR or id == spokes.ANGLE)):
            self.mode = self.rays.action(Int(id),self.mode,x)
        else:
            return False
        return True

    def button(self, left: Float32, y: Float32, width: Float32, idle: Bool,
               chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var active = self.mode != Mirror.OFF or self.steady != 0
        var name = label(self.mode) if self.mode != Mirror.OFF else String("Steady" if self.steady else "Stroke")
        h.button(OPEN,left,y,width,44,name^,"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(OPEN,idle,active)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var value = String("Steady ",self.steady," pt") if self.steady else String("Steady off")
        h.text(7,left,bottom-144,104,44,value^,14,color=paper)
        h.slider(Int32(STEADY),left+104,bottom-144,rail-104,44,"Stroke stabilization",
                 Float32(self.steady)/MAX_STEADY,accent,panel)
        h.control_state(Int32(STEADY),idle,False)
        var y = bottom-94
        var cell = (rail+4)/5
        for i in range(Mirror.BOTH.value+1):
            var id = Int32(MODE+i)
            var active = self.mode == Mirror(i)
            h.button(id,left+Float32(i)*cell,y,cell-4,44,label(Mirror(i)),"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,idle,active)
        h.button(Int32(DONE),left+4*cell,y,cell-4,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(DONE),idle,False)
        if self.mode == Mirror.OFF:
            h.button(spokes.RADIAL,left,bottom-44,72,44,"Radial","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(spokes.RADIAL,idle,False)
            h.text(6,left+82,bottom-44,rail-82,44,"Choose a mirror or radial",14,color=paper)
        else:
            self.rays.controls(self.mode,left,bottom-44,rail,idle,chrome,panel,paper,accent)
