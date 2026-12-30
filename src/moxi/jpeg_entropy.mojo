"""JPEG Huffman input shared by sequential and progressive scans."""
from .image_stream import ImageSource, ImageStream
from .jpeg_header import Codes, marker


struct Entropy[R: ImageSource](Movable):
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

    def align(mut self) raises:
        if self._left >= 8 or self._bits != (1 << self._left)-1:
            raise Error("Invalid JPEG padding")
        self._bits = 0
        self._left = 0

    def boundary(mut self, expected: Int) raises:
        self.align()
        if marker(self.input) != expected:
            raise Error("Invalid JPEG restart or end marker")
