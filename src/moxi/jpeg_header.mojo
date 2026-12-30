"""JPEG marker and table parsing (ITU-T T.81, Annexes B and C).

Baseline or progressive YCbCr and grayscale. A marker segment holds
at most 65533 bytes. Never allocate image storage from an unchecked size.
"""
from .image_stream import ImageSource, ImageStream, MAX_IMAGE_SIDE
from .srgb_profile import is_srgb_profile
from .pixel_tiles import TILE_BYTES, TILE_SIDE

comptime _SOF = 0xC0
comptime _SOF2 = 0xC2
comptime RESTART = 0xD0
comptime END = 0xD9
comptime _DHT = 0xC4
comptime _SOI = 0xD8
comptime _SOS = 0xDA
comptime _DQT = 0xDB
comptime _DRI = 0xDD
comptime _APP = 0xE0
comptime _EXIF = _APP+1
comptime _PROFILE = _APP+2
comptime _ADOBE = _APP+14
comptime _COM = 0xFE
comptime _MAX_SEGMENTS = 65536
comptime _ORIENTATION = 0x112
comptime _EXIF_IFD = 0x8769
comptime _COLOR_SPACE = 0xA001
comptime AC_BASE = 4
comptime MAX_SCANS = 64


def is_jpeg(prefix: Span[UInt8, _]) -> Bool:
    return len(prefix) >= 2 and prefix[0] == 255 and prefix[1] == _SOI


def marker[R: ImageSource](mut input: ImageStream[R]) raises -> Int:
    if input.byte() != 255:
        raise Error("Missing JPEG marker")
    var kind = Int(input.byte())
    while kind == 255:
        kind = Int(input.byte())
    return kind


def _matches(data: List[UInt8], name: String) -> Bool:
    if len(data) < name.byte_length():
        return False
    var i = 0
    for b in name.as_bytes():
        if data[i] != b:
            return False
        i += 1
    return True


def _short(data: List[UInt8], i: Int, little: Bool = False) -> Int:
    return Int(data[i+Int(little)])*256+Int(data[i+Int(not little)])


def _long(data: List[UInt8], i: Int, little: Bool) -> Int:
    var first = _short(data,i,little)
    var second = _short(data,i+2,little)
    return second*65536+first if little else first*65536+second


def _exif(data: List[UInt8]) raises -> Int:
    # Offsets are relative to the TIFF header inside APP1. Inspect only
    # IFD0 and its Exif subdirectory, never the thumbnail or maker notes.
    comptime base = 6
    if len(data) < base+8 or data[4] or data[5]:
        raise Error("Invalid Exif header")
    var little = data[base] == 0x49
    if ((not little and data[base] != 0x4D) or data[base+1] != data[base]
            or _short(data,base+2,little) != 42):
        raise Error("Invalid Exif byte order")
    var offset = _long(data,base+4,little)
    var orientation = 0
    for directory in range(2):
        var pos = base+offset
        if offset < 8 or pos+2 > len(data):
            raise Error("Invalid Exif directory")
        var count = _short(data,pos,little)
        pos += 2
        if pos+12*count+4 > len(data):
            raise Error("Truncated Exif directory")
        var sub = 0
        var color = False
        for i in range(count):
            var p = pos+i*12
            var tag = _short(data,p,little)
            if not directory and tag == _EXIF_IFD:
                if sub or _short(data,p+2,little) != 4 or _long(data,p+4,little) != 1:
                    raise Error("Invalid Exif pointer")
                sub = _long(data,p+8,little)
                if not sub or sub == offset:
                    raise Error("Invalid Exif subdirectory")
            elif (not directory and tag == _ORIENTATION) or (directory and tag == _COLOR_SPACE):
                if _short(data,p+2,little) != 3 or _long(data,p+4,little) != 1:
                    raise Error("Invalid Exif field")
                var value = _short(data,p+8,little)
                if tag == _ORIENTATION:
                    if orientation or not 1 <= value <= 8:
                        raise Error("Invalid Exif orientation")
                    orientation = value
                elif color or value != 1:
                    raise Error("Unsupported Exif color space")
                else:
                    color = True
        if not sub:
            break
        offset = sub
    return max(1,orientation)


