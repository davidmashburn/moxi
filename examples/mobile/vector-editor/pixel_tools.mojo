"""Pixel layer commands. Keep the vector presets intact when switching tools."""
from std.math import ceil, floor
from moxi import app_host as h
from moxi.pixel_brush import PixelBrush
from moxi_vector.studio import Studio
from moxi_vector.ink import InkSample
from recovery import Recovery
import pixel_wire


comptime NEW_PIXELS = 900
comptime SAMPLE = 901
comptime ALPHA = 902
comptime PLACE = 903
comptime LOCK_ALPHA = 904


def create(mut book: Studio, mut journal: Recovery, width: Float32, height: Float32) raises -> Bool:
    var w = Int(ceil(width))
    var ht = Int(ceil(height))
    var record = pixel_wire.create(len(book.layers),w,ht)
    if not journal.admit(len(record)):
        return False
    journal.header(width,height)
    if not journal.writable():
        return False
    book.add_pixel_layer(w,ht)
    journal.write(record^)
    return True


struct PixelTools(Movable):
    var cache_epoch: UInt64
    var cache_count: Int
    var stroke: PixelBrush
    var panel: Bool
    var picking: Bool
    var alpha: Int
    var diameter: Float64

    def __init__(out self):
        self.cache_epoch = 0
        self.cache_count = 0
        self.stroke = PixelBrush.start(1,0)
        self.panel = False
        self.picking = False
        self.alpha = 255
        self.diameter = 12

    def close(mut self):
        self.panel = False
        self.picking = False

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,bottom-52,rail+16,58,12,chrome)
        h.button(SAMPLE,left,bottom-44,108,44,"Cancel" if self.picking else "Sample pixel","",
                 h.STYLE_TOOL,accent if self.picking else panel,chrome if self.picking else paper,14)
        h.control_state(SAMPLE,idle,self.picking)
        h.text(4,left+116,bottom-44,52,44,String((self.alpha*100+127)//255,"%"),14,color=paper)
        h.slider(ALPHA,left+168,bottom-44,rail-168,44,"Pixel brush opacity",
                 Float32(self.alpha-1)/254,accent,panel)
        h.control_state(ALPHA,idle and not self.picking,False)

    def pick(mut self, mut book: Studio, point: InkSample) raises -> Bool:
        self.picking = False
        ref layer = book.layers[book.current_layer]
        if not layer.style.visible or layer.plane < 0:
            return False
        var color = book.planes[layer.plane].sample(Int(floor(point.x)),Int(floor(point.y)))
        if not (color & 255):
            return False
        book.color = color | 255
        self.alpha = Int(color & 255)
        return True

    def begin(mut self, mut book: Studio, point: InkSample, erase: Bool, size: Float32) raises:
        book.begin_pixels(book.current_layer)
        self.stroke = PixelBrush.start(Float64(size) if erase else self.diameter,
                                       (book.color & 0xFFFFFF00) | UInt32(self.alpha),erase)
        self.draw(book,point)

    def draw(mut self, mut book: Studio, point: InkSample) raises:
        var plane = book.layers[book.pixel_target].plane
        self.stroke.draw(book.planes[plane],point.x,point.y,point.pressure)

    def finish(self, mut book: Studio, mut journal: Recovery) raises:
        # Encode before publishing so an oversize stroke leaves redo intact.
        var record = pixel_wire.encode(book)
        if not len(record) or not journal.admit(len(record)):
            book.cancel_pixels()
            return
        if book.commit_pixels():
            journal.write(record^)
