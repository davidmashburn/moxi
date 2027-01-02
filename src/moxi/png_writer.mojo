"""Bounded, metadata-free PNG projection of committed, straight sRGB pixels.

A call contributes at most 8192 unfiltered bytes, independent of row size.
Each IDAT holds a byte-aligned section of one zlib stream. Try fixed Huffman
runs at distance four (flat RGBA and empty space) or one scanline (vertical
repetition), falling back to a stored block for noisy regions. For wide
images beyond the deflate window, try PNG Up (PNG Third Edition §9.2).
RFC 1950 and RFC 1951 sections 3.2.4 through 3.2.6.
"""
from std.memory import bitcast
from .pixel_tiles import PixelPlane, TileBounds, MAX_SIDE
from .png_chunks import IHDR, IDAT, IEND, SRGB, crc_table

comptime _BLOCK = 8192
comptime _ADLER = 65521
comptime _CHANNELS = 4
comptime _WINDOW = 32768
comptime _WIDE_LIMIT = 32768  # Up to 128 KiB of previous RGBA samples.
comptime _NONE = UInt8(0)
comptime _UP = UInt8(2)
comptime _PIXEL_CODE = 24  # Reversed distance code 3.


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

    # At most the preceding scanline, including its filter byte. The
    # cursor points to the next write, even across stored block boundaries.
    var prior: List[UInt8]
    var cursor: Int
    var filled: Int
    var line_code: Int
    var line_bits: Int

    def __init__(out self, area: TileBounds):
        var distance = (area.right-area.x)*_CHANNELS+1
        if distance > _WINDOW or area.bottom-area.y == 1:
            distance = 0
        self.prior = List[UInt8](length=distance,fill=0)
        self.cursor = 0
        self.filled = 0
        # Two distance codes per extra-bit width. Pack the reversed
        # five-bit Huffman symbol first, then the low bits in wire order.
        var value = max(0,distance-1)
        var offset = value
        var extra = 0
        while value >= 4:
            value >>= 1
            extra += 1
        self.line_code = _reverse(2*extra+value,5) | ((offset & ((1 << extra)-1)) << 5)
        self.line_bits = 5+extra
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

    def _match(mut self, length: Int, distance_code: Int, distance_bits: Int):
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
        self._put(distance_code,distance_bits)

    def _copy(mut self, raw: List[UInt8], start: Int, dest: Int, count: Int):
        assert start >= 0 and dest >= 0 and count >= 0
        assert start+count <= len(raw) and dest+count <= len(self.prior)
        # Both spans are contiguous. Only use a vector for a full 16 bytes.
        var bulk = count & ~15
        for i in range(0,bulk,16):
            var bytes = raw.unsafe_ptr().unsafe_load[width=16](start+i)
            self.prior.unsafe_ptr().unsafe_store[width=16](dest+i,bytes)
        for i in range(bulk,count):
            self.prior[dest+i] = raw[start+i]

    def _remember(mut self, raw: List[UInt8]):
        var stride = len(self.prior)
        if not stride:
            return
        # Copy in contiguous spans, including a wrap inside a long row.
        var count = len(raw)
        if count >= stride:
            self._copy(raw,count-stride,0,stride)
            self.cursor = 0
            self.filled = stride
            return
        var first = min(count,stride-self.cursor)
        self._copy(raw,0,self.cursor,first)
        self._copy(raw,first,0,count-first)
        self.cursor += count
        if self.cursor >= stride:
            self.cursor -= stride
        self.filled = min(stride,self.filled+count)

    def _line_end(self, raw: List[UInt8], start: Int) -> Int:
        var stride = len(self.prior)
        var end = min(start+258,len(raw))
        var j = start
        while j < min(stride,end):
            var pos = self.cursor+j
            if raw[j] != self.prior[pos-stride if pos >= stride else pos]:
                return j
            j += 1
        # For narrow rows a single match can cover several scanlines.
        while j < end and raw[j] == raw[j-stride]:
            j += 1
        return j

    def encode(mut self, raw: List[UInt8], last: Bool) -> Bool:
        # Avoid looking up a previous pixel for every byte of noise. A
        # missed short match only affects size, never the decoded samples.
        if len(self.prior):
            for i in range(len(self.prior)-self.filled,len(raw)-7,128):
                if self._line_end(raw,i)-i >= 8:
                    return self._encode[True](raw,last)
        return self._encode[False](raw,last)

    def _encode[lines: Bool](mut self, raw: List[UInt8], last: Bool) -> Bool:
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
                    self._match(j-i,_PIXEL_CODE,5)
                    i = j
                    continue
            if lines and i >= len(self.prior)-self.filled:
                var stop = self._line_end(raw,i)
                if stop-i >= 8:
                    self._match(stop-i,self.line_code,self.line_bits)
                    i = stop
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