struct Codes(Movable):
    """Canonical MSB-first code ranges. The all-ones code is reserved."""
    var limit: List[Int]
    var bias: List[Int]
    var symbols: List[UInt8]
    var prefix: List[UInt16]
    var uses_eob_runs: Bool

    def __init__(out self):
        self.limit = List[Int](length=16,fill=0)
        self.bias = List[Int](length=16,fill=0)
        self.symbols = List[UInt8]()
        self.prefix = List[UInt16]()
        self.uses_eob_runs = False

    def prepare(mut self):
        # Build only the final definitions at scan time. Each entry holds
        # (length, symbol) or zero for a long or invalid prefix.
        self.prefix = List[UInt16](length=256,fill=0)
        var first = 0
        for i in range(8):
            var shift = 7-i
            for code in range(first,self.limit[i]):
                var symbol = self.symbols[code+self.bias[i]]
                var entry = UInt16((i+1)*256+Int(symbol))
                for p in range(code << shift,(code+1) << shift):
                    self.prefix[p] = entry
            first = self.limit[i]*2

    def build(mut self, data: List[UInt8], start: Int, ac: Bool) raises -> Int:
        if len(data)-start < 16:
            raise Error("Truncated JPEG Huffman table")
        var code = 0
        var total = 0
        for i in range(16):
            var size = Int(data[start+i])
            self.bias[i] = total-code
            code += size
            if code >= 2 << i:
                raise Error("Invalid JPEG Huffman code lengths")
            self.limit[i] = code
            code *= 2
            total += size
        var pos = start+16
        if not 1 <= total <= 256 or pos+total > len(data):
            raise Error("Invalid JPEG Huffman alphabet")
        self.symbols = List[UInt8](capacity=total)
        for i in range(pos,pos+total):
            var b = data[i]
            if (not ac and b > 11) or (ac and (b & 15) > 10):
                raise Error("Unsupported JPEG coefficient size")
            if ac and not (b & 15) and b != 0 and b != 240:
                self.uses_eob_runs = True
            self.symbols.append(b)
        return pos+total


