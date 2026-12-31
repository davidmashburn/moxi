"""Forward-only ZIP subset for layered images, per PKWARE APPNOTE §4.

Only stored and raw DEFLATE members with known sizes. No encryption, ZIP64,
data descriptors, spanning or extraction to disk. Validate each member as it
is read. Publish nothing until advance() returns False after checking the
directory, end record and EOF. Discard the reader after any error.
"""
from .image_stream import ImageSource, ImageStream, MAX_IMAGE_BYTES
from .inflate import ZlibReader, ZlibSource
from .png_chunks import crc_table

comptime _LOCAL = 0x04034B50
comptime _CENTRAL = 0x02014B50
comptime _END = 0x06054B50
comptime _STORED = 0
comptime _DEFLATE = 8
comptime _UTF8 = 1 << 11
comptime _LEVEL = 6
comptime _ZIP64 = 1
comptime _UNICODE_PATH = 0x7075
comptime _MAX_ENTRIES = 128
comptime _MAX_NAME = 512
comptime _MAX_VERSION = 20


def _check_path(data: Span[UInt8, _], flags: Int) raises:
    var n = len(data)
    # Compare the original UTF-8 names verbatim. Do not normalize or
    # resolve path segments or infer a legacy character encoding.
    if n < 1 or n > _MAX_NAME:
        raise Error("ZIP name length limit")
    var start = 0
    for i in range(n):
        var b = data[i]
        if b < 32 or b == 127 or b == 92 or b == 58 or (b >= 128 and not (flags & _UTF8)):
            raise Error("Invalid ZIP name")
        if b == 47 or i == n-1:
            var stop = i if b == 47 else i+1
            if (start == stop or (data[start] == 46 and
                    (stop-start == 1 or (stop-start == 2 and data[start+1] == 46)))):
                raise Error("Invalid ZIP path component")
            start = i+1


def has_zip_signature(prefix: Span[UInt8, _]) -> Bool:
    """Identify a candidate archive only. A reader still validates the file."""
    if len(prefix) < 4:
        return False
    for i in range(4):
        if Int(prefix[i]) != ((_LOCAL >> (8*i)) & 255):
            return False
    return True


@fieldwise_init
struct _Entry(Movable):
    var name: String
    var start: Int
    var version: Int
    var flags: Int
    var method: Int
    var stamp: Int
    var crc: UInt32
    var packed: Int
    var size: Int
    var matched: Bool

    def agrees(self, other: Self) -> Bool:
        return (self.start == other.start and self.name == other.name
                and self.version == other.version and self.flags == other.flags
                and self.method == other.method and self.stamp == other.stamp
                and self.crc == other.crc and self.packed == other.packed
                and self.size == other.size)


struct _Input[R: ImageSource](ZlibSource):
    var stream: ImageStream[Self.R]
    var left: Int

    def __init__(out self, var source: Self.R):
        self.stream = ImageStream(source^)
        self.left = 0

    def byte(mut self) raises -> UInt8:
        if self.left <= 0:
            raise Error("Truncated ZIP member")
        self.left -= 1
        return self.stream.byte()

    def number(mut self, n: Int) raises -> Int:
        var value = 0
        for i in range(n):
            value |= Int(self.stream.byte()) << (8*i)
        return value

    def skip(mut self, n: Int) raises:
        for _ in range(n):
            _ = self.stream.byte()

    def path(mut self, n: Int, flags: Int) raises -> String:
        if n < 1 or n > _MAX_NAME:
            raise Error("ZIP name length limit")
        var data = List[UInt8](capacity=n)
        for _ in range(n):
            data.append(self.stream.byte())
        _check_path(data[:],flags)
        return String(from_utf8=data[:])

    def header(mut self, central: Bool) raises -> _Entry:
        var offset = self.stream.position()-4
        if central:
            self.skip(2)  # creator
        var version = self.number(2)
        var flags = self.number(2)
        var method = self.number(2)
        var allowed = _UTF8 | (_LEVEL if method == _DEFLATE else 0)
        if (version > _MAX_VERSION or (method != _STORED and method != _DEFLATE)
                or flags & ~allowed):
            raise Error("Unsupported ZIP member")
        var stamp = self.number(4)
        var crc = UInt32(self.number(4))
        var packed = self.number(4)
        var size = self.number(4)
        if (not (0 <= packed <= MAX_IMAGE_BYTES and 0 <= size <= MAX_IMAGE_BYTES)
                or (method == _STORED and packed != size)):
            raise Error("Invalid ZIP sizes")
        var length = self.number(2)
        var extra = self.number(2)
        var comment = 0
        if central:
            comment = self.number(2)
            if self.number(2):
                raise Error("Multi-disk ZIP")
            self.skip(6)  # file attributes have no effect on in-memory data
            offset = self.number(4)
        var name = self.path(length,flags)
        if name.endswith("/") and size:
            raise Error("Nonempty ZIP directory")
        while extra:
            if extra < 4:
                raise Error("Truncated ZIP extension")
            var kind = self.number(2)
            var n = self.number(2)
            if n > extra-4 or kind == _ZIP64 or kind == _UNICODE_PATH:
                raise Error("Unsupported ZIP extension")
            self.skip(n)
            extra -= 4+n
        self.skip(comment)
        return _Entry(name^,offset,version,flags,method,stamp,crc,packed,size,False)

    def directory(mut self, mut entries: List[_Entry], var signature: Int) raises:
        var start = self.stream.position()-4
        for _ in range(len(entries)):
            if signature != _CENTRAL:
                raise Error("Missing ZIP directory")
            var entry = self.header(True)
            var found = False
            # Central records need not follow local order. Bound comparisons
            # by the entry cap and check offsets before comparing strings.
            for i in range(len(entries)):
                if not entries[i].matched and entries[i].agrees(entry):
                    entries[i].matched = True
                    found = True
                    break
            if not found:
                raise Error("ZIP directory disagrees with local header")
            signature = self.number(4)
        var size = self.stream.position()-4-start
        if (signature != _END or self.number(4) or self.number(2) != len(entries)
                or self.number(2) != len(entries) or self.number(4) != size
                or self.number(4) != start):
            raise Error("Invalid ZIP end record")
        var comment = self.number(2)
        self.skip(comment)
        if not self.stream.at_end():
            raise Error("Trailing ZIP data")


