"""Preview a page selection as editable grid edges on a new vector layer."""
from std.math import ceil
from moxi import app_host as h
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.bezier import BezierPath
from moxi_vector.selection_trace import SelectionTrace, DEFAULT_THRESHOLD
from moxi_vector.studio import Studio
from recovery import Recovery
import selection_path_wire as wire


comptime TO_PATH = 1320
comptime THRESHOLD = TO_PATH+1
comptime _BATCH = 16


struct TracePanel(Movable):
    var source: PixelMarquee
    var width: Float32
    var height: Float32
    var threshold: Int
    var operation: Optional[SelectionTrace]
    var path: Optional[BezierPath]
    var message: String
    var displayed: Bool

    def __init__(out self, source: PixelMarquee, width: Float32, height: Float32) raises:
        self.source = source
        self.width = width
        self.height = height
        self.threshold = DEFAULT_THRESHOLD
        self.operation = SelectionTrace(source,Int(ceil(width)),Int(ceil(height)))
        self.path = None
        self.message = "Tracing selection…"
        self.displayed = False

    def change(mut self, id: Int32, value: Float32) raises -> Bool:
        if id != THRESHOLD:
            return False
        var threshold = 1+Int(h.clamp(value,0,1)*254+0.5)
        if threshold == self.threshold:
            return False
        self.threshold = threshold
        self.displayed = False
        self.operation = None
        self.path = None
        self.message = "Tracing selection…"
        self.operation = SelectionTrace(self.source,Int(ceil(self.width)),Int(ceil(self.height)),threshold)
        return True

    def advance(mut self) -> Bool:
        try:
            if not self.operation.value().advance(_BATCH):
                return False
            var op = self.operation.take()
            self.path = op^.finish()
            self.message = String(self.path.value().count()," nodes · New vector layer")
        except error:
            self.operation = None
            self.message = String(error)
        return True

    def publish(mut self, mut book: Studio, mut journal: Recovery) raises -> Bool:
        if not self.displayed or not self.path:
            return False
        var source = book.pixel_target
        var record = wire.encode(source,self.path.value(),book.color,self.width,self.height)
        if not journal.admit(len(record)):
            return False
        book.cancel_pixels()
        book.place_trace(source,self.path.take(),book.color)
        journal.write(record^)
        return True

    def controls(self, left: Float32, bottom: Float32, rail: Float32, chrome: UInt32,
                 panel: UInt32, paper: UInt32, accent: UInt32):
        h.rect(left-8,bottom-102,rail+16,162,12,chrome)
        h.text(4,left+6,bottom-94,rail-12,44,self.message,14,color=paper)
        h.text(5,left+6,bottom-44,116,44,String("Threshold ",self.threshold),14,color=paper)
        h.slider(THRESHOLD,left+124,bottom-44,rail-124,44,"Selection threshold",
                 Float32(self.threshold-1)/254,accent,panel)