struct Frame(Movable):
    var width: Int
    var height: Int
    var components: Int
    var horizontal: Int
    var vertical: Int
    var orientation: Int
    var interval: Int
    var ids: List[Int]
    var quant: List[Int]
    var dc: List[Int]
    var ac: List[Int]
    var scales: List[Int]
    var tables: List[Codes]
    var progressive: Bool
    var channels: List[Int]
    var first: Int
    var last: Int
    var high: Int
    var low: Int
    var _segments: Int
    var _scans: Int

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.components = 0
        self.horizontal = 1
        self.vertical = 1
        self.orientation = 1
        self.interval = 0
        self.ids = List[Int]()
        self.quant = List[Int]()
        self.dc = List[Int](length=3,fill=0)
        self.ac = List[Int](length=3,fill=0)
        self.progressive = False
        self.channels = List[Int]()
        self.first = 0
        self.last = 0
        self.high = 0
        self.low = 0
        self._segments = 0
        self._scans = 0
        self.scales = List[Int](length=256,fill=0)
        self.tables = List[Codes]()
        for _ in range(2*AC_BASE):
            self.tables.append(Codes())

    def _frame(mut self, data: List[UInt8], budget: Int) raises:
        if self.width or len(data) < 6 or data[0] != 8:
            raise Error("Expected one 8-bit JPEG frame")
        self.height = _short(data,1)
        self.width = _short(data,3)
        self.components = Int(data[5])
        if (not 1 <= self.width <= MAX_IMAGE_SIDE or not 1 <= self.height <= MAX_IMAGE_SIDE
                or (self.components != 1 and self.components != 3) or len(data) != 6+3*self.components):
            raise Error("Unsupported JPEG frame")
        var across = (self.width+TILE_SIDE-1)//TILE_SIDE
        var down = (self.height+TILE_SIDE-1)//TILE_SIDE
        if budget < across*down*TILE_BYTES:
            raise Error("JPEG exceeds pixel budget")
        for c in range(self.components):
            var pos = 6+3*c
            var id = Int(data[pos])
            var rate = Int(data[pos+1])
            var table = Int(data[pos+2])
            if table > 3 or (self.components == 3 and id != c+1):
                raise Error("Unsupported JPEG component")
            if c or self.components == 1:
                if rate != 0x11:
                    raise Error("Unsupported JPEG sampling")
            else:
                self.horizontal = rate >> 4
                self.vertical = rate & 15
                if not 1 <= self.horizontal <= 2 or not 1 <= self.vertical <= 2:
                    raise Error("Unsupported JPEG sampling")
            self.ids.append(id)
            self.quant.append(64*table)

    def _scan(mut self, data: List[UInt8]) raises:
        if (not self.width or len(data) != 4+2*self.components or Int(data[0]) != self.components
                or data[len(data)-3] or data[len(data)-2] != 63 or data[len(data)-1]):
            raise Error("Expected one complete baseline JPEG scan")
        for c in range(self.components):
            var code = Int(data[2+2*c])
            var dc = code >> 4
            var ac = AC_BASE+(code & 15)
            if (Int(data[1+2*c]) != self.ids[c] or dc >= AC_BASE or ac >= 2*AC_BASE
                    or not len(self.tables[dc].symbols) or not len(self.tables[ac].symbols)
                    or not self.scales[self.quant[c]]):
                raise Error("Invalid JPEG scan tables")
            self.dc[c] = dc
            self.ac[c] = ac
        for i in range(len(self.tables)):
            if len(self.tables[i].symbols):
                if i%AC_BASE >= 2 or self.tables[i].uses_eob_runs:
                    raise Error("Non-baseline JPEG Huffman table")
                self.tables[i].prepare()

    def _progressive_scan(mut self, data: List[UInt8]) raises:
        if len(data) < 6:
            raise Error("Short JPEG scan")
        var n = Int(data[0])
        if not 1 <= n <= self.components or len(data) != 4+2*n or self._scans >= MAX_SCANS:
            raise Error("Invalid progressive JPEG scan count")
        self._scans += 1
        self.first = Int(data[1+2*n])
        self.last = Int(data[2+2*n])
        self.high = Int(data[3+2*n]) >> 4
        self.low = Int(data[3+2*n]) & 15
        if (not self.first <= self.last <= 63 or (not self.first and self.last)
                or (self.first and n != 1) or self.low > 13 or self.high > 13
                or (self.high and self.high != self.low+1)):
            raise Error("Invalid progressive JPEG band")
        self.channels.clear()
        for i in range(n):
            var id = Int(data[1+2*i])
            var c = 0
            while c < self.components and self.ids[c] != id:
                c += 1
            if c == self.components or c in self.channels or not self.scales[self.quant[c]]:
                raise Error("Invalid progressive JPEG component")
            self.channels.append(c)
            var code = Int(data[2+2*i])
            var dc = code >> 4
            var ac = code & 15
            if dc >= AC_BASE or ac >= AC_BASE or (dc and self.first) or (ac and not self.first):
                raise Error("Invalid progressive JPEG table selector")
            self.dc[c] = dc
            self.ac[c] = AC_BASE+ac
            if self.first or not self.high:
                var index = self.ac[c] if self.first else dc
                if not len(self.tables[index].symbols):
                    raise Error("Missing progressive JPEG Huffman table")
                self.tables[index].prepare()

    def header[R: ImageSource](mut self, mut input: ImageStream[R], budget: Int) raises:
        if input.word() != 0xFFD8:
            raise Error("Missing JPEG signature")
        if not self.next_scan(input,budget):
            raise Error("Missing JPEG scan")

    def next_scan[R: ImageSource](mut self, mut input: ImageStream[R], budget: Int) raises -> Bool:
        var initial = not self.width
        var exif = False
        var profile = False
        var adobe = False
        while self._segments < _MAX_SEGMENTS:
            self._segments += 1
            var kind = marker(input)
            if not initial:
                if kind == END:
                    return False
                if kind != _SOS and kind != _DHT and kind != _DRI and kind != _COM:
                    raise Error("Unsupported marker between JPEG scans")
            if (kind != _SOF and kind != _SOF2 and kind != _SOS and kind != _DQT and kind != _DHT
                    and kind != _DRI and kind != _COM and not _APP <= kind <= _APP+15):
                raise Error("Unsupported JPEG marker or coding process")
            var n = input.word()-2
            if n < 0:
                raise Error("Invalid JPEG segment length")
            var data = List[UInt8](capacity=n)
            for _ in range(n):
                data.append(input.byte())
            if kind == _SOF or kind == _SOF2:
                self.progressive = kind == _SOF2
                self._frame(data,budget)
            elif kind == _SOS:
                if profile and self.components != 3:
                    raise Error("RGB profile on grayscale JPEG")
                if self.progressive:
                    self._progressive_scan(data)
                else:
                    self._scan(data)
                return True
            elif kind == _DQT:
                if not n or n%65:
                    raise Error("Invalid JPEG quantization table")
                for pos in range(0,n,65):
                    var id = Int(data[pos])
                    if id > 3:
                        raise Error("Expected 8-bit JPEG quantizers")
                    for i in range(64):
                        var scale = Int(data[pos+1+i])
                        if not scale:
                            raise Error("Zero JPEG quantizer")
                        self.scales[id*64+i] = scale
            elif kind == _DHT:
                if not n:
                    raise Error("Empty JPEG Huffman segment")
                var pos = 0
                while pos < n:
                    var spec = Int(data[pos])
                    if spec & 0xEC:
                        raise Error("Invalid JPEG Huffman selector")
                    var ac = spec >= 16
                    var index = (spec & 3)+AC_BASE*Int(ac)
                    pos = self.tables[index].build(data,pos+1,ac)
            elif kind == _DRI:
                if n != 2:
                    raise Error("Invalid JPEG restart interval")
                self.interval = _short(data,0)
            elif kind == _EXIF and _matches(data,"Exif"):
                if exif:
                    raise Error("Duplicate JPEG Exif segment")
                self.orientation = _exif(data)
                exif = True
            elif kind == _PROFILE and _matches(data,"ICC_PROFILE"):
                # One complete ICC profile in a single APP2 segment.
                if (profile or n < 14 or data[11] or data[12] != 1 or data[13] != 1
                        or not is_srgb_profile(data[14:])):
                    raise Error("Unsupported JPEG color profile")
                profile = True
            elif kind == _ADOBE and _matches(data,"Adobe"):
                if adobe or n != 12 or data[11] != 1:
                    raise Error("Unsupported Adobe JPEG color transform")
                adobe = True
        raise Error("Too many JPEG segments")
