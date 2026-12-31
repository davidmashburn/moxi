"""Bounded forward-only input for portable raster decoders."""

comptime MAX_IMAGE_BYTES = 64*1024*1024
comptime MAX_IMAGE_SIDE = 32768


trait ImageSource(Movable, Deinitable):
    """Positive short reads are allowed. A zero result indicates EOF."""
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        ...


struct ImageStream[R: ImageSource](Movable):
    var _source: Self.R
    var _buffer: List[UInt8]
    var _index: Int
    var _available: Int
    var _received: Int

    def __init__(out self, var source: Self.R):
        self._source = source^
        self._buffer = List[UInt8](length=16384,fill=0)
        self._index = 0
        self._available = 0
        self._received = 0

    def _refill(mut self) raises -> Bool:
        # Allow a one-byte probe to distinguish EOF at the cap from overflow.
        var capacity = min(len(self._buffer),MAX_IMAGE_BYTES-self._received+1)
        var n = self._source.read(Span[UInt8, MutAnyOrigin](
            unsafe_ptr=self._buffer.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](),length=capacity))
        if n < 0 or n > capacity or n > MAX_IMAGE_BYTES-self._received:
            raise Error("Invalid image read or file too large")
        self._index = 0
        self._available = n
        self._received += n
        return n != 0

    def position(self) -> Int:
        """Number of bytes consumed, excluding any buffered lookahead."""
        return self._received-self._available+self._index

    def at_end(mut self) raises -> Bool:
        return self._index == self._available and not self._refill()

    @always_inline
    def peek(mut self) raises -> UInt8:
        if self._index == self._available and not self._refill():
            raise Error("Truncated image")
        return self._buffer[self._index]

    @always_inline
    def byte(mut self) raises -> UInt8:
        var b = self.peek()
        self._index += 1
        return b

    def word(mut self) raises -> Int:
        var hi = Int(self.byte())
        return hi*256+Int(self.byte())
