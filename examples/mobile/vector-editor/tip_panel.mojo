"""Shape controls shared by the pixel brush, pencil, eraser and masks."""
import fade_panel as fades
from moxi import app_host as h
from moxi.pixel_jitter import BrushJitter, MAX_JITTER
from moxi_vector.pixel_symmetry import OpacityPressure
from moxi_vector.pixel_angle import NibSettings, ROUND, FIXED, PEN, FOLLOW, MIN_ROUNDNESS, MAX_ROUNDNESS, MAX_ANGLE


comptime OPEN = 1250
comptime MODE = OPEN+1
comptime ASPECT = MODE+FOLLOW+1
comptime ANGLE = ASPECT+1
comptime BACK = ANGLE+1
comptime MIN_OPACITY = BACK+1
comptime JITTER = MIN_OPACITY+1
comptime _RANGE = MAX_ROUNDNESS-MIN_ROUNDNESS


struct TipPanel(ImplicitlyCopyable):
    var expanded: Bool
    var opacity: OpacityPressure
    var fade: fades.FadePanel
    var jitter: BrushJitter
    var shape: NibSettings

    def __init__(out self):
        self.expanded = False
        self.opacity = OpacityPressure()
        self.fade = fades.FadePanel()
        self.jitter = BrushJitter()
        self.shape = NibSettings()

    def active(self) -> Bool:
        return self.shape.active() or self.opacity.active() or self.jitter.active() or self.fade.brush.active()

    def action(mut self, id: Int, x: Float32) -> Bool:
        if id == BACK:
            if self.fade.expanded:
                self.fade.expanded = False
            else:
                self.expanded = False
        elif self.fade.expanded:
            return self.fade.action(id,x)
        elif id == fades.OPEN:
            self.fade.expanded = True
        elif id == JITTER:
            self.jitter.amount = Int(h.clamp(x,0,1)*MAX_JITTER+0.5)
        elif id == MIN_OPACITY:
            self.opacity.minimum = Int(h.clamp(x,0,1)*100+0.5)
        elif MODE <= id <= MODE+FOLLOW:
            self.shape.mode = id-MODE
        elif id == ASPECT and self.shape.mode != ROUND:
            self.shape.roundness = MIN_ROUNDNESS+Int(h.clamp(x,0,1)*_RANGE+0.5)
        elif id == ANGLE and (self.shape.mode == FIXED or self.shape.mode == FOLLOW):
            self.shape.angle = Int(h.clamp(x,0,1)*MAX_ANGLE+0.5)
        else:
            return False
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, done: Int32,
                 idle: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.button(BACK,left,bottom-44,72,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BACK,idle,False)
        h.button(done,left+rail-72,bottom-44,72,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(done,idle,False)
        if self.fade.expanded:
            self.fade.controls(left,bottom,rail,idle,chrome,panel,paper,accent)
            return
        h.text(9,left,bottom-294,144,44,String("Jitter ",self.jitter.amount,"%"),14,color=paper)
        h.slider(JITTER,left+144,bottom-294,rail-144,44,"Brush jitter",
                 Float32(self.jitter.amount)/MAX_JITTER,accent,panel)
        h.control_state(JITTER,idle,False)
        h.text(8,left,bottom-244,144,44,String("Min opacity ",self.opacity.minimum,"%"),14,color=paper)
        h.slider(MIN_OPACITY,left+144,bottom-244,rail-144,44,"Minimum brush opacity",
                 Float32(self.opacity.minimum)/100,accent,panel)
        h.control_state(MIN_OPACITY,idle,False)
        var cell = (rail+4)/4
        for mode in range(ROUND,FOLLOW+1):
            var chosen = self.shape.mode == mode
            var name = String("Round" if mode == ROUND else "Fixed" if mode == FIXED
                              else "Pen tilt" if mode == PEN else "Follow")
            h.button(Int32(MODE+mode),left+Float32(mode)*cell,bottom-194,cell-4,44,name^,"",h.STYLE_TOOL,
                     accent if chosen else panel,chrome if chosen else paper,14)
            h.control_state(Int32(MODE+mode),idle,chosen)
        var width = MAX_ROUNDNESS if self.shape.mode == ROUND else self.shape.roundness
        h.text(5,left,bottom-144,124,44,String("Roundness ",width,"%"),14,color=paper)
        h.slider(ASPECT,left+124,bottom-144,rail-124,44,"Tip roundness",Float32(width-MIN_ROUNDNESS)/_RANGE,accent,panel)
        h.control_state(ASPECT,idle and self.shape.mode != ROUND,False)
        h.text(6,left,bottom-94,124,44,String("Offset " if self.shape.mode == FOLLOW else "Angle ",self.shape.angle,"°"),14,color=paper)
        h.slider(ANGLE,left+124,bottom-94,rail-124,44,"Tip angle",Float32(self.shape.angle)/MAX_ANGLE,accent,panel)
        h.control_state(ANGLE,idle and (self.shape.mode == FIXED or self.shape.mode == FOLLOW),False)
        var active = self.fade.brush.active()
        h.button(fades.OPEN,left+76,bottom-44,rail-152,44,"Fade","",h.STYLE_TOOL,
                 accent if active else panel,chrome if active else paper,14)
        h.control_state(fades.OPEN,idle,active)
