"""Placement and live guides for the two drawing symmetry tools."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.symmetry import Mirror, MAX_SPOKES, MIN_SPOKES, MAX_TILT

comptime RADIAL = 372
comptime FEWER = 373
comptime MORE = 374
comptime PLACE = 375
comptime ANGLE = 699
comptime PAIR = 700
comptime RESET = 376


struct Spokes(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var mirror_x: Float64
    var mirror_y: Float64
    var angle: Int
    var picking: Bool
    var count: Int

    def __init__(out self):
        self.x = -1
        self.y = -1
        self.mirror_x = -1
        self.mirror_y = -1
        self.angle = 0
        self.picking = False
        self.count = 4

    def cx(self, mode: Mirror, width: Float32) -> Float64:
        var x = self.x if mode.rotating() else self.mirror_x
        return x if x >= 0 else Float64(width)/2

    def cy(self, mode: Mirror, height: Float32) -> Float64:
        var y = self.y if mode.rotating() else self.mirror_y
        return y if y >= 0 else Float64(height)/2

    def tilt(self, mode: Mirror) -> Int:
        return 0 if mode.rotating() or mode == Mirror.OFF else self.angle

    def custom(self, mode: Mirror) -> Bool:
        return (mode != Mirror.OFF and not mode.rotating()
                and (self.angle != 0 or self.mirror_x >= 0))

    def place(mut self, mode: Mirror, x: Float64, y: Float64):
        if mode.rotating():
            self.x = x
            self.y = y
        else:
            self.mirror_x = x
            self.mirror_y = y
        self.picking = False

    def action(mut self, id: Int, mode: Mirror, fraction: Float32) -> Mirror:
        self.picking = id == PLACE and not self.picking
        if id == RADIAL:
            return Mirror.X if mode.rotating() else Mirror.radial(self.count)
        if not mode.rotating():
            if id == RESET:
                self.mirror_x = -1
                self.mirror_y = -1
                self.angle = 0
            elif id == ANGLE and Float32(0) <= fraction <= 1:
                self.angle = Int(fraction*Float32(2*MAX_TILT)+0.5)-MAX_TILT
            return mode
        if id == FEWER:
            self.count = max(MIN_SPOKES,self.count-1)
        elif id == MORE:
            self.count = min(MAX_SPOKES,self.count+1)
        elif id == RESET:
            self.x = -1
            self.y = -1
        return Mirror.radial(self.count,mode.paired() != (id == PAIR))

    def guides(self, mode: Mirror, x: Float32, y: Float32, scale: Float32,
               width: Float32, height: Float32):
        var cx = x+Float32(self.cx(mode,width))*scale
        var cy = y+Float32(self.cy(mode,height))*scale
        var length = (width+height)*scale
        if mode.rotating():
            for i in range(mode.count()):
                var image = Mirror.rotation(i,mode.count(),0,0)
                var color = UInt32(0x2059CD44 if mode.paired() and i%2 else 0x2059CD88)
                h.line(cx,cy,cx-Float32(image.c)*length,cy-Float32(image.d)*length,1,color)
        else:
            # I + reflection projects onto the fixed line at twice scale.
            # Use its longer column so the guide always spans the page.
            var m = Mirror.Y.image(1,0,0,self.angle)
            var c = Float32(1+m.a if m.a >= 0 else m.c)*length
            var s = Float32(m.b if m.a >= 0 else 1+m.d)*length
            if mode.value & Mirror.X.value:
                h.line(cx-s,cy+c,cx+s,cy-c,1,0x2059CD88)
            if mode.value & Mirror.Y.value:
                h.line(cx-c,cy-s,cx+c,cy+s,1,0x2059CD88)
            if not self.custom(mode) and not self.picking:
                return
        h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
        h.ellipse(cx-3,cy-3,6,6,0x2059CDFF)

    def controls(self, mode: Mirror, left: Float32, y: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var radial = mode.rotating()
        var cell = (rail+4)/6
        h.button(RADIAL,left,y,cell-4,44,"Radial","",h.STYLE_TOOL,
                 accent if radial else panel,chrome if radial else paper,14)
        h.control_state(RADIAL,idle,radial)
        if radial:
            h.button(FEWER,left+cell,y,cell-4,44,"Fewer spokes",icons.DECREASE,h.STYLE_TOOL,panel,paper,18)
            h.control_state(FEWER,idle and self.count > MIN_SPOKES,False)
            var label = String("Pair ",mode.count(),"×")
            h.button(PAIR,left+2*cell,y,cell-4,44,label^,"",h.STYLE_TOOL,
                     accent if mode.paired() else panel,chrome if mode.paired() else paper,14)
            h.control_state(PAIR,idle,mode.paired())
            h.button(MORE,left+3*cell,y,cell-4,44,"More spokes",icons.INCREASE,h.STYLE_TOOL,panel,paper,18)
            h.control_state(MORE,idle and self.count < MAX_SPOKES,False)
        else:
            h.text(4,left+cell,y,cell,44,String(self.angle,"°"),14,weight=h.WEIGHT_BOLD,align=h.ALIGN_CENTER,color=paper)
            h.slider(ANGLE,left+2*cell,y,2*cell-4,44,"Mirror angle",
                     Float32(self.angle+MAX_TILT)/Float32(2*MAX_TILT),accent,panel)
            h.control_state(ANGLE,idle,False)
        h.button(PLACE,left+4*cell,y,cell-4,44,"Place","",h.STYLE_TOOL,
                 accent if self.picking else panel,chrome if self.picking else paper,14)
        h.control_state(PLACE,idle,self.picking)
        h.button(RESET,left+5*cell,y,cell-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,idle and (self.x >= 0 if radial else self.custom(mode)),False)
