"""Whole-layer resize controls. Keep original samples until Apply."""
from moxi import app_host as h
from moxi.pixel_scale import MIN_PERCENT, MAX_PERCENT, scaled
from moxi.pixel_tiles import MAX_SIDE


comptime LINK = 980
comptime ORIGINAL = LINK+1
comptime SMOOTH = ORIGINAL+1
comptime NEAREST = SMOOTH+1
comptime WIDTH = NEAREST+1
comptime HEIGHT = WIDTH+1


struct ScaleSettings(ImplicitlyCopyable):
    var horizontal: Int
    var vertical: Int
    var linked: Bool
    var nearest: Bool

    def __init__(out self, width: Int, height: Int):
        self.horizontal = 200 if width == 1 and height == 1 else 50
        self.vertical = self.horizontal
        self.linked = True
        self.nearest = False

    def change(mut self, id: Int32, value: Float32, width: Int, height: Int) -> Bool:
        """Return whether to replace the current preview."""
        var x = self.horizontal
        var y = self.vertical
        var nearest = self.nearest
        if id == LINK:
            self.linked = not self.linked
            if self.linked:
                y = x
        elif id == ORIGINAL:
            x = 100
            y = 100
        elif id == NEAREST or id == SMOOTH:
            nearest = id == NEAREST
        elif id == WIDTH or id == HEIGHT:
            var percent = MIN_PERCENT + Int(h.clamp(value,0,1)*(MAX_PERCENT-MIN_PERCENT)+0.5)
            if self.linked or id == WIDTH:
                x = percent
            if self.linked or id == HEIGHT:
                y = percent
        else:
            return False
        # When relinking, respect the larger original side's limit too.
        var max_x = min(MAX_PERCENT,(100*MAX_SIDE+49)//width)
        var max_y = min(MAX_PERCENT,(100*MAX_SIDE+49)//height)
        x = min(x,min(max_x,max_y) if self.linked else max_x)
        y = min(y,min(max_x,max_y) if self.linked else max_y)
        var changed = (nearest != self.nearest or scaled(width,x) != scaled(width,self.horizontal)
                       or scaled(height,y) != scaled(height,self.vertical))
        self.horizontal = x
        self.vertical = y
        self.nearest = nearest
        return changed

    def controls(self, left: Float32, bottom: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var top = bottom-144
        h.rect(left-8,top-8,rail+16,bottom-top+14,12,chrome)
        var span = (rail+4)/4
        for i in range(4):
            var id = Int32(LINK+i)
            var active = (self.linked if id == LINK else self.nearest if id == NEAREST
                          else not self.nearest if id == SMOOTH else False)
            var label = ("Link" if id == LINK else "100%" if id == ORIGINAL
                         else "Smooth" if id == SMOOTH else "Nearest")
            h.button(id,left+Float32(i)*span,top,span-4,44,label,"",h.STYLE_TOOL,
                     accent if active else panel,chrome if active else paper,14)
            h.control_state(id,True,active)
        for i in range(2):
            var y = top+50*Float32(i+1)
            var id = Int32(WIDTH+i)
            var label = String("Width" if id == WIDTH else "Height")
            var percent = self.horizontal if id == WIDTH else self.vertical
            var value = Float32(percent-MIN_PERCENT)/(MAX_PERCENT-MIN_PERCENT)
            h.text(Int32(5+i),left+4,y,104,44,String(label," ",percent,"%"),14,color=paper)
            h.slider(id,left+108,y,rail-108,44,label,value,accent,panel)
            h.control_state(id,True,False)
