"""Viewport-bounded preview of excluded pixels. Never used to edit the layer."""
from std.collections import List
from .pixel_marquee import PixelMarquee
from .pixel_tiles import MAX_SIDE


comptime MAX_PREVIEW_SIDE = 512
comptime _BLOCK = 8
comptime _OPACITY = 128


def _tint(mut pixels: List[UInt8], offset: Int, alpha: UInt8):
    pixels[offset] = 255
    pixels[offset+1] = 36
    pixels[offset+2] = 68
    pixels[offset+3] = alpha


def _background(mut pixels: List[UInt8], alpha: UInt8):
    # Repeat four identical RGBA pixels per complete vector. The trailing
    # zero to three pixels use the same scalar tint as the frozen preview.
    var block = SIMD[DType.uint8,16](0)
    comptime for i in range(4):
        block[i*4] = 255
        block[i*4+1] = 36
        block[i*4+2] = 68
        block[i*4+3] = alpha
    var at = 0
    while at+16 <= len(pixels):
        pixels.unsafe_ptr().unsafe_store[width=16](at,block)
        at += 16
    while at+4 <= len(pixels):
        _tint(pixels,at,alpha)
        at += 4


struct MaskPreview(Movable):
    """Sample a regular grid of page pixels, retaining at most 1 MiB of RGBA8.

    Draw only after all blocks are ready. Panning, zooming or changing
    the selection can abandon a partial pass without publishing stale rows.
    """
    var pixels: List[UInt8]
    var width: Int
    var height: Int
    var left: Int
    var top: Int
    var span_x: Int
    var span_y: Int
    var _region: PixelMarquee
    var _column: Int
    var _row: Int

    def __init__(out self):
        self.pixels = List[UInt8]()
        self.width = 0
        self.height = 0
        self.left = 0
        self.top = 0
        self.span_x = 0
        self.span_y = 0
        self._region = PixelMarquee.all()
        self._column = 0
        self._row = 0

    def prepare(mut self, region: PixelMarquee, left: Int, top: Int, right: Int, bottom: Int):
        """Use the outward-rounded, nonnegative visible part of the page."""
        if (not 0 <= left < right <= MAX_SIDE or not 0 <= top < bottom <= MAX_SIDE
                or not region.active()):
            self = Self()
            return
        if (left == self.left and top == self.top and self.span_x == right-left
                and self.span_y == bottom-top and self._region == region):
            return
        self._region = region
        self.left = left
        self.top = top
        self.span_x = right-left
        self.span_y = bottom-top
        self.width = min(MAX_PREVIEW_SIDE,self.span_x)
        self.height = min(MAX_PREVIEW_SIDE,self.span_y)
        self._column = 0
        self._row = 0
        var size = 4*self.width*self.height
        if self.pixels.capacity() < size:
            self.pixels = List[UInt8](capacity=size)
        self.pixels.resize(size,fill=0)

    def ready(self) -> Bool:
        return self._row == self.height

    def advance(mut self, blocks: Int) -> Bool:
        for _ in range(blocks):
            if self.ready():
                return True
            var right = min(self.width,self._column+_BLOCK)
            var bottom = min(self.height,self._row+_BLOCK)
            var level = self._region.uniform(
                self.left+self._column*self.span_x//self.width,
                self.top+self._row*self.span_y//self.height,
                self.left+(right*self.span_x+self.width-1)//self.width,
                self.top+(bottom*self.span_y+self.height-1)//self.height)
            for row in range(self._row,bottom):
                var y = self.top+(2*row+1)*self.span_y//(2*self.height)
                for col in range(self._column,right):
                    var x = self.left+(2*col+1)*self.span_x//(2*self.width)
                    var coverage = level if level >= 0 else Int(self._region.coverage(x,y))
                    var offset = 4*(row*self.width+col)
                    _tint(self.pixels,offset,UInt8(((255-coverage)*_OPACITY+127)//255))
            self._column = right
            if right == self.width:
                self._column = 0
                self._row = bottom
        return self.ready()
