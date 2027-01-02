"""Pixel fill sources, gradient gestures, color stops and preview options."""
from moxi import app_host as h
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_gradient import LINEAR, RADIAL, BILINEAR, SQUARE, CONE, SWEEP
from moxi.pixel_gradient import STRAIGHT, CURVED, SINE, SPHERE_INCREASING, SPHERE_DECREASING, STEP
from moxi.pixel_gradient import ENCODED_RGB, LINEAR_RGB, HSV_CCW, HSV_CW
from moxi.pixel_gradient import EXTEND, REPEAT, REFLECT, GradientRamp
from moxi_vector.gradient_axis import GradientAxis
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio


comptime SOLID = 1220
comptime PATTERN = SOLID+1
comptime CAPTURE = PATTERN+1
comptime GRADIENT = 986
comptime SET_END = GRADIENT+1
comptime SHAPE = SET_END+1
comptime FADE = SHAPE+1
comptime REVERSE = FADE+1
comptime SPREAD = REVERSE+1
comptime MIDPOINT = 1380
comptime LIGHT = MIDPOINT+1
comptime CENTER = LIGHT+1
comptime TRANSITION = CENTER+1
comptime HUE = 1499
comptime LIGHT_EXTRA = 20
comptime PREVIEW_HEIGHT = 102


def capture_pattern(book: Studio, region: PixelMarquee) raises -> PixelPattern:
    """Take a frozen sample in layer coordinates for a fill or brush."""
    ref layer = book.layers[book.current_layer]
    var local = region.local(layer.origin.x,layer.origin.y)
    return PixelPattern(book.planes[layer.plane],local)