trait PngRows:
    """Fill the requested prefix with straight RGBA8 in scanline order."""
    comptime Source: Movable & Deinitable
    comptime preserve_hidden_rgb: Bool

    def gather(mut self, source: Self.Source, x: Int, y: Int, n: Int,
               mut row: List[UInt32]) raises:
        ...


@fieldwise_init
struct _Projection(PngRows):
    comptime Source = PixelPlane
    comptime preserve_hidden_rgb = False

    def gather(mut self, source: PixelPlane, x: Int, y: Int, n: Int,
               mut row: List[UInt32]) raises:
        source.committed_span(x,y,n,row)
        source.mask.project_span(x,y,n,row)
        source.effects.project_span(n,row)


@fieldwise_init
struct EditableRows(PngRows):
    """Unmodified source samples for editable documents, including hidden RGB."""
    comptime Source = PixelPlane
    comptime preserve_hidden_rgb = True

    def gather(mut self, source: PixelPlane, x: Int, y: Int, n: Int,
               mut row: List[UInt32]) raises:
        source.committed_span(x,y,n,row)


def _above(pixel: UInt32, prior: UInt32) -> UInt32:
    # Byte subtraction wraps modulo 256, independent of channel order.
    return bitcast[DType.uint32,1](bitcast[DType.uint8,4](pixel)-bitcast[DType.uint8,4](prior))


