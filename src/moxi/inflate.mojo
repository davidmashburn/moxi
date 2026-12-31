"""Bounded, pull-based zlib and raw DEFLATE decompression for portable image readers.

RFC 1950 and RFC 1951. The owner supplies a byte-limited source, requests
exactly the expected number of bytes, then calls finish before publication.
No dictionary, concatenated streams or output-sized scratch buffer.
"""

comptime _WINDOW = 32768
comptime _MASK = _WINDOW-1
comptime _MAX_BITS = 15
comptime _QUICK = 9
comptime _SIZE = 1 << _QUICK
comptime _ADLER = 65521
comptime _MAX_BLOCKS = 65536
comptime _STORED = 0
comptime _FIXED = 1
comptime _DYNAMIC = 2
comptime _END = 256


trait ZlibSource(Movable, Deinitable):
    """Read one byte or raise at EOF. The owner bounds the compressed input."""
    def byte(mut self) raises -> UInt8:
        ...


struct _Tree(Movable):
    var quick: List[Int]
    var counts: List[Int]
    var symbols: List[Int]

    def __init__(out self):
        self.quick = List[Int](length=_SIZE,fill=0)
        self.counts = List[Int](length=_MAX_BITS+1,fill=0)
        self.symbols = List[Int](length=288,fill=0)

    def build(mut self, widths: List[Int], start: Int, count: Int,
              *, single: Bool = False, empty: Bool = False) raises:
        for i in range(len(self.counts)):
            self.counts[i] = 0
        for i in range(start,start+count):
            self.counts[widths[i]] += 1
        var left = 1
        for n in range(1,_MAX_BITS+1):
            left = 2*left-self.counts[n]
            if left < 0:
                raise Error("Oversubscribed deflate alphabet")
        var used = count-self.counts[0]
        if left and not ((single and used == 1 and self.counts[1] == 1) or (empty and not used)):
            raise Error("Incomplete deflate alphabet")

        # Stable counting sort gives symbols in canonical code order.
        var offsets = List[Int](length=_MAX_BITS+1,fill=0)
        for n in range(2,_MAX_BITS+1):
            offsets[n] = offsets[n-1]+self.counts[n-1]
        for symbol in range(count):
            var n = widths[start+symbol]
            if n:
                self.symbols[offsets[n]] = symbol
                offsets[n] += 1
        for i in range(_SIZE):
            self.quick[i] = 0
        var code = 0
        var slot = 0
        for n in range(1,_QUICK+1):
            code <<= 1
            for _ in range(self.counts[n]):
                # Codes arrive MSB-first in an otherwise LSB-first stream.
                var index = 0
                for bit in range(n):
                    index = 2*index+((code >> bit) & 1)
                var packed = (self.symbols[slot] << 4) | n
                while index < _SIZE:
                    self.quick[index] = packed
                    index += 1 << n
                code += 1
                slot += 1


