"""Choose how a layer meets the page, without scaling its contents."""
from std.math import ceil
from moxi import app_host as h
from moxi.pixel_tiles import TileBounds, MAX_SIDE
from moxi_vector.studio import PixelOrigin


comptime BOUNDS = 1310
comptime GROW = BOUNDS+1
comptime FIT = BOUNDS+2


struct BoundsPanel(ImplicitlyCopyable):
    var page: TileBounds
    var union_box: TileBounds
    var grow: Bool
    var choice: Bool
    var clips: Bool
    var outside: Bool

    def __init__(out self, origin: PixelOrigin, width: Int, height: Int,
                 page_width: Float32, page_height: Float32):
        # Use the same whole-pixel frame as a new pixel layer. Both
        # candidates are expressed relative to the old layer's origin.
        var x = -origin.x
        var y = -origin.y
        var r = x+Int(ceil(page_width))
        var b = y+Int(ceil(page_height))
        self.page = TileBounds(x,y,r,b)
        self.union_box = TileBounds(min(0,x),min(0,y),max(width,r),max(height,b))
        self.clips = x > 0 or y > 0 or r < width or b < height
        self.outside = r <= 0 or b <= 0 or x >= width or y >= height
        # Offer two modes only if they produce different, valid edits.
        # Default to preserving all the off-page samples when possible.
        self.choice = (self.clips and (x < 0 or y < 0 or r > width or b > height)
                       and self.union_box.right-self.union_box.x <= MAX_SIDE
                       and self.union_box.bottom-self.union_box.y <= MAX_SIDE)
        self.grow = self.choice

    def box(self) -> TileBounds:
        return self.union_box if self.grow else self.page

    def change(mut self, id: Int32) -> Bool:
        if not self.choice or (id != GROW and id != FIT) or self.grow == (id == GROW):
            return False
        self.grow = id == GROW
        return True

    def confirm(self) -> String:
        if self.grow or not self.clips:
            return "Apply transform"
        return "Clip all pixels" if self.outside else "Clip to page"

    def controls(self, left: Float32, y: Float32, rail: Float32,
                 chrome: UInt32, panel: UInt32, paper: UInt32, accent: UInt32):
        if self.choice:
            var half = (rail+4)/2
            for i in range(2):
                var id = Int32(GROW if not i else FIT)
                var active = self.grow == (id == GROW)
                var label = "Grow only" if not i else "Fit · clips all" if self.outside else "Fit page · clips"
                h.button(id,left+Float32(i)*half,y,half-4,44,label,"",h.STYLE_TOOL,
                         accent if active else panel,chrome if active else paper,14)
                h.control_state(id,True,active)
        else:
            var note = ("Layer is entirely outside the page" if self.outside else
                        "Fit page removes off-page pixels" if self.clips else
                        "Fit page adds transparent margins")
            h.text(2,left,y,rail,44,note,14,color=paper)