comptime _READY = 0
comptime _MEMBER = 1
comptime _DONE = 2
comptime _FAILED = 3


struct ZipReader[R: ImageSource](Movable):
    """At most 64 MiB each of input and total inflated data, 128 names.

    Consume each member with ZipMember, contents or discard before advancing.
    The input buffer moves into the inflater and returns at the exact member
    boundary. Only metadata survives a completed member.
    """
    var _input: Optional[_Input[Self.R]]
    var _decoder: Optional[ZlibReader[_Input[Self.R],True]]
    var _entries: List[_Entry]
    var _state: Int
    var _budget: Int
    var _remaining: Int
    var _crc: UInt32
    var _table: List[UInt32]

    def __init__(out self, var source: Self.R):
        self._input = _Input(source^)
        self._decoder = None
        self._entries = List[_Entry]()
        self._state = _READY
        self._budget = MAX_IMAGE_BYTES
        self._remaining = 0
        self._crc = 0
        self._table = crc_table()

    def advance(mut self) raises -> Bool:
        if self._state == _DONE:
            return False
        if self._state != _READY:
            raise Error("Unfinished ZIP member or invalid archive")
        self._state = _FAILED
        var stream = self._input.take()
        var signature = stream.number(4)
        if signature != _LOCAL:
            stream.directory(self._entries,signature)
            self._state = _DONE
            return False
        if len(self._entries) == _MAX_ENTRIES:
            raise Error("Too many ZIP members")
        var entry = stream.header(False)
        if entry.size > self._budget:
            raise Error("ZIP output limit")
        for i in range(len(self._entries)):
            if self._entries[i].name == entry.name:
                raise Error("Repeated ZIP name")
        self._budget -= entry.size
        self._remaining = entry.size
        self._crc = 0xFFFFFFFF
        stream.left = entry.packed
        if entry.method == _DEFLATE:
            self._decoder = ZlibReader[_Input[Self.R],True](stream^,entry.size)
        else:
            self._input = stream^
        self._entries.append(entry^)
        self._state = _MEMBER
        return True

    def name(self) raises -> String:
        if self._state != _MEMBER:
            raise Error("Missing ZIP member")
        return self._entries[len(self._entries)-1].name

    def stored(self) raises -> Bool:
        if self._state != _MEMBER:
            raise Error("Missing ZIP member")
        return self._entries[len(self._entries)-1].method == _STORED

    def read[origin: MutOrigin](mut self, data: Span[UInt8,origin]) raises -> Int:
        if self._state == _READY and len(self._entries):
            return 0
        if self._state != _MEMBER:
            raise Error("Missing ZIP member")
        self._state = _FAILED
        var n = min(len(data),self._remaining)
        if self._decoder:
            ref decoder = self._decoder.value()
            for i in range(n):
                data[i] = decoder.byte()
        else:
            ref input = self._input.value()
            for i in range(n):
                data[i] = input.byte()
        var crc = self._crc
        for i in range(n):
            crc = (crc >> 8) ^ self._table[Int((crc ^ UInt32(data[i])) & 255)]
        self._crc = crc
        self._remaining -= n
        if not self._remaining:
            if self._decoder:
                self._input = self._decoder.take().finish_and_take()
            if self._input.value().left or ~crc != self._entries[len(self._entries)-1].crc:
                raise Error("Invalid ZIP member length or checksum")
            self._state = _READY
        else:
            self._state = _MEMBER
        return n

    def contents(mut self, limit: Int) raises -> List[UInt8]:
        """Collect a small member such as a manifest under its own cap."""
        if self._state != _MEMBER or self._remaining > limit:
            raise Error("ZIP member size limit")
        var data = List[UInt8](length=self._remaining,fill=0)
        _ = self.read(Span(data))
        return data^

    def discard(mut self) raises:
        """Check integrity even for unreferenced previews."""
        if self._state != _MEMBER:
            raise Error("Missing ZIP member")
        var scratch = List[UInt8](length=8192,fill=0)
        while self._state == _MEMBER:
            _ = self.read(Span(scratch))


struct ZipMember[R: ImageSource, origin: MutOrigin](ImageSource):
    """Borrow the current member for a streaming decoder such as PNG."""
    var reader: Pointer[ZipReader[Self.R],Self.origin]

    def __init__(out self, ref[Self.origin] reader: ZipReader[Self.R]):
        self.reader = Pointer(to=reader)

    def read(mut self, data: Span[UInt8,MutAnyOrigin]) raises -> Int:
        return self.reader[].read(data)
