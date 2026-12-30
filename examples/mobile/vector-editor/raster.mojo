"""Page-space PNG strips. Encoder ownership alternates between the canvas
and the host queue. Readiness and completion schedule the next display tick.
"""
from moxi import host_documents as docs
from std.math import ceil
from moxi_vector.visibility import InkBounds


struct Raster(Movable):
    var scale: Int
    var height: Int
    var row: Int
    var revision: UInt64

    def __init__(out self):
        self.scale = 2
        self.height = 0
        self.row = 0
        self.revision = 0

    def active(self) -> Bool:
        return self.height > 0

    def pixels(self, value: Float32) -> Int:
        return Int(ceil(Float64(value)*Float64(self.scale)))

    def begin(mut self, width: Float32, height: Float32, revision: UInt64) -> Bool:
        if self.active() or not docs.begin_png(self.pixels(width), self.pixels(height)):
            return False
        self.row = 0
        self.height = self.pixels(height)
        self.revision = revision
        return True

    def cancel(mut self):
        if self.active():
            docs.cancel_png()
            self.height = 0

    def acquire(mut self, revision: UInt64) -> Int:
        if self.revision != revision:
            self.cancel()
            return 0
        var rows = docs.acquire_png(self.row)
        if rows < 0:
            self.height = 0
        return max(rows, 0)

    def viewport(self, rows: Int, width: Float32) -> InkBounds:
        var margin = docs.png_margin()
        return InkBounds(0, Float64(self.row-margin)/Float64(self.scale), Float64(width),
                         Float64(self.row+rows+margin)/Float64(self.scale))

    def submit(mut self, rows: Int):
        self.row += rows
        if not docs.submit_png() or self.row >= self.height:
            self.height = 0
