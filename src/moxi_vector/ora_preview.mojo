"""Render an admitted flat stack in page coordinates without a page buffer."""
from moxi.pixel_composite import PixelComposite
from moxi.pixel_thumbnail import Thumbnail
from moxi.png_writer import PngRows
from .studio import Studio, PixelOrigin


@fieldwise_init
struct _Visible(ImplicitlyCopyable):
    var plane: Int
    var origin: PixelOrigin
    var blend: PixelComposite


struct MergedRows(PngRows, Movable):
    """Collect a thumbnail during measurement. Replay the same rows for ZIP."""
    comptime Source = Studio
    comptime preserve_hidden_rgb = False
    var thumbnail: Thumbnail
    var capture: Bool
    var _visible: List[_Visible]
    var _samples: List[UInt32]

    def __init__(out self, book: Studio, width: Int, height: Int) raises:
        # The writer calls stack_xml first and guards against intervening edits.
        self.thumbnail = Thumbnail(width,height)
        self.capture = True
        self._visible = List[_Visible]()
        self._samples = List[UInt32]()
        for pos in range(1,book.pixel_count+1):
            ref layer = book.layers[book.order.at(pos)]
            if layer.style.visible:
                self._visible.append(_Visible(layer.plane,layer.origin,
                    PixelComposite(layer.style.mode,layer.style.opacity)))

    def gather(mut self, source: Studio, x: Int, y: Int, n: Int,
               mut row: List[UInt32]) raises:
        if not 0 < n <= len(row):
            raise Error("Invalid preview row")
        if n > len(self._samples):
            self._samples = List[UInt32](length=len(row),fill=0)
        for i in range(n):
            row[i] = 0
        for layer in self._visible:
            ref plane = source.planes[layer.plane]
            var sy = y-layer.origin.y
            if not 0 <= sy < plane.height:
                continue
            var left = max(x,layer.origin.x)
            var right = min(x+n,layer.origin.x+plane.width)
            if left >= right:
                continue
            plane.committed_span(left-layer.origin.x,sy,right-left,self._samples)
            for i in range(right-left):
                var k = left-x+i
                row[k] = layer.blend.over(row[k],self._samples[i])
        if self.capture:
            self.thumbnail.append(x,y,n,row)
