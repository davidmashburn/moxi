"""Pattern and strength for the active pixel brush."""
from moxi import app_host as h
from moxi import pixel_texture as tx
from moxi.pixel_pattern import PixelPattern


comptime OPEN = 1200
comptime KIND = OPEN+1
comptime CAPTURE = KIND+tx.DARKNESS+1
comptime SCALE = CAPTURE+1
comptime DEPTH = SCALE+tx.MAX_SHIFT+1
comptime BACK = DEPTH+1
comptime STAMP = BACK+1
comptime COLOR = STAMP+1


def name(kind: Int) -> String:
    if kind == tx.ALPHA or kind == tx.DARKNESS:
        return "Alpha" if kind == tx.ALPHA else "Darkness"
    return ("Grain" if kind == tx.GRAIN else "Weave" if kind == tx.WEAVE else
            "Dots" if kind == tx.DOTS else "Solid")


struct TexturePanel(ImplicitlyCopyable):
    var brush: tx.PixelTexture
    var expanded: Bool

    def __init__(out self):
        self.brush = tx.PixelTexture()
        self.expanded = False

    def install(mut self, sample: PixelPattern):
        self.brush.pattern = sample
        if self.brush.kind != tx.DARKNESS:
            self.brush.kind = tx.ALPHA
        self.brush.set_stamp(self.brush.tip.active(),self.brush.tip.colored())

    def action(mut self, id: Int, x: Float32) -> Bool:
        if id == BACK:
            self.expanded = False
        elif KIND <= id < CAPTURE:
            if id >= KIND+tx.ALPHA and not self.brush.pattern.active():
                return False
            self.brush.kind = id-KIND
            self.brush.set_stamp(self.brush.tip.active())
        elif id == COLOR and self.brush.tip.active():
            self.brush.kind = tx.ALPHA
            self.brush.set_stamp(True,colored=True)
        elif id == STAMP and self.brush.kind >= tx.ALPHA and self.brush.pattern.active():
            self.brush.set_stamp(not self.brush.tip.active())
        elif self.brush.tip.active():
            return False
        elif SCALE <= id < DEPTH and self.brush.kind != tx.SOLID:
            self.brush.shift = id-SCALE
        elif id == DEPTH and self.brush.kind != tx.SOLID:
            self.brush.depth = Int(h.clamp(x,0,1)*100+0.5)
        else:
            return False
        return True

    def preview(self, left: Float32, top: Float32, panel: UInt32, accent: UInt32, colored: Bool):
        """Show the unrotated stamp. Merge equal neighbors into one run."""
        ref tip = self.brush.tip
        var w = Float64(self.brush.pattern.width())
        var hgt = Float64(self.brush.pattern.height())
        comptime SIDE = 16
        var scale = max(w,hgt)/SIDE
        var x0 = (w-scale*SIDE)/2
        var y0 = (hgt-scale*SIDE)/2
        h.rect(left,top,44,44,8,panel)
        for row in range(SIDE):
            var y = y0+Float64(row)*scale
            var last = UInt32(0)
            var start = 0
            for col in range(SIDE+1):
                var x = x0+Float64(col)*scale
                var pixel = UInt32(0)
                if col < SIDE:
                    if colored:
                        pixel = tip.rgba(x,y,x+scale,y+scale)
                    else:
                        var a = tip.weight(x,y,x+scale,y+scale)
                        if a:
                            pixel = (accent & 0xFFFFFF00)|UInt32(a)
                if pixel != last:
                    if last:
                        h.rect(left+6+Float32(2*start),top+6+Float32(2*row),Float32(2*(col-start)),2,
                               0,last)
                    start = col
                    last = pixel

    def controls(self, left: Float32, bottom: Float32, rail: Float32, done: Int32,
                 idle: Bool, can_capture: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var cell = (rail+4)/Float32(tx.DOTS+1)
        for kind in range(tx.DOTS+1):
            var selected = self.brush.kind == kind
            var id = Int32(KIND+kind)
            h.button(id,left+cell*Float32(kind),bottom-244,cell-4,44,name(kind),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle,selected)
        var stamp = self.brush.tip.active()
        var colored = self.brush.tip.colored() and can_capture
        cell = (rail+4)/Float32(4 if stamp and can_capture else 3)
        h.button(CAPTURE,left,bottom-194,cell-4,44,"Capture","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CAPTURE,idle and can_capture,False)
        ref tile = self.brush.pattern
        for kind in range(tx.ALPHA,tx.DARKNESS+1):
            var selected = self.brush.kind == kind and not colored
            var id = Int32(KIND+kind)
            var x = left+cell*Float32(1+kind-tx.ALPHA)
            h.button(id,x,bottom-194,cell-4,44,name(kind),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle and tile.active(),selected)
        if stamp and can_capture:
            h.button(COLOR,left+3*cell,bottom-194,cell-4,44,"Color","",h.STYLE_TOOL,
                     accent if colored else panel,chrome if colored else paper,14)
            h.control_state(COLOR,idle,colored)
        if tile.active():
            h.text(8,left+68,bottom-44,rail-212,44,String(tile.width()," × ",tile.height()),14,color=paper)
            h.button(STAMP,left+rail-140,bottom-44,76,44,"Stamp","",h.STYLE_TOOL,
                     accent if stamp else panel,chrome if stamp else paper,14)
            h.control_state(STAMP,idle and self.brush.kind >= tx.ALPHA,stamp)
        if stamp:
            self.preview(left,bottom-144,panel,accent,colored)
            h.text(6,left+54,bottom-144,rail-54,44,"Size follows brush diameter",14,color=paper)
            # The parent supplies the live spacing control in the row below.
        else:
            var enabled = idle and self.brush.kind != tx.SOLID
            var label = String("Depth ",self.brush.depth,"%")
            h.text(5,left,bottom-144,94,44,label^,14,color=paper)
            h.slider(DEPTH,left+94,bottom-144,rail-94,44,"Texture depth",Float32(self.brush.depth)/100,accent,panel)
            h.control_state(DEPTH,enabled,False)
            h.text(6,left,bottom-94,60,44,"Scale",14,color=paper)
            cell = (rail-56)/Float32(tx.MAX_SHIFT+1)
            for shift in range(tx.MAX_SHIFT+1):
                var chosen = self.brush.shift == shift
                var key = Int32(SCALE+shift)
                h.button(key,left+60+cell*Float32(shift),bottom-94,cell-4,44,String(1 << shift," px"),"",h.STYLE_TOOL,
                         accent if chosen else panel,chrome if chosen else paper,14)
                h.control_state(key,enabled,chosen)
        h.button(BACK,left,bottom-44,60,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BACK,idle,False)
        h.button(done,left+rail-60,bottom-44,60,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(done,idle,False)
