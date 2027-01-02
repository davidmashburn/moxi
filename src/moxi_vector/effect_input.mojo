"""Incremental input statistics for one editable effect in a layer stack."""
from moxi.pixel_effects import EffectTable, PixelEffects
from moxi.pixel_histogram import PixelHistogram
from moxi.pixel_tiles import TILE_SIDE
from .studio import Studio


struct EffectInput(Movable):
    """Read raw layer RGB through the visible prefix, before masking or compositing."""
    var histogram: PixelHistogram
    var _layer: Int
    var _revision: UInt64
    var _prefix: EffectTable
    var _keys: List[Int]
    var _row: List[UInt32]

    def __init__(out self, book: Studio, stack: PixelEffects, index: Int) raises:
        var layer = book.current_layer
        if not book.pixel_editable(layer) or not 0 <= index < len(stack):
            raise Error("Choose an editable layer effect")
        self._layer = layer
        self._revision = book.revision
        var prefix = PixelEffects()
        for i in range(index):
            prefix.append(stack.get(i))
        self._prefix = EffectTable(prefix)
        self._keys = book.planes[book.layers[layer].plane].stored_keys()
        self._row = List[UInt32](length=0 if self._prefix.independent_channels() else TILE_SIDE,fill=0)
        self.histogram = PixelHistogram()
        self.histogram.start()
        self.histogram.ready = not len(self._keys)

    def _validate(self, book: Studio) raises:
        if (book.current_layer != self._layer or book.revision != self._revision
                or book.pixel_target >= 0):
            raise Error("Invalid effect input or changed layer")

    def sample(self, book: Studio, x: Int, y: Int) raises -> UInt32:
        """Sample layer-local input with the same prefix as the histogram."""
        self._validate(book)
        ref plane = book.planes[book.layers[self._layer].plane]
        if not plane.contains(x,y):
            return 0
        var rgba = plane.sample(x,y,False)
        return self._prefix.apply(rgba) if (rgba & 255) != 0 else 0

    def advance(mut self, book: Studio, tiles: Int) raises -> Bool:
        if tiles <= 0:
            raise Error("Invalid effect input or changed layer")
        self._validate(book)
        ref plane = book.planes[book.layers[self._layer].plane]
        if self.histogram.ready:
            return True
        var independent = self._prefix.independent_channels()
        for _ in range(min(tiles,len(self._keys))):
            var key = self._keys.pop()
            if independent:
                plane.count_input(key,self.histogram)
                continue
            var box = plane.stored_bounds(key)
            var width = box.right-box.x
            for y in range(box.y,box.bottom):
                plane.committed_span(box.x,y,width,self._row)
                for i in range(width):
                    var rgba = self._row[i]
                    if rgba & 255:
                        self.histogram.count(self._prefix.apply(rgba),255)
        if not len(self._keys):
            if independent:
                self._prefix.project_histogram(self.histogram)
            self._keys = List[Int]()
            self.histogram.ready = True
        return self.histogram.ready
