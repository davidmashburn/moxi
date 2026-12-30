"""Pixel layer commands. Keep the vector presets intact when switching tools."""
from std.memory import OwnedPointer
from std.time import perf_counter_ns
from moxi.pixel_flood import PixelFlood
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
comptime FILL = 908
comptime THRESHOLD = 909
comptime STOP_FILL = 910
comptime DUPLICATE = 911
comptime FILL_ROWS = 128
comptime ENCODE_TILES = 4
comptime MAX_BATCHES = 24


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


def duplicate(mut book: Studio, mut journal: Recovery) raises -> Bool:
    var layer = book.current_layer
    var record = pixel_wire.duplicate(layer)
    if not journal.admit(len(record)):
        return False
    book.duplicate_pixels(layer)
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


def _publish(mut book: Studio, mut journal: Recovery, var record: List[UInt8]) raises:
    if not len(record) or not journal.admit(len(record)):
        book.cancel_pixels()
        return
    if book.commit_pixels():
        journal.write(record^)


struct FillJob(Movable):
    var fill: PixelFlood
    var writer: Optional[pixel_wire.PatchWriter]

    def __init__(out self, book: Studio, point: InkSample, source: UInt32, tolerance: Int) raises:
        ref layer = book.layers[book.pixel_target]
        var x = Int(floor(point.x))-layer.origin.x
        var y = Int(floor(point.y))-layer.origin.y
        self.fill = PixelFlood(book.planes[layer.plane],x,y,source,tolerance)
        self.writer = None

    def advance(mut self, mut book: Studio, mut journal: Recovery, budget: Int) raises -> Bool:
        var deadline = Int(perf_counter_ns())+budget
        var plane = book.layers[book.pixel_target].plane
        for _ in range(MAX_BATCHES):
            if self.writer:
                if self.writer.value().advance(book,ENCODE_TILES):
                    var record = self.writer.value().finish(book)
                    _publish(book,journal,record^)
                    return True
            elif self.fill.advance(book.planes[plane],FILL_ROWS):
                self.writer = pixel_wire.PatchWriter(book)
            if Int(perf_counter_ns()) >= deadline:
                break
        return False


struct PixelTools(Movable):
    var cache_epoch: UInt64
    var cache_count: Int
    var stroke: PixelBrush
    var panel: Bool
    var bucket: Bool
    var threshold: Int
    var choosing_seed: Bool
    var job: Optional[OwnedPointer[FillJob]]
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
        self.bucket = False
        self.threshold = 0
        self.choosing_seed = False
        self.job = None
        self.anchor = InkSample(0,0,0)
        self.preview = PixelOrigin(0,0)
        self.stroke = PixelBrush.start(1,0)
        self.panel = False
        self.picking = False
        self.alpha = 255
        self.diameter = 12

    def abort(mut self, mut book: Studio):
        self.job = None
        self.dragging = False
        self.choosing_seed = False
        book.cancel_pixels()

    def close(mut self):
        self.bucket = False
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
        if self.job:
            h.button(STOP_FILL,left,bottom-44,110,44,"Cancel fill","",h.STYLE_TOOL,accent,chrome,14)
            h.control_state(STOP_FILL,True,False)
            return
        h.button(SAMPLE,left,bottom-44,104,44,"Cancel" if self.picking else "Sample pixel","",
                 h.STYLE_TOOL,accent if self.picking else panel,chrome if self.picking else paper,14)
        h.control_state(SAMPLE,idle,self.picking)
        h.button(FILL,left+108,bottom-44,60,44,"Fill","",h.STYLE_TOOL,
                 accent if self.bucket else panel,chrome if self.bucket else paper,14)
        h.control_state(FILL,idle,self.bucket)
        if self.bucket:
            h.text(4,left+174,bottom-44,44,44,String(self.threshold),14,color=paper)
            h.slider(THRESHOLD,left+218,bottom-44,rail-218,44,"Fill threshold",
                     Float32(self.threshold)/255,accent,panel)
            h.control_state(THRESHOLD,idle,False)
        else:
            h.text(4,left+174,bottom-44,48,44,String((self.alpha*100+127)//255,"%"),14,color=paper)
            h.slider(ALPHA,left+222,bottom-44,rail-222,44,"Pixel brush opacity",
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
        if self.bucket and not erase:
            self.choosing_seed = True
            return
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
        _publish(book,journal,record^)
