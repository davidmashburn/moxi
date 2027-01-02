"""Pixel stroke settings share symmetry guides with vector tools."""
from moxi import app_host as h
from moxi_vector.pixel_symmetry import MAX_STEADY, SizePressure
from moxi_vector.ink import SOFT_PRESSURE, LINEAR_PRESSURE, FIRM_PRESSURE
from moxi_vector.symmetry import Mirror
from response_panel import speed_setting, speed_label
import pixel_favorites as favorites
import spokes
import tip_panel as tip
import spray_panel as spray
import texture_panel as texture


comptime OPEN = 1070
comptime MODE = OPEN+1
comptime DONE = MODE+Mirror.BOTH.value+1
comptime STEADY = DONE+1
comptime SOFT = 1090
comptime LINEAR = SOFT+1
comptime FIRM = LINEAR+1
comptime MINIMUM = FIRM+1
comptime MINIMUM_LABEL = MINIMUM+1
comptime SPEED = 1483
comptime RESET_SPEED = SPEED+1
comptime HEIGHT = 202


def _midpoint(key: Int) -> Int:
    return SOFT_PRESSURE if key == SOFT else LINEAR_PRESSURE if key == LINEAR else FIRM_PRESSURE


def label(mode: Mirror) -> String:
    return ("Off" if mode == Mirror.OFF else "Flip X" if mode == Mirror.X else
            "Flip Y" if mode == Mirror.Y else "Both" if mode == Mirror.BOTH else
            String(mode.count(),"×"))