struct PngWriter(Movable):
    """Drain output after each advance. Keep the source unchanged throughout.

    The half-open crop is in source coordinates. The public projection via
    advance removes transparent RGB. EditableRows explicitly retains it.
    """
    var output: List[UInt8]
    var _area: TileBounds
    var _x: Int
    var _y: Int
    var _filter: UInt8
    var _above_row: List[UInt32]
    var _raw: List[UInt8]
    var _row: List[UInt32]
    var _fixed: _Fixed
    var _crc: List[UInt32]
    var _a: Int
    var _b: Int

    def __init__(out self, plane: PixelPlane, area: TileBounds) raises:
        if not (0 <= area.x < area.right <= plane.width and 0 <= area.y < area.bottom <= plane.height):
            raise Error("Invalid PNG area")
        self = Self(area)

    def __init__(out self, area: TileBounds) raises:
        if not (0 <= area.x < area.right <= MAX_SIDE and 0 <= area.y < area.bottom <= MAX_SIDE):
            raise Error("Invalid PNG source dimensions")
        self.output = List[UInt8](capacity=_BLOCK+128)
        self._area = area
        self._x = area.x
        self._y = area.y
        self._filter = _NONE
        var width = area.right-area.x
        var wide = width*_CHANNELS+1 > _WINDOW and width <= _WIDE_LIMIT and area.bottom-area.y > 1
        self._above_row = List[UInt32](length=width if wide else 0,fill=0)
        self._raw = List[UInt8](capacity=_BLOCK)
        self._row = List[UInt32](length=_BLOCK//4,fill=0)
        self._fixed = _Fixed(area)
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

    def _choose_filter(self, n: Int) -> UInt8:
        # Commit to one filter for the row using only this block's
        # prefix. Prefer raw pixels on ties, especially on solid rows
        # immediately after a row of noise.
        if self._y == self._area.y:
            return _NONE
        var count = min(n,128)
        var gain = 0
        var previous = _above(self._row[0],self._above_row[0])
        for i in range(1,count):
            var delta = _above(self._row[i],self._above_row[i])
            gain += Int(delta == previous)-Int(self._row[i] == self._row[i-1])
            previous = delta
        return _UP if gain > count//16 else _NONE

    def _gather[R: PngRows](mut self, mut rows: R, source: R.Source) raises:
        self._raw.clear()
        while self._y < self._area.bottom and len(self._raw)+5 <= _BLOCK:
            var offset = self._x-self._area.x
            var space = _BLOCK-len(self._raw)-Int(offset == 0)
            var n = min(self._area.right-self._x,space//_CHANNELS)
            rows.gather(source,self._x,self._y,n,self._row)
            if len(self._above_row):
                if not R.preserve_hidden_rgb:
                    for i in range(n):
                        if not (self._row[i] & 255):
                            self._row[i] = 0
                if offset == 0:
                    self._filter = self._choose_filter(n)
                    self._raw.append(self._filter)
                if self._filter == _UP:
                    for i in range(n):
                        var pixel = self._row[i]
                        self._row[i] = _above(pixel,self._above_row[offset+i])
                        self._above_row[offset+i] = pixel
                else:
                    for i in range(n):
                        self._above_row[offset+i] = self._row[i]
                for i in range(n):
                    _word(self._raw,Int(self._row[i]))
            else:
                if offset == 0:
                    self._raw.append(_NONE)
                for i in range(n):
                    var pixel = self._row[i]
                    _word(self._raw,Int(pixel) if R.preserve_hidden_rgb or pixel & 255 else 0)
            self._x += n
            if self._x == self._area.right:
                self._x = self._area.x
                self._y += 1
        # Adler-32 counts the first byte of each group eight times in
        # b, the second seven times, and so on. Every earlier group
        # contributes its whole sum eight more times. Accumulate those
        # contributions per lane, then widen before adding lanes.
        # At most 1,024 groups. Even the first lane stays below 2^31.
        comptime assert _BLOCK <= 8192
        var n = len(self._raw)
        var bulk = n & ~7
        var weights = SIMD[DType.uint32,8](8,7,6,5,4,3,2,1)
        var sums = SIMD[DType.uint32,8](0)
        var weighted = SIMD[DType.uint32,8](0)
        for i in range(0,bulk,8):
            var bytes = self._raw.unsafe_ptr().unsafe_load[width=8](i).cast[DType.uint32]()
            weighted += sums*8+bytes*weights
            sums += bytes
        var a = self._a+Int(sums.reduce_add())
        var b = self._b+bulk*self._a+Int(weighted.cast[DType.uint64]().reduce_add())
        for i in range(bulk,n):
            a += Int(self._raw[i])
            b += a
        self._a = a % _ADLER
        self._b = b % _ADLER

    def advance(mut self, plane: PixelPlane) raises -> Bool:
        var rows = _Projection()
        return self.advance_rows(rows,plane)

    def advance_rows[R: PngRows](mut self, mut rows: R, source: R.Source) raises -> Bool:
        self.output.clear()
        if self._y == self._area.bottom:
            return True
        var first = self._y == self._area.y and self._x == self._area.x
        if first:
            self._header()
        self._gather(rows,source)
        var last = self._y == self._area.bottom
        var start = len(self.output)
        _word(self.output,0)
        _word(self.output,IDAT)
        if first:
            self.output.append(0x78)
            self.output.append(0x01)
        var compressed = self._fixed.encode(self._raw,last)
        if not last:
            self._fixed._remember(self._raw)
        if compressed:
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
