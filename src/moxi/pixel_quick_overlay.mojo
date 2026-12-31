"""Incremental Quick Mask overlay. Render only the visible sample grid."""
from .pixel_channel import PixelChannel, SIDE, STRIDE
from .pixel_lasso import MaskRow
from .pixel_mask_paint import painted
from .pixel_preview import MAX_PREVIEW_SIDE, _OPACITY, _background
from .pixel_tiles import PixelPlane


def _edge(position: Int, span: Int, size: Int) -> Int:
    # First sample whose pixel center maps to this coordinate or beyond.
    return (2*min(span,max(0,position))*size+span-1)//(2*span)


struct QuickOverlay(Movable):
    """One retained viewport per scratch plane. Only this view acknowledges
    dirty tiles. Sample the same page pixel centers as MaskPreview.
    """
    var pixels: List[UInt8]
    var width: Int
    var height: Int
    var left: Int
    var top: Int
    var span_x: Int
    var span_y: Int

    def __init__(out self):
        self.pixels = List[UInt8]()
        self.width = 0
        self.height = 0
        self.left = 0
        self.top = 0
        self.span_x = 0
        self.span_y = 0

    def _tile(mut self, key: Int, original: PixelChannel, base: Bool,
              stroke: PixelChannel, painting: Bool, adding: Bool, full: Bool = False) raises -> Int:
        var x = (key%STRIDE)*SIDE
        var y = (key//STRIDE)*SIDE
        if (x+SIDE <= self.left or x >= self.left+self.span_x or y+SIDE <= self.top
                or y >= self.top+self.span_y):
            return 0
        var first = _edge(x-self.left,self.span_x,self.width)
        var last = _edge(x+SIDE-self.left,self.span_x,self.width)
        if first == last:
            return 0
        var start = _edge(y-self.top,self.span_y,self.height)
        var end = _edge(y+SIDE-self.top,self.span_y,self.height)
        var values = MaskRow(0)
        var weights = MaskRow(0)
        var live = painting and key in stroke._tiles
        if not live and key in original._tiles:
            # For a downsampled viewport a tile can contribute just one
            # pixel. Read only those samples, without expanding 64 columns
            # or searching the directory again on each scanline.
            ref tile = original._tiles[key][]
            var zero = UInt8(255) if base else UInt8(0)
            for j in range(start,end):
                var v = self.top+(2*j+1)*self.span_y//(2*self.height)-y
                if len(tile.samples):
                    for i in range(first,last):
                        var u = self.left+(2*i+1)*self.span_x//(2*self.width)-x
                        var value = tile.samples[v*SIDE+u] ^ zero
                        self.pixels[4*(j*self.width+i)+3] = UInt8(((255-Int(value))*_OPACITY+127)//255)
                else:
                    var row = tile.bits[v]
                    if full and not row:
                        continue
                    for i in range(first,last):
                        var u = self.left+(2*i+1)*self.span_x//(2*self.width)-x
                        var selected = base != Bool((row >> UInt64(u)) & 1)
                        self.pixels[4*(j*self.width+i)+3] = 0 if selected else _OPACITY
            return (end-start)*(last-first)
        for j in range(start,end):
            var v = self.top+(2*j+1)*self.span_y//(2*self.height)
            original._hard_row(x,v,SIDE,values,base)
            if live:
                stroke._hard_row(x,v,SIDE,weights,False)
            for i in range(first,last):
                var u = self.left+(2*i+1)*self.span_x//(2*self.width)-x
                var value = values[u]
                if live:
                    value = painted(value,weights[u],adding)
                self.pixels[4*(j*self.width+i)+3] = UInt8(((255-Int(value))*_OPACITY+127)//255)
        return (end-start)*(last-first)

    def _update(mut self, plane: PixelPlane, stroke: PixelChannel, adding: Bool, full: Bool) raises -> Int:
        ref channel = plane.mask.channel
        ref original = channel._data.value()[]
        var painting = plane.painting_mask()
        var written = 0
        if full:
            # Initialize the implicit background, then visit sparse entries.
            # A full rebuild never walks the page-sized grid of absent tiles.
            self.pixels.resize(4*self.width*self.height,fill=0)
            var alpha = UInt8(0) if channel.base else UInt8(_OPACITY)
            _background(self.pixels,alpha)
            for key in original._tiles.keys():
                _ = self._tile(key,original,channel.base,stroke,painting,adding,True)
            if painting:
                for key in stroke._tiles.keys():
                    if key not in original._tiles:
                        _ = self._tile(key,original,channel.base,stroke,True,adding)
            return self.width*self.height
        for key in plane._dirty.keys():
            written += self._tile(key,original,channel.base,stroke,painting,adding)
        return written

    def _refresh(mut self, mut plane: PixelPlane, left: Int, top: Int, right: Int, bottom: Int) raises -> Int:
        """Return the area refreshed, including live, canceled and undone marks."""
        if (not plane.mask.present() or not 0 <= left < right <= plane.width
                or not 0 <= top < bottom <= plane.height):
            raise Error("Invalid selection preview")
        var full = (not plane.tracks_updates() or left != self.left or top != self.top
                    or right-left != self.span_x or bottom-top != self.span_y)
        if not full and not plane.needs_repaint():
            return 0
        self.left = left
        self.top = top
        self.span_x = right-left
        self.span_y = bottom-top
        self.width = min(MAX_PREVIEW_SIDE,self.span_x)
        self.height = min(MAX_PREVIEW_SIDE,self.span_y)
        var written: Int
        if plane._ink:
            ref ink = plane._ink.value()
            if ink._live:
                written = self._update(plane,ink._live.value(),ink.reveal,full)
            else:
                written = self._update(plane,ink.sealed._data.value()[],ink.reveal,full)
        else:
            written = self._update(plane,plane.mask.channel._data.value()[],False,full)
        plane.presented()
        return written
