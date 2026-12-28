"""Radial guide and session settings. The accepted gesture stores its center."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.symmetry import Mirror, MAX_SPOKES, MIN_SPOKES

comptime RADIAL = 372
comptime FEWER = 373
comptime MORE = 374
comptime PLACE = 375
comptime RESET = 376


struct Spokes(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var picking: Bool
    var count: Int

    def __init__(out self):
        self.x = -1
        self.y = -1
        self.picking = False
        self.count = 4

    def cx(self, mode: Mirror, width: Float32) -> Float64:
        return self.x if mode.rotating() and self.x >= 0 else Float64(width)/2

    def cy(self, mode: Mirror, height: Float32) -> Float64:
        return self.y if mode.rotating() and self.y >= 0 else Float64(height)/2

    def action(mut self, id: Int, mode: Mirror) -> Mirror:
        self.picking = id == PLACE and not self.picking and mode.rotating()
        if id == RADIAL:
            return Mirror.X if mode.rotating() else Mirror.radial(self.count)
        if not mode.rotating():
            return mode
        if id == FEWER:
            self.count = max(MIN_SPOKES,self.count-1)
        elif id == MORE:
            self.count = min(MAX_SPOKES,self.count+1)
        elif id == RESET:
            self.x = -1
            self.y = -1
        return Mirror.radial(self.count)

    def guides(self, mode: Mirror, x: Float32, y: Float32, scale: Float32,
               width: Float32, height: Float32):
        var cx = x+Float32(self.cx(mode,width))*scale
        var cy = y+Float32(self.cy(mode,height))*scale
        var length = (width+height)*scale
        for i in range(mode.count()):
            var image = mode.image(i,0,0)
            h.line(cx,cy,cx+Float32(image.b)*length,cy-Float32(image.d)*length,1,0x2059CD66)
        h.ellipse(cx-5,cy-5,10,10,0xFFFFFFFF)
        h.ellipse(cx-3,cy-3,6,6,0x2059CDFF)

    def controls(self, mode: Mirror, left: Float32, y: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var radial = mode.rotating()
        var cell = (rail+4)/Float32(6 if radial else 1)
        h.button(RADIAL,left,y,cell-4,44,"Radial","",h.STYLE_TOOL,
                 accent if radial else panel,chrome if radial else paper,14)
        h.control_state(RADIAL,idle,radial)
        if not radial:
            return
        h.button(FEWER,left+cell,y,cell-4,44,"Fewer spokes",icons.DECREASE,h.STYLE_TOOL,panel,paper,18)
        h.control_state(FEWER,idle and self.count > MIN_SPOKES,False)
        h.text(4,left+2*cell,y,cell-4,44,String(self.count,"×"),16,weight=h.WEIGHT_BOLD,align=h.ALIGN_CENTER,color=paper)
        h.button(MORE,left+3*cell,y,cell-4,44,"More spokes",icons.INCREASE,h.STYLE_TOOL,panel,paper,18)
        h.control_state(MORE,idle and self.count < MAX_SPOKES,False)
        h.button(PLACE,left+4*cell,y,cell-4,44,"Place","",h.STYLE_TOOL,
                 accent if self.picking else panel,chrome if self.picking else paper,14)
        h.control_state(PLACE,idle,self.picking)
        h.button(RESET,left+5*cell,y,cell-4,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,idle and self.x >= 0,False)
