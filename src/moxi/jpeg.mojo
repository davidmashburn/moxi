"""Bounded baseline JPEG decoding into opaque sRGB pixel tiles.

ITU-T T.81 Annexes A, E and F. Use the JFIF YCbCr matrix, nearest
chroma samples and a separable integer inverse transform. Only one
minimum coded unit is buffered. Reorient while writing the final tiles.
"""
from std.sys import size_of
from .image_stream import ImageSource, ImageStream
from .jpeg_header import Frame, Codes, marker
from .pixel_tiles import PixelPlane, TILE_SIDE

comptime _RESTART = 0xD0
comptime _END = 0xD9
comptime _EOB = 0
comptime _ZEROS = 240
comptime _BLOCK = 64


struct _Entropy[R: ImageSource](Movable):
    var input: ImageStream[Self.R]
    var _bits: Int
    var _left: Int

    def __init__(out self, var input: ImageStream[Self.R]):
        self.input = input^
        self._bits = 0
        self._left = 0

    @always_inline
    def read(mut self, count: Int) raises -> Int:
        while self._left < count:
            var b = Int(self.input.byte())
            if b == 255 and self.input.byte():
                raise Error("Premature JPEG marker")
            self._bits = self._bits*256+b
            self._left += 8
        self._left -= count
        var value = self._bits >> self._left
        self._bits &= (1 << self._left)-1
        return value

    def symbol(mut self, table: Codes) raises -> Int:
        # Don't prefetch through a marker. Stuffed FF bytes and the last
        # few bits before a restart or EOI use the ordinary bit reader.
        if self._left < 8 and self.input.peek() != 255:
            self._bits = self._bits*256+Int(self.input.byte())
            self._left += 8
        var code = 0
        var length = 0
        if self._left >= 8:
            code = self._bits >> (self._left-8)
            var entry = Int(table.prefix[code])
            if entry:
                self._left -= entry >> 8
                self._bits &= (1 << self._left)-1
                return entry & 255
            length = 8
            self._left -= length
            self._bits &= (1 << self._left)-1
        for i in range(length,16):
            code = code*2+self.read(1)
            if code < table.limit[i]:
                return Int(table.symbols[code+table.bias[i]])
        raise Error("Unknown JPEG Huffman code")

    def signed(mut self, n: Int) raises -> Int:
        if not n:
            return 0
        var magnitude = self.read(n)
        return magnitude if magnitude >= 1 << (n-1) else magnitude+1-(1 << n)

    def boundary(mut self, expected: Int) raises:
        if (self._left >= 8 or self._bits != (1 << self._left)-1
                or marker(self.input) != expected):
            raise Error("Invalid JPEG padding or restart sequence")
        self._bits = 0
        self._left = 0


def _order() -> List[Int]:
    return [
        0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,
        12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,
        35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,
        58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63]


def _clip(value: Int) -> Int:
    return min(255,max(0,value))


# Symmetry of the eight-point inverse cosine transform. Even frequencies
# contribute equally to x and 7-x, odd frequencies with opposite signs.
# Each weight is round(2^14 * C(u)/2 * cos((2*x+1)*u*pi/16)).
@always_inline
def _line(src: List[Int], base: Int, mut dest: List[Int], at: Int):
    var a = (src[base]+src[base+4])*5793
    var b = (src[base]-src[base+4])*5793
    var c = src[base+2]*7568+src[base+6]*3135
    var d = src[base+2]*3135-src[base+6]*7568
    var p = src[base+1]
    var q = src[base+3]
    var r = src[base+5]
    var s = src[base+7]
    var odd0 = 8035*p+6811*q+4551*r+1598*s
    var odd1 = 6811*p-1598*q-8035*r-4551*s
    var odd2 = 4551*p-8035*q+1598*r+6811*s
    var odd3 = 1598*p-4551*q+6811*r-8035*s
    # Transpose between passes, then transpose back into display order.
    dest[at] = a+c+odd0
    dest[at+56] = a+c-odd0
    dest[at+8] = b+d+odd1
    dest[at+48] = b+d-odd1
    dest[at+16] = b-d+odd2
    dest[at+40] = b-d-odd2
    dest[at+24] = a-c+odd3
    dest[at+32] = a-c-odd3


def _inverse(coef: List[Int], mut work: List[Int], mut output: List[Int], start: Int):
    # Dequantized values are bounded by 1024*255. Even summing 64
    # products of two basis weights and a coefficient fits signed Int64.
    comptime assert size_of[Int]() >= 8
    for v in range(8):
        _line(coef,8*v,work,v)
    for x in range(8):
        _line(work,8*x,output,start+x)
    for i in range(start,start+_BLOCK):
        output[i] = _clip(128+((output[i]+(1 << 27)) >> 28))