struct ZlibReader[R: ZlibSource, raw: Bool = False](Movable):
    """Raw members have no header or checksum. The container must verify
    the compressed byte count and supply its own integrity check.
    """
    var source: Self.R
    var _literals: _Tree
    var _distances: _Tree
    var _history: List[UInt8]
    var _window: Int
    var _bits: Int
    var _count: Int
    var _remaining: Int
    var _produced: Int
    var _blocks: Int
    var _final: Bool
    var _coded: Bool
    var _copy: Int
    var _distance: Int
    var _s1: Int
    var _s2: Int

    def __init__(out self, var source: Self.R, expected: Int) raises:
        if expected < 0:
            raise Error("Negative decompression limit")
        var window = _WINDOW
        comptime if not Self.raw:
            var cmf = Int(source.byte())
            var flags = Int(source.byte())
            if ((cmf & 15) != 8 or cmf > 127 or (flags & 32)
                    or (256*cmf+flags)%31):
                raise Error("Invalid zlib header or unsupported dictionary")
            window = 1 << (8+(cmf >> 4))
        self.source = source^
        self._literals = _Tree()
        self._distances = _Tree()
        self._history = List[UInt8](length=_WINDOW,fill=0)
        self._window = window
        self._bits = 0
        self._count = 0
        self._remaining = expected
        self._produced = 0
        self._blocks = 0
        self._final = False
        self._coded = False
        self._copy = 0
        self._distance = 0
        self._s1 = 1
        self._s2 = 0

    def _ensure(mut self, n: Int) raises:
        while self._count < n:
            self._bits |= Int(self.source.byte()) << self._count
            self._count += 8

    def _take(mut self, n: Int) raises -> Int:
        self._ensure(n)
        var value = self._bits & ((1 << n)-1)
        self._bits >>= n
        self._count -= n
        return value

    def _align(mut self) raises:
        _ = self._take(self._count%8)

    @staticmethod
    def _decode(mut bits: Int, mut count: Int, mut source: Self.R, tree: _Tree) raises -> Int:
        # Zlib may prefetch one trailer byte, consumed by finish(). Raw
        # members end at the last code. Try the zero-extended prefix before
        # fetching more, accepting only codes already fully buffered.
        while count < _QUICK:
            comptime if Self.raw:
                var prefix = tree.quick[bits]
                if prefix and (prefix & 15) <= count:
                    count -= prefix & 15
                    bits >>= prefix & 15
                    return prefix >> 4
            bits |= Int(source.byte()) << count
            count += 8
        var entry = tree.quick[bits & (_SIZE-1)]
        if entry:
            count -= entry & 15
            bits >>= entry & 15
            return entry >> 4
        var code = 0
        var offset = 0
        for n in range(1,_MAX_BITS+1):
            if not count:
                bits = Int(source.byte())
                count = 8
            code = 2*code+(bits & 1)
            count -= 1
            bits >>= 1
            if code < tree.counts[n]:
                return tree.symbols[offset+code]
            code -= tree.counts[n]
            offset += tree.counts[n]
        raise Error("Invalid deflate code")

    def _dynamic(mut self) raises:
        var literals = 257+self._take(5)
        var distances = 1+self._take(5)
        var lengths = 4+self._take(4)
        if literals > 286 or distances > 30:
            raise Error("Reserved deflate symbols")
        var order: List[Int] = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]
        var widths = List[Int](length=literals+distances,fill=0)
        for i in range(lengths):
            widths[order[i]] = self._take(3)
        self._literals.build(widths,0,19)
        var i = 0
        while i < len(widths):
            var n = Self._decode(self._bits,self._count,self.source,self._literals)
            var repeat = 1
            if n == 16:
                if not i:
                    raise Error("Missing previous deflate code length")
                n = widths[i-1]
                repeat = 3+self._take(2)
            elif n == 17:
                n = 0
                repeat = 3+self._take(3)
            elif n == 18:
                n = 0
                repeat = 11+self._take(7)
            if repeat > len(widths)-i:
                raise Error("Overlong deflate code length repeat")
            for _ in range(repeat):
                widths[i] = n
                i += 1
        if not widths[_END]:
            raise Error("Missing deflate end code")
        self._literals.build(widths,0,literals,single=True)
        self._distances.build(widths,literals,distances,single=True,empty=True)

    def _block(mut self) raises:
        self._blocks += 1
        if self._blocks > _MAX_BLOCKS:
            raise Error("Too many deflate blocks")
        self._final = self._take(1) != 0
        var kind = self._take(2)
        self._coded = kind != _STORED
        if kind == _STORED:
            self._align()
            self._copy = self._take(16)
            self._distance = 0
            if self._take(16) != 65535-self._copy:
                raise Error("Invalid deflate stored block length")
        elif kind == _FIXED:
            var widths = List[Int](length=288+32,fill=5)
            for i in range(288):
                widths[i] = 8 if i < 144 or i >= 280 else 9 if i < 256 else 7
            self._literals.build(widths,0,288)
            self._distances.build(widths,288,32)
        elif kind == _DYNAMIC:
            self._dynamic()
        else:
            raise Error("Reserved deflate block type")

    def _next(mut self) raises -> Int:
        # Return a literal or -1 for end. A nonzero _copy takes precedence
        # over the return value, including a freshly decoded match.
        while not self._copy:
            if not self._coded:
                if self._final:
                    return -1
                self._block()
                continue
            var symbol = Self._decode(self._bits,self._count,self.source,self._literals)
            if symbol < _END:
                return symbol
            if symbol == _END:
                self._coded = False
                continue
            if symbol > 285:
                raise Error("Reserved deflate length")
            if symbol == 285:
                self._copy = 258
            elif symbol < 265:
                self._copy = symbol-254
            else:
                var group = symbol-261
                var extra = group//4
                self._copy = 3+((4+(group & 3)) << extra)+self._take(extra)
            var d = Self._decode(self._bits,self._count,self.source,self._distances)
            if d >= 30:
                raise Error("Reserved deflate distance")
            if d < 4:
                self._distance = d+1
            else:
                var extra = d//2-1
                self._distance = 1+((2+(d & 1)) << extra)+self._take(extra)
            if self._distance > min(self._produced,self._window):
                raise Error("Deflate reference outside window")

        return 0

    @always_inline
    def _value(mut self) raises -> Int:
        if not self._copy:
            var value = self._next()
            if value < 0:
                raise Error("Short zlib output")
            if not self._copy:
                return value
        self._copy -= 1
        if self._distance:
            return Int(self._history[(self._produced-self._distance) & _MASK])
        # Stored blocks are byte-aligned. LEN/NLEN consumed any read-ahead.
        return Int(self.source.byte())

    @always_inline
    def _emit(mut self) raises -> UInt8:
        var value = self._value()
        self._history[self._produced & _MASK] = UInt8(value)
        self._produced += 1
        comptime if not Self.raw:
            self._s1 += value
            self._s2 += self._s1
        return UInt8(value)

    def byte(mut self) raises -> UInt8:
        if not self._remaining:
            raise Error("Zlib output limit")
        self._remaining -= 1
        var value = self._emit()
        comptime if not Self.raw:
            self._s1 %= _ADLER
            self._s2 %= _ADLER
        return value

    def read(mut self, mut row: List[UInt8]) raises:
        """Read exactly one buffer, reducing Adler sums in bounded groups."""
        if len(row) > self._remaining:
            raise Error("Zlib output limit")
        self._remaining -= len(row)
        # 2048 worst-case bytes add < 670 million to s2, safe on 32-bit.
        for start in range(0,len(row),2048):
            for i in range(start,min(len(row),start+2048)):
                row[i] = self._emit()
            comptime if not Self.raw:
                self._s1 %= _ADLER
                self._s2 %= _ADLER

    def expect_size(mut self, size: Int) raises:
        """Narrow the output limit once an inner header declares its size."""
        if size < self._produced or size-self._produced > self._remaining:
            raise Error("Invalid zlib output size")
        self._remaining = size-self._produced

    def finish_and_take(deinit self) raises -> Self.R:
        """Validate the stream and resume reading the enclosing format."""
        self.finish()
        return self.source^

    def finish(mut self) raises:
        if self._remaining or self._next() != -1:
            raise Error("Wrong zlib output size")
        self._align()
        comptime if not Self.raw:
            var sum = 0
            for _ in range(4):
                sum = sum*256+self._take(8)
            if sum != (self._s2 << 16)+self._s1:
                raise Error("Zlib checksum mismatch")
