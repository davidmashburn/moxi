"""Bounded, metadata-free PNG projection of committed, straight sRGB pixels.

A call contributes at most 8192 unfiltered bytes, independent of row size.
Each IDAT holds a byte-aligned section of one zlib stream. Try fixed Huffman
runs at distance four (flat RGBA and empty space), falling back to a stored
block for noisy regions. RFC 1950 and RFC 1951 sections 3.2.4 through 3.2.6.
"""
from .pixel_tiles import PixelPlane, TileBounds
from .png_chunks import IHDR, IDAT, IEND, SRGB, crc_table

comptime _BLOCK = 8192
comptime _ADLER = 65521
comptime _CHANNELS = 4


def _word(mut data: List[UInt8], value: Int):
    comptime for shift in range(4):
        data.append(UInt8((value >> (24-8*shift)) & 255))


def _reverse(var code: Int, count: Int) -> Int:
    var bits = 0
    for _ in range(count):
        bits = 2*bits+(code & 1)
        code >>= 1
    return bits


struct _Fixed(Movable):
    var data: List[UInt8]
    var pending: Int
    var count: Int
    var literal: List[Int]

    def __init__(out self):
        self.data = List[UInt8](capacity=_BLOCK+32)
        self.pending = 0
        self.count = 0
        self.literal = List[Int](capacity=256)
        for i in range(256):
            self.literal.append(_reverse(i+48,8) if i < 144 else _reverse(i+256,9))

    def _put(mut self, bits: Int, n: Int):
        self.pending |= bits << self.count
        self.count += n
        while self.count >= 8:
            self.data.append(UInt8(self.pending & 255))
            self.pending >>= 8
            self.count -= 8

    def _match(mut self, length: Int):
        var symbol = 285
        var extra = 0
        var value = 0
        if length < 258:
            # Four codes per extra-bit width above length ten.
            value = length-3
            while value >= 8:
                extra += 1
                value >>= 1
            symbol = 257+4*extra+value
            value = (length-3) & ((1 << extra)-1)
        if symbol < 280:
            self._put(_reverse(symbol-256,7),7)
        else:
            self._put(_reverse(192+symbol-280,8),8)
        self._put(value,extra)
        self._put(24,5)  # Reversed distance code 3.

    def encode(mut self, raw: List[UInt8], last: Bool) -> Bool:
        self.data.clear()
        self.pending = 0
        self.count = 0
        self._put(2+Int(last),3)
        var i = 0
        while i < len(raw):
            if len(self.data) >= len(raw):
                return False
            if i >= _CHANNELS and raw[i] == raw[i-_CHANNELS]:
                var end = min(i+258,len(raw))
                var j = i+1
                while j < end and raw[j] == raw[j-_CHANNELS]:
                    j += 1
                if j-i >= 3:
                    self._match(j-i)
                    i = j
                    continue
            var v = Int(raw[i])
            self._put(self.literal[v],8 if v < 144 else 9)
            i += 1
        self._put(0,7)  # End of fixed block.
        if not last:
            self._put(0,3)  # Empty stored block realigns the next header.
        self._put(0,(-self.count) & 7)
        if not last:
            _word(self.data,65535)
        return len(self.data) < len(raw)+5


struct PngWriter(Movable):
    """Drain output after each advance. Keep the source unchanged throughout.

    The half-open crop is in plane coordinates. Reset RGB under zero alpha
    so invisible color is not recoverable from the published image.
    """
    var output: List[UInt8]
    var _area: TileBounds
    var _x: Int
    var _y: Int
    var _filter: Bool
    var _raw: List[UInt8]
    var _row: List[UInt32]
    var _fixed: _Fixed
    var _crc: List[UInt32]
    var _a: Int
    var _b: Int

    def __init__(out self, plane: PixelPlane, area: TileBounds) raises:
        if not (0 <= area.x < area.right <= plane.width and 0 <= area.y < area.bottom <= plane.height):
            raise Error("Invalid PNG area")
        self.output = List[UInt8](capacity=_BLOCK+128)
        self._area = area
        self._x = area.x
        self._y = area.y
        self._filter = True
        self._raw = List[UInt8](capacity=_BLOCK)
        self._row = List[UInt32](length=_BLOCK//4,fill=0)
        self._fixed = _Fixed()
        self._crc = crc_table()
        self._a = 1
        self._b = 0

    def _end_chunk(mut self, start: Int):
        var size = len(self.output)-start-8
        comptime for i in range(4):
            self.output[start+i] = UInt8((size >> (24-8*i)) & 255)
        var crc = UInt32(0xFFFFFFFF)
        for i in range(start+4,len(self.output)):
            crc = (crc >> 8) ^ self._crc[Int((crc ^ UInt32(self.output[i])) & 255)]
        _word(self.output,Int(~crc))

    def _header(mut self):
        _word(self.output,0x89504E47)
        _word(self.output,0x0D0A1A0A)
        var start = len(self.output)
        _word(self.output,0)
        _word(self.output,IHDR)
        _word(self.output,self._area.right-self._area.x)
        _word(self.output,self._area.bottom-self._area.y)
        _word(self.output,0x08060000)  # RGBA8, compression and filter methods 0.
        self.output.append(0)
        self._end_chunk(start)
        start = len(self.output)
        _word(self.output,0)
        _word(self.output,SRGB)
        self.output.append(0)
        self._end_chunk(start)

    def _gather(mut self, plane: PixelPlane) raises:
        self._raw.clear()
        while self._y < self._area.bottom and len(self._raw)+5 <= _BLOCK:
            if self._filter:
                self._raw.append(0)
                self._filter = False
            var n = min(self._area.right-self._x,(_BLOCK-len(self._raw))//4)
            plane.committed_span(self._x,self._y,n,self._row)
            plane.mask.project_span(self._x,self._y,n,self._row)
            plane.effects.project_span(n,self._row)
            for i in range(n):
                var pixel = self._row[i]
                _word(self._raw,Int(pixel) if pixel & 255 else 0)
            self._x += n
            if self._x == self._area.right:
                self._x = self._area.x
                self._y += 1
                self._filter = True
        # 64-bit accumulators need only one reduction per block.
        for i in range(len(self._raw)):
            self._a += Int(self._raw[i])
            self._b += self._a
        self._a %= _ADLER
        self._b %= _ADLER

    def advance(mut self, plane: PixelPlane) raises -> Bool:
        self.output.clear()
        if self._y == self._area.bottom:
            return True
        var first = self._y == self._area.y and self._x == self._area.x
        if first:
            self._header()
        self._gather(plane)
        var last = self._y == self._area.bottom
        var start = len(self.output)
        _word(self.output,0)
        _word(self.output,IDAT)
        if first:
            self.output.append(0x78)
            self.output.append(0x01)
        if self._fixed.encode(self._raw,last):
            for byte in self._fixed.data:
                self.output.append(byte)
        else:
            self.output.append(UInt8(last))
            var size = len(self._raw)
            for i in range(2):
                var word = size if i == 0 else 65535-size
                self.output.append(UInt8(word & 255))
                self.output.append(UInt8(word >> 8))
            for byte in self._raw:
                self.output.append(byte)
        if last:
            _word(self.output,(self._b << 16) | self._a)
        self._end_chunk(start)
        if last:
            start = len(self.output)
            _word(self.output,0)
            _word(self.output,IEND)
            self._end_chunk(start)
        return last