struct _Unit(Movable):
    var order: List[Int]
    var coef: List[Int]
    var work: List[Int]
    var blocks: List[Int]
    var previous: List[Int]
    var row: List[UInt32]

    def __init__(out self):
        self.order = _order()
        self.coef = List[Int](length=_BLOCK,fill=0)
        self.work = List[Int](length=_BLOCK,fill=0)
        self.blocks = List[Int](length=6*_BLOCK,fill=0)
        self.previous = List[Int](length=3,fill=0)
        self.row = List[UInt32](length=16,fill=0)

    def block[R: ImageSource](mut self, mut bits: _Entropy[R], frame: Frame, c: Int, start: Int) raises:
        var size = bits.symbol(frame.tables[frame.dc[c]])
        var dc = self.previous[c]+bits.signed(size)
        if not -1024 <= dc <= 1023:
            raise Error("JPEG DC coefficient out of range")
        self.previous[c] = dc
        var q = frame.quant[c]
        self.coef[0] = dc*frame.scales[q]
        for i in range(1,_BLOCK):
            self.coef[i] = 0
        var pos = 1
        while pos < _BLOCK:
            var symbol = bits.symbol(frame.tables[frame.ac[c]])
            if symbol == _EOB:
                break
            if symbol == _ZEROS:
                pos += 16
                if pos > _BLOCK:
                    raise Error("Excess JPEG zero run")
                continue
            pos += symbol >> 4
            if pos >= _BLOCK:
                raise Error("JPEG coefficient outside block")
            self.coef[self.order[pos]] = bits.signed(symbol & 15)*frame.scales[q+pos]
            pos += 1
        if pos == 1:
            var constant = _clip(128+((self.coef[0]+4) >> 3))
            for i in range(start,start+_BLOCK):
                self.blocks[i] = constant
        else:
            _inverse(self.coef,self.work,self.blocks,start)

    def color(self, frame: Frame, x: Int, y: Int) -> UInt32:
        var block = (y//8)*frame.horizontal+x//8
        var luma = self.blocks[block*_BLOCK+8*(y%8)+x%8]
        if frame.components == 1:
            return UInt32(luma)*0x01010100 | 255
        var at = frame.horizontal*frame.vertical*_BLOCK+8*(y//frame.vertical)+x//frame.horizontal
        var cb = self.blocks[at]-128
        var cr = self.blocks[at+_BLOCK]-128
        var r = _clip(luma+((91881*cr+32768) >> 16))
        var g = _clip(luma+((-22554*cb-46802*cr+32768) >> 16))
        var b = _clip(luma+((116130*cb+32768) >> 16))
        return (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | 255

    def write(mut self, mut plane: PixelPlane, frame: Frame, x: Int, y: Int) raises:
        # Exif 5..8 transpose the axes. Walk the output in increasing x
        # even for a reversed or transposed block, splitting at tile seams.
        var w = min(8*frame.horizontal,frame.width-x)
        var h = min(8*frame.vertical,frame.height-y)
        var o = frame.orientation
        var transpose = o >= 5
        var flip_x = o == 2 or o == 3 or o == 6 or o == 7
        var flip_y = o == 3 or o == 4 or o == 7 or o == 8
        var width = h if transpose else w
        var height = w if transpose else h
        var left = y if transpose else x
        var top = x if transpose else y
        if flip_x:
            left = plane.width-left-width
        if flip_y:
            top = plane.height-top-height
        for j in range(height):
            var v = height-1-j if flip_y else j
            var start = 0
            while start < width:
                var count = min(width-start,TILE_SIDE-(left+start)%TILE_SIDE)
                for i in range(count):
                    var u = width-1-start-i if flip_x else start+i
                    self.row[i] = self.color(frame,v,u) if transpose else self.color(frame,u,v)
                plane.put_run(left+start,top+j,self.row,count)
                start += count


def decode_jpeg[R: ImageSource](var input: ImageStream[R], budget: Int) raises -> PixelPlane:
    var frame = Frame()
    frame.header(input,budget)
    var transpose = frame.orientation >= 5
    var plane = PixelPlane(frame.height if transpose else frame.width,
                           frame.width if transpose else frame.height,budget)
    var bits = _Entropy[R](input^)
    var unit = _Unit()
    var countdown = frame.interval
    var restart = 0
    plane.begin()
    for y in range(0,frame.height,8*frame.vertical):
        for x in range(0,frame.width,8*frame.horizontal):
            if frame.interval:
                if not countdown:
                    bits.boundary(_RESTART+restart)
                    restart = (restart+1)%8
                    for c in range(frame.components):
                        unit.previous[c] = 0
                    countdown = frame.interval
                countdown -= 1
            var start = 0
            for c in range(frame.components):
                var count = frame.horizontal*frame.vertical if not c else 1
                for _ in range(count):
                    unit.block(bits,frame,c,start)
                    start += _BLOCK
            unit.write(plane,frame,x,y)
    bits.boundary(_END)
    if not bits.input.at_end():
        raise Error("Data after JPEG end marker")
    plane.install_initial()
    return plane^
