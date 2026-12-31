"""Pattern and strength for the active pixel brush."""
from moxi import app_host as h
from moxi import pixel_texture as tx


comptime OPEN = 1200
comptime KIND = OPEN+1
comptime SCALE = KIND+tx.DOTS+1
comptime DEPTH = SCALE+tx.MAX_SHIFT+1
comptime BACK = DEPTH+1


def name(kind: Int) -> String:
    return ("Grain" if kind == tx.GRAIN else "Weave" if kind == tx.WEAVE else
            "Dots" if kind == tx.DOTS else "Solid")


struct TexturePanel(ImplicitlyCopyable):
    var brush: tx.PixelTexture
    var expanded: Bool

    def __init__(out self):
        self.brush = tx.PixelTexture()
        self.expanded = False

    def action(mut self, id: Int, x: Float32) -> Bool:
        if id == BACK:
            self.expanded = False
        elif KIND <= id < SCALE:
            self.brush.kind = id-KIND
        elif SCALE <= id < DEPTH and self.brush.kind != tx.SOLID:
            self.brush.shift = id-SCALE
        elif id == DEPTH and self.brush.kind != tx.SOLID:
            self.brush.depth = Int(h.clamp(x,0,1)*100+0.5)
        else:
            return False
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, done: Int32,
                 idle: Bool, chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        var cell = (rail+4)/Float32(tx.DOTS+1)
        for kind in range(tx.DOTS+1):
            var selected = self.brush.kind == kind
            var id = Int32(KIND+kind)
            h.button(id,left+cell*Float32(kind),bottom-194,cell-4,44,name(kind),"",h.STYLE_TOOL,
                     accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,idle,selected)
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
        h.button(BACK,left,bottom-44,72,44,"Back","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(BACK,idle,False)
        h.button(done,left+rail-72,bottom-44,72,44,"Done","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(done,idle,False)