struct PixelMirror(ImplicitlyCopyable):
    var mode: Mirror
    var rays: spokes.Spokes
    var expanded: Bool
    var steady: Int
    var size: SizePressure
    var nib: tip.TipPanel
    var air: spray.SprayPanel
    var pattern: texture.TexturePanel

    def __init__(out self):
        self.mode = Mirror.OFF
        self.rays = spokes.Spokes()
        self.steady = 0
        self.size = SizePressure()
        self.nib = tip.TipPanel()
        self.air = spray.SprayPanel()
        self.pattern = texture.TexturePanel()
        self.expanded = False

    def close(mut self):
        self.nib.fade.expanded = False
        self.nib.expanded = False
        self.air.expanded = False
        self.pattern.expanded = False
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
        elif self.nib.expanded:
            return self.nib.action(Int(id),x)
        elif self.air.expanded:
            return self.air.action(Int(id),x)
        elif id == spray.OPEN:
            self.rays.picking = False
            self.air.expanded = True
        elif self.pattern.expanded:
            return self.pattern.action(Int(id),x)
        elif id == texture.OPEN:
            self.rays.picking = False
            self.pattern.expanded = True
        elif id == tip.OPEN:
            self.rays.picking = False
            self.nib.expanded = True
        elif SOFT <= Int(id) <= FIRM:
            self.size.midpoint = _midpoint(Int(id))
        elif id == MINIMUM:
            self.size.minimum = Int(h.clamp(x,0,1)*100+0.5)
        elif id == SPEED:
            self.size.speed = speed_setting(Int(h.clamp(x,0,1)*100+0.5))
        elif id == RESET_SPEED:
            self.size.speed = 0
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
        var active = self.mode != Mirror.OFF or self.steady != 0 or self.size.active() or self.pattern.brush.active() or self.air.active() or self.nib.active()
        var name = label(self.mode) if self.mode != Mirror.OFF else String("Spray" if self.air.active() else "Steady" if self.steady else "Stroke")
        h.button(OPEN,left,y,width,44,name^,"",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(OPEN,idle,active)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool, compact: Bool, can_capture: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        if self.nib.expanded:
            self.nib.controls(left,bottom,rail,Int32(DONE),idle,chrome,panel,paper,accent)
            return
        if self.air.expanded:
            self.air.controls(left,bottom,rail,Int32(DONE),idle,chrome,panel,paper,accent)
            return
        if self.pattern.expanded:
            self.pattern.controls(left,bottom,rail,Int32(DONE),idle,can_capture,chrome,panel,paper,accent)
            return
        var row = bottom-194
        var top = row-50 if compact else row
        var span = rail if compact else (rail-12)/2
        var speed = speed_label(self.size.speed,False) if self.size.speed != 0 else String("Speed off")
        h.text(8,left,top-50,130,44,speed^,14,color=paper)
        h.slider(SPEED,left+130,top-50,rail-198,44,"Brush speed response",
                 Float32(0.5+self.size.speed*0.5),accent,panel)
        h.control_state(SPEED,idle,False)
        h.button(RESET_SPEED,left+rail-64,top-50,64,44,"Neutral","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET_SPEED,idle and self.size.speed != 0,False)
        h.text(5,left,top,80,44,"Pressure",14,color=paper)
        var step = (span-76)/3
        for key in range(SOFT,FIRM+1):
            var selected = self.size.midpoint == _midpoint(key)
            var name = String("Soft" if key == SOFT else "Linear" if key == LINEAR else "Firm")
            h.button(Int32(key),left+80+step*Float32(key-SOFT),top,step-4,44,name^,"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(Int32(key),idle,selected)
        var start = left+rail-span
        var minimum = String("Min size ",self.size.minimum,"%")
        h.text(MINIMUM_LABEL,start,row,104,44,minimum^,14,color=paper)
        h.slider(MINIMUM,start+104,row,span-168,44,"Minimum brush size",Float32(self.size.minimum)/100,accent,panel)
        h.control_state(MINIMUM,idle,False)
        var shaped = self.nib.active() or self.nib.shape.active(self.pattern.brush.tip.active())
        h.button(tip.OPEN,left+rail-60,row,60,44,"Tip","",h.STYLE_TOOL,
                 accent if shaped else panel,chrome if shaped else paper,14)
        h.control_state(tip.OPEN,idle,shaped)
        var value = String("Steady ",self.steady," pt") if self.steady else String("Steady off")
        h.text(7,left,bottom-144,104,44,value^,14,color=paper)
        h.slider(Int32(STEADY),left+104,bottom-144,rail-248,44,"Stroke stabilization",
                 Float32(self.steady)/MAX_STEADY,accent,panel)
        h.control_state(Int32(STEADY),idle,False)
        var spraying = self.air.active()
        h.button(spray.OPEN,left+rail-140,bottom-144,60,44,"Spray","",h.STYLE_TOOL,
                 accent if spraying else panel,chrome if spraying else paper,14)
        h.control_state(spray.OPEN,idle,spraying)
        var textured = self.pattern.brush.active()
        h.button(texture.OPEN,left+rail-76,bottom-144,76,44,"Texture","",h.STYLE_TOOL,
                 accent if textured else panel,chrome if textured else paper,14)
        h.control_state(texture.OPEN,idle,textured)
        var y = bottom-94
        var cell = (rail+4)/6
        for i in range(Mirror.BOTH.value+1):
            var id = Int32(MODE+i)
            var active = self.mode == Mirror(i)
            h.button(id,left+Float32(i)*cell,y,cell-4,44,label(Mirror(i)),"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,idle,active)
        h.button(favorites.SHOW,left+4*cell,y,cell-4,44,"Presets","",h.STYLE_TOOL,panel,paper,12)
        h.control_state(favorites.SHOW,idle,False)
        h.button(Int32(DONE),left+5*cell,y,cell-4,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(Int32(DONE),idle,False)
        if self.mode == Mirror.OFF:
            h.button(spokes.RADIAL,left,bottom-44,72,44,"Radial","",h.STYLE_TOOL,panel,paper,14)
            h.control_state(spokes.RADIAL,idle,False)
            h.text(6,left+82,bottom-44,rail-82,44,"Choose a mirror or radial",14,color=paper)
        else:
            self.rays.controls(self.mode,left,bottom-44,rail,idle,chrome,panel,paper,accent)
