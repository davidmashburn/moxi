"""Expand, contract or outline a snapshot of the current selection."""
from std.math import ceil
from moxi import app_host as h
import moxi.pixel_morphology as morph
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_preview import MaskPreview


comptime MODE = 1004
comptime RADIUS = MODE+morph.BORDER+1
comptime EXTEND = RADIUS+1
comptime BATCH_STEPS = 32


struct EdgePanel(Movable):
    var source: PixelMarquee
    var region: PixelMarquee
    var preview: MaskPreview
    var width: Int
    var height: Int
    var mode: Int
    var radius: Int
    var extend: Bool
    var operation: Optional[morph.SelectionFilter]
    var displayed: Bool

    def __init__(out self, source: PixelMarquee, width: Float32, height: Float32) raises:
        self.source = source
        self.width = Int(ceil(width))
        self.height = Int(ceil(height))
        self.region = PixelMarquee.all()
        self.mode = morph.GROW
        self.radius = 4
        self.extend = False
        self.preview = MaskPreview()
        self.displayed = False
        self.operation = morph.SelectionFilter(source,self.width,self.height,self.mode,self.radius)

    def advance(mut self) raises -> Bool:
        if not self.operation.value().advance(BATCH_STEPS):
            return False
        var op = self.operation.take()
        self.region = op^.finish()
        return True

    def change(mut self, id: Int32, value: Float32) raises -> Bool:
        if MODE <= Int(id) <= MODE+morph.BORDER:
            if self.mode == Int(id)-MODE:
                return False
            self.mode = Int(id)-MODE
        elif id == RADIUS:
            var radius = 1+Int(h.clamp(value,0,1)*Float32(morph.MAX_RADIUS-1)+0.5)
            if radius == self.radius:
                return False
            self.radius = radius
        elif id == EXTEND and self.mode != morph.GROW:
            self.extend = not self.extend
        else:
            return False
        # Release the last draft before constructing its replacement.
        self.operation = None
        self.region = PixelMarquee.all()
        self.preview = MaskPreview()
        self.displayed = False
        self.operation = morph.SelectionFilter(self.source,self.width,self.height,
                                               self.mode,self.radius,self.extend)
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,bottom-152,rail+16,212,12,chrome)
        var span = (rail+4)/3
        for i in range(morph.GROW,morph.BORDER+1):
            var selected = self.mode == i
            var id = Int32(MODE+i)
            h.button(id,left+Float32(i)*span,bottom-144,span-4,44,
                     "Grow" if i == morph.GROW else "Shrink" if i == morph.SHRINK else "Border",
                     "",h.STYLE_TOOL,accent if selected else panel,chrome if selected else paper,14)
            h.control_state(id,True,selected)
        h.text(4,left+6,bottom-94,110,44,String("Radius ",self.radius," px"),14,color=paper)
        h.slider(RADIUS,left+116,bottom-94,rail-116,44,"Edge radius",
                 Float32(self.radius-1)/Float32(morph.MAX_RADIUS-1),accent,panel)
        var enabled = self.mode != morph.GROW
        var on = enabled and self.extend
        h.button(EXTEND,left,bottom-44,rail/2-2,44,"Keep page edge","",h.STYLE_TOOL,
                 accent if on else panel,chrome if on else paper,14)
        h.control_state(EXTEND,enabled,on)
        h.text(5,left+rail/2+10,bottom-44,rail/2-12,44,
               "Both sides" if self.mode == morph.BORDER else
               "Inside" if self.mode == morph.SHRINK else "Outside",14,color=paper)
