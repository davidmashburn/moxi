"""Page coordinates for cloning between independent pixel layers."""
from moxi.pixel_brush import PixelBrush
from .studio import Studio


struct CloneLayers(ImplicitlyCopyable):
    """Cycle from the destination down through visible pixel layers, then wrap."""
    var target: Int
    var source: Int
    var available: Bool

    def __init__(out self):
        self.target = -1
        self.source = -1
        self.available = False

    def __init__(out self, book: Studio):
        self.target = book.current_layer
        self.source = self.target
        self.available = False
        self.available = self._next(book) != self.target

    def other(self) -> Bool:
        return self.source != self.target

    def _next(self, book: Studio) -> Int:
        var start = book.order.position(self.source)
        var count = len(book.layers)
        for i in range(1,count):
            var layer = book.order.at((start+count-i)%count)
            if book.is_pixel(layer) and book.layers[layer].style.visible:
                return layer
        return self.target

    def advance(mut self, book: Studio):
        self.source = self._next(book)

    def contains(self, book: Studio, x: Int, y: Int) -> Bool:
        if not self._valid(book):
            return False
        ref layer = book.layers[self.source]
        return book.planes[layer.plane].contains(x-layer.origin.x,y-layer.origin.y)

    def _valid(self, book: Studio) -> Bool:
        return (self.target == book.current_layer and book.is_pixel(self.target)
                and book.is_pixel(self.source) and book.layers[self.source].style.visible)

    def source_plane(self, book: Studio) raises -> Int:
        if not self.other() or not self._valid(book) or book.pixel_target != self.target:
            raise Error("Choose a visible clone source")
        return book.layers[self.source].plane

    def draw(self, mut book: Studio, mut brush: PixelBrush, x: Float64, y: Float64,
             pressure: Float64) raises:
        """Keep the brush offset in page pixels between samples, even on failure."""
        var src = self.source_plane(book)
        var dest = book.layers[self.target].plane
        var a = book.layers[self.target].origin
        var b = book.layers[self.source].origin
        var dx = brush.offset_x
        var dy = brush.offset_y
        # The projection already includes the page offset between the
        # picked source and the first dab. Only change coordinate systems.
        brush.offset_x = (0 if brush.projection else dx)+a.x-b.x
        brush.offset_y = (0 if brush.projection else dy)+a.y-b.y
        try:
            brush.draw_from(book.planes,dest,src,x,y,pressure)
        finally:
            brush.offset_x = dx
            brush.offset_y = dy
