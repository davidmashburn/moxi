"""Pixel layer commands. Keep the vector presets intact when switching tools."""
from std.math import ceil, floor
from moxi import app_host as h
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import MAX_SIDE
from moxi_vector.studio import Studio, PixelOrigin
from moxi_vector.ink import InkSample
from recovery import Recovery
import pixel_wire


comptime NEW_PIXELS = 900
comptime SAMPLE = 901
comptime ALPHA = 902
comptime PLACE = 903
comptime LOCK_ALPHA = 904
comptime MOVE = 905
comptime RESET = 906
comptime CENTER = 907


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


def reposition(mut book: Studio, mut journal: Recovery, origin: PixelOrigin) raises -> Bool:
    var layer = book.current_layer
    if book.layers[layer].origin == origin:
        return False
    var record = pixel_wire.move(layer,origin)
    if not journal.admit(len(record)):
        return False
    book.move_pixels(layer,origin)
    journal.write(record^)
    return True


def _shift(start: Int, delta: Float64) -> Int:
    return max(-MAX_SIDE,min(MAX_SIDE,start+Int(floor(delta+0.5))))


struct PixelTools(Movable):
    var cache_epoch: UInt64
    var cache_count: Int
    var stroke: PixelBrush
    var panel: Bool
    var positioning: Bool
    var dragging: Bool
    var anchor: InkSample
    var preview: PixelOrigin
    var picking: Bool
    var alpha: Int
    var diameter: Float64

    def __init__(out self):
        self.cache_epoch = 0
        self.cache_count = 0
        self.positioning = False
        self.dragging = False
        self.anchor = InkSample(0,0,0)
        self.preview = PixelOrigin(0,0)
        self.stroke = PixelBrush.start(1,0)
        self.panel = False
        self.picking = False
        self.alpha = 255
        self.diameter = 12

    def close(mut self):
        self.positioning = False
        self.panel = False
        self.picking = False

    def position_controls(self, book: Studio, left: Float32, bottom: Float32, rail: Float32,
                          idle: Bool, panel: UInt32, paper: UInt32):
        var origin = self.preview if self.dragging else book.layers[book.current_layer].origin
        var cell = min(Float32(104),rail*0.23)
        h.text(2,left,bottom+8,rail-2*cell-4,44,String("X ",origin.x,"   Y ",origin.y),14,color=paper)
        h.button(CENTER,left+rail-2*cell,bottom+8,cell-4,44,"Center","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(CENTER,idle,False)
        h.button(RESET,left+rail-cell,bottom+8,cell,44,"Reset","",h.STYLE_TOOL,panel,paper,14)
        h.control_state(RESET,idle and origin != PixelOrigin(0,0),False)

    def start_move(mut self, origin: PixelOrigin, point: InkSample):
        self.dragging = True
        self.anchor = point
        self.preview = origin

    def drag(mut self, origin: PixelOrigin, point: InkSample) raises:
        if not point.valid():
            raise Error("Invalid layer position")
        self.preview = PixelOrigin(_shift(origin.x,point.x-self.anchor.x),
                                   _shift(origin.y,point.y-self.anchor.y))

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
        var x = Int(floor(point.x))-layer.origin.x
        var y = Int(floor(point.y))-layer.origin.y
        if not book.planes[layer.plane].contains(x,y):
            return False
        var color = book.planes[layer.plane].sample(x,y)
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
        var origin = book.layers[book.pixel_target].origin
        self.stroke.draw(book.planes[plane],point.x-Float64(origin.x),point.y-Float64(origin.y),point.pressure)

    def finish(self, mut book: Studio, mut journal: Recovery) raises:
        # Encode before publishing so an oversize stroke leaves redo intact.
        var record = pixel_wire.encode(book)
        if not len(record) or not journal.admit(len(record)):
            book.cancel_pixels()
            return
        if book.commit_pixels():
            journal.write(record^)