struct GradientTool(ImplicitlyCopyable):
    var kind: Int
    var tile: PixelPattern
    var shape: Int
    var fade: Bool
    var reverse: Bool
    var spread: Int
    var midpoint: Int
    var transition: Int
    var mix: Int
    var second: UInt32
    var axis: GradientAxis

    def __init__(out self):
        self.kind = SOLID
        self.tile = PixelPattern()
        self.shape = LINEAR
        self.fade = True
        self.reverse = False
        self.spread = EXTEND
        self.midpoint = 50
        self.transition = STRAIGHT
        self.mix = ENCODED_RGB
        self.second = 0xFFFFFFFF
        self.axis = GradientAxis(InkSample(0,0,0),InkSample(0,0,0))

    def capture(mut self, book: Studio, region: PixelMarquee) raises:
        self.tile = capture_pattern(book,region)
        self.kind = PATTERN

    def pattern(self) -> PixelPattern:
        return self.tile if self.kind == PATTERN else PixelPattern()

    def title(self, threshold: Int, alpha: Int) -> String:
        var opacity = (alpha*100+127)//255
        if self.kind == GRADIENT:
            return String("Drag a gradient · ",opacity,"%")
        if self.kind == PATTERN:
            return String("Pattern ",self.tile.width(),"×",self.tile.height()," · Threshold ",threshold," · ",opacity,"%")
        return String("Tap to fill · Threshold ",threshold," · ",opacity,"%")

    def change(mut self, id: Int32, color: UInt32):
        if id == GRADIENT:
            self.kind = SOLID if self.kind == GRADIENT else GRADIENT
        elif id == SOLID or (id == PATTERN and self.tile.active()):
            self.kind = Int(id)
        elif id == SET_END:
            self.second = color
            self.fade = False
        elif id == SHAPE:
            self.shape = (self.shape+1)%(SWEEP+1)
        elif id == FADE:
            self.fade = not self.fade
        elif id == REVERSE:
            self.reverse = not self.reverse
            # Traverse the same arc from the other end.
            if self.mix == HSV_CCW:
                self.mix = HSV_CW
            elif self.mix == HSV_CW:
                self.mix = HSV_CCW
        elif id == SPREAD:
            self.spread = (self.spread+1)%(REFLECT+1)

    def change_preview(mut self, id: Int32, x: Float32, color: UInt32) -> Bool:
        if id == MIDPOINT or id == CENTER:
            if id == MIDPOINT and not (x >= 0 and x <= 1):
                return False
            var value = 50 if id == CENTER else max(1,min(99,Int(x*100+0.5)))
            if self.midpoint == value:
                return False
            self.midpoint = value
        elif id == TRANSITION:
            self.transition = (self.transition+1)%(STEP+1)
        elif id == LIGHT:
            self.mix = ENCODED_RGB if self.mix == LINEAR_RGB else LINEAR_RGB
        elif id == HUE:
            self.mix = HSV_CW if self.mix == HSV_CCW else ENCODED_RGB if self.mix == HSV_CW else HSV_CCW
        elif SHAPE <= Int(id) <= SPREAD:
            self.change(id,color)
        else:
            return False
        return True

    def ramp(self, book: Studio, alpha: Int) raises -> GradientRamp:
        var origin = book.layers[book.pixel_target].origin
        var first = (book.color & 0xFFFFFF00) | UInt32(alpha)
        var last = (first & 0xFFFFFF00) if self.fade else (self.second & 0xFFFFFF00) | UInt32(alpha)
        return GradientRamp(self.axis.start.x-Float64(origin.x),self.axis.start.y-Float64(origin.y),
                            self.axis.end.x-Float64(origin.x),self.axis.end.y-Float64(origin.y),
                            last if self.reverse else first,first if self.reverse else last,
                            shape=self.shape,spread=self.spread,
                            midpoint=self.midpoint,transition=self.transition,
                            mix=ENCODED_RGB if self.fade else self.mix)

    def overlay(self, x: Float32, y: Float32, scale: Float32, paper: UInt32, chrome: UInt32,
                foreground: UInt32):
        var a = x+Float32(self.axis.start.x)*scale
        var b = y+Float32(self.axis.start.y)*scale
        var u = x+Float32(self.axis.end.x)*scale
        var v = y+Float32(self.axis.end.y)*scale
        for i in range(2):
            var width = Float32(3 if i == 0 else 1)
            var color = chrome if i == 0 else paper
            h.line(a,b,u,v,width,color)
        # Square origin, round destination. A slash marks the transparent stop.
        h.rect(a-10,b-10,20,20,2,chrome)
        h.rect(a-8,b-8,16,16,1,paper)
        h.rect(a-6,b-6,12,12,0,self.second if self.reverse else foreground)
        if self.reverse and self.fade:
            h.rect(a-6,b-6,12,12,0,paper)
            h.line(a-6,b+6,a+6,b-6,2,chrome)
        h.ellipse(u-10,v-10,20,20,chrome)
        h.ellipse(u-8,v-8,16,16,paper)
        if self.fade and not self.reverse:
            h.line(u-5,v+5,u+5,v-5,2,chrome)
        else:
            h.ellipse(u-6,v-6,12,12,foreground if self.reverse else self.second)

    def _option(self, id: Int32, x: Float32, y: Float32, width: Float32, enabled: Bool,
                chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var label = ("Solid" if id == SOLID else "Pattern" if id == PATTERN else "Capture" if id == CAPTURE else
                     "Gradient" if id == GRADIENT else "Set end" if id == SET_END else
                     ("Linear" if self.shape == LINEAR else "Radial" if self.shape == RADIAL else
                      "Bilinear" if self.shape == BILINEAR else "Square" if self.shape == SQUARE else
                      "Cone" if self.shape == CONE else "Sweep") if id == SHAPE else
                     "Fade" if id == FADE else "Reverse" if id == REVERSE else
                     "Repeat" if self.spread == REPEAT else "Reflect" if self.spread == REFLECT else "Extend")
        var on = ((Int(id) == self.kind) or (id == FADE and self.fade)
                  or (id == REVERSE and self.reverse))
        h.button(id,x,y,width,44,label,"",h.STYLE_TOOL,accent if on else panel,chrome if on else paper,14)
        h.control_state(id,enabled,on)

    def controls(self, left: Float32, top: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var span = (rail+4)/4
        self._option(GRADIENT,left,top,span-4,idle,chrome,panel,paper,accent)
        if self.kind != GRADIENT:
            self._option(SOLID,left+span,top,span-4,idle,chrome,panel,paper,accent)
            self._option(PATTERN,left+2*span,top,span-4,idle and self.tile.active(),chrome,panel,paper,accent)
            self._option(CAPTURE,left+3*span,top,span-4,idle,chrome,panel,paper,accent)
            return
        self._option(SHAPE,left+span,top,span-4,idle,chrome,panel,paper,accent)
        self._option(FADE,left+2*span,top,span-4,idle,chrome,panel,paper,accent)
        self._option(SET_END,left+3*span,top,span-4,idle,chrome,panel,paper,accent)

    def color_controls(self, left: Float32, y: Float32, width: Float32, enabled: Bool,
                       chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var linear = self.mix == LINEAR_RGB
        var hsv = self.mix == HSV_CCW or self.mix == HSV_CW
        var label = "HSV CCW" if self.mix == HSV_CCW else "HSV CW" if hsv else "HSV"
        h.button(LIGHT,left,y,width+LIGHT_EXTRA,44,"Linear RGB","",h.STYLE_TOOL,
                 accent if linear else panel,chrome if linear else paper,14)
        h.control_state(LIGHT,enabled,linear)
        h.button(HUE,left+width+LIGHT_EXTRA+4,y,width,44,label,"",h.STYLE_TOOL,
                 accent if hsv else panel,chrome if hsv else paper,14)
        h.control_state(HUE,enabled,hsv)

    def preview(self, left: Float32, bottom: Float32, rail: Float32, enabled: Bool,
                chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,bottom-PREVIEW_HEIGHT,rail+16,PREVIEW_HEIGHT+6,12,chrome)
        var row = bottom-94
        var label = Float32(66 if rail < 400 else 102)
        var center = left+rail-158
        h.text(5,left,row,label,44,String("Mid " if rail < 400 else "Midpoint ",self.midpoint,"%"),14,color=paper)
        h.slider(MIDPOINT,left+label,row,center-left-label-6,44,"Gradient midpoint",
                 Float32(self.midpoint)/100,accent,panel)
        h.control_state(MIDPOINT,enabled,False)
        h.button(CENTER,center,row,62,44,"Center","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CENTER,enabled and self.midpoint != 50,False)
        var label_mode = ("Straight" if self.transition == STRAIGHT else "Curved" if self.transition == CURVED
                          else "Sine" if self.transition == SINE else "Fast start" if self.transition == SPHERE_INCREASING
                          else "Slow start" if self.transition == SPHERE_DECREASING else "Step")
        h.button(TRANSITION,center+66,row,92,44,label_mode,"",h.STYLE_TOOL,panel,paper,14)
        h.control_state(TRANSITION,enabled,False)
        var span = (rail+4)/4
        for i in range(4):
            self._option(Int32(SHAPE+i),left+Float32(i)*span,bottom-44,span-4,
                         enabled,chrome,panel,paper,accent)
