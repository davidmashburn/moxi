"""Stored ZIP members on a forward-only stream, per PKWARE APPNOTE §4.

Measure chunks of one member, begin it, replay the same data and end it.
Drain output after begin(), write() and finish(). Only publish after a
successful finish(). Discard the writer and staged file on any error.
"""
from .image_stream import MAX_IMAGE_BYTES
from .png_chunks import crc_table
from .zip_reader import _check_path, _CENTRAL, _END, _LOCAL, _MAX_ENTRIES, _STORED, _UTF8

comptime _VERSION = 20
comptime _EPOCH = 0x00210000  # 1980-01-01 00:00, DOS date and time
comptime _MEASURE = 0
comptime _REPLAY = 1
comptime _FINISHED = 2
comptime _FAILED = 3
comptime _TRAILER = 22
comptime ZIP_CHUNK = 65536


def _little(mut dest: List[UInt8], value: Int, count: Int):
    for i in range(count):
        dest.append(UInt8((value >> (8*i)) & 255))


struct ZipWriter(Movable):
    var output: List[UInt8]
    var _central: List[UInt8]
    var _names: List[String]
    var _table: List[UInt32]
    var _size: Int
    var _state: Int
    var _count: Int
    var _crc: UInt32
    var _remaining: Int
    var _expected: UInt32

    def __init__(out self):
        self.output = List[UInt8]()
        self._central = List[UInt8]()
        self._names = List[String]()
        self._table = crc_table()
        self._size = 0
        self._state = _MEASURE
        self._count = 0
        self._crc = 0xFFFFFFFF
        self._remaining = 0
        self._expected = 0

    def _require(mut self, state: Int) raises:
        var valid = self._state == state
        self._state = _FAILED
        if not valid:
            raise Error("Invalid ZIP writer state")

    def _update(mut self, data: Span[UInt8, _]):
        var crc = self._crc
        for b in data:
            crc = (crc >> 8) ^ self._table[Int((crc ^ UInt32(b)) & 255)]
        self._crc = crc

    def measure(mut self, data: Span[UInt8, _]) raises:
        self._require(_MEASURE)
        if len(data) > MAX_IMAGE_BYTES-self._size-self._count:
            raise Error("ZIP member too large")
        self._count += len(data)
        self._update(data)
        self._state = _MEASURE

    def begin(mut self, name: String) raises:
        self._require(_MEASURE)
        _check_path(name.as_bytes(),_UTF8)
        if name.as_bytes()[name.byte_length()-1] == 47:
            raise Error("Expected ZIP file name")
        if len(self._names) == _MAX_ENTRIES:
            raise Error("Too many ZIP members")
        for seen in self._names:
            if seen == name:
                raise Error("Repeated ZIP name")
        var n = name.byte_length()
        var next = self._size+30+n+self._count
        if next+len(self._central)+46+n+_TRAILER > MAX_IMAGE_BYTES:
            raise Error("ZIP archive too large")
        self._names.append(name.copy())
        self._remaining = self._count
        self._expected = ~self._crc
        self._crc = 0xFFFFFFFF
        self._count = 0
        self.output.clear()
        _little(self.output,_LOCAL,4)
        _little(self.output,_VERSION,2)
        _little(self.output,_UTF8,2)
        _little(self.output,_STORED,2)
        _little(self.output,_EPOCH,4)
        _little(self.output,Int(self._expected),4)
        _little(self.output,self._remaining,4)
        _little(self.output,self._remaining,4)
        _little(self.output,n,2)
        _little(self.output,0,2)
        _little(self._central,_CENTRAL,4)
        _little(self._central,_VERSION,2)
        for i in range(4,len(self.output)):
            self._central.append(self.output[i])
        _little(self._central,0,10)  # comment, disk and file attributes
        _little(self._central,self._size,4)
        for b in name.as_bytes():
            self.output.append(b)
            self._central.append(b)
        self._size = next
        self._state = _REPLAY

    def write(mut self, data: Span[UInt8, _]) raises:
        self._require(_REPLAY)
        if len(data) > min(ZIP_CHUNK,self._remaining):
            raise Error("ZIP replay length or chunk limit")
        self._remaining -= len(data)
        self._update(data)
        self.output.clear()
        for b in data:
            self.output.append(b)
        self._state = _REPLAY

    def end(mut self) raises:
        self._require(_REPLAY)
        if self._remaining or ~self._crc != self._expected:
            raise Error("ZIP source changed during replay")
        self._crc = 0xFFFFFFFF
        self._state = _MEASURE

    def finish(mut self) raises:
        self._require(_MEASURE)
        if self._count or not len(self._names):
            raise Error("Empty or unfinished ZIP archive")
        var n = len(self._names)
        var size = len(self._central)
        self.output = self._central^
        self._central = List[UInt8]()
        _little(self.output,_END,4)
        _little(self.output,0,4)
        _little(self.output,n,2)
        _little(self.output,n,2)
        _little(self.output,size,4)
        _little(self.output,self._size,4)
        _little(self.output,0,2)
        self._state = _FINISHED
