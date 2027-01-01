"""Find the half-open bounds of nonzero samples in a sparse pixel channel."""
from std.bit import count_leading_zeros, count_trailing_zeros
from .pixel_channel import ChannelRef, PixelChannel, _MaskTile, SIDE, STRIDE, low_bits


def _gap(data: PixelChannel, count: Int, span: Int, stride: Int,
         across: Int, reverse: Bool) -> Int:
    # Count fully stored bands from one edge. The first absent tile
    # supplies nonzero coverage everywhere inside it on a full base.
    # Each lookup before that gap consumes a different stored tile.
    for i in range(count):
        var key = (count-1-i if reverse else i)*stride
        for j in range(span):
            if key+j*across not in data._tiles:
                return i
    return count


@fieldwise_init
struct ChannelBounds(ImplicitlyCopyable, Equatable):
    var left: Int
    var top: Int
    var right: Int
    var bottom: Int

    def active(self) -> Bool:
        return self.left < self.right and self.top < self.bottom

    def _include(mut self, tile: _MaskTile, base: Bool,
                 x: Int, y: Int, w: Int, h: Int):
        if self.left <= x and self.top <= y and self.right >= x+w and self.bottom >= y+h:
            return
        var zero = UInt8(255 if base else 0)
        var flip = ~UInt64(0) if base else UInt64(0)
        var valid = low_bits(w)
        var columns = UInt64(0)
        for row in range(h):
            var bits = UInt64(0)
            if len(tile.samples):
                for col in range(w):
                    if tile.samples[row*SIDE+col] != zero:
                        bits |= UInt64(1) << UInt64(col)
            else:
                bits = (tile.bits[row] ^ flip) & valid
            if bits:
                self.top = min(self.top,y+row)
                self.bottom = max(self.bottom,y+row+1)
                columns |= bits
        if columns:
            self.left = min(self.left,x+Int(count_trailing_zeros(columns)))
            self.right = max(self.right,x+SIDE-Int(count_leading_zeros(columns)))


def channel_bounds(channel: ChannelRef) -> ChannelBounds:
    """Measure the frozen channel once, before translating or feathering it."""
    if not channel.active():
        return ChannelBounds(0,0,0,0)
    ref data = channel._data.value()[]
    var w = data.width
    var h = data.height
    var box = ChannelBounds(w,h,0,0)
    if channel.base:
        var cols = (w+SIDE-1)//SIDE
        var rows = (h+SIDE-1)//SIDE
        box.left = _gap(data,cols,rows,1,STRIDE,False)*SIDE
        box.right = min(w,(cols-_gap(data,cols,rows,1,STRIDE,True))*SIDE)
        box.top = _gap(data,rows,cols,STRIDE,1,False)*SIDE
        box.bottom = min(h,(rows-_gap(data,rows,cols,STRIDE,1,True))*SIDE)
    for key in data._tiles.keys():
        if not box.left and not box.top and box.right == w and box.bottom == h:
            break
        var x = key%STRIDE*SIDE
        var y = key//STRIDE*SIDE
        var shared = data._tiles.get(key)
        box._include(shared.value()[],channel.base,x,y,min(SIDE,w-x),min(SIDE,h-y))
    return box if box.active() else ChannelBounds(0,0,0,0)
