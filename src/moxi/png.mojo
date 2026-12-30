"""Read bounded, non-interlaced PNG into sparse, straight sRGB RGBA8 tiles.

Follow the PNG Third Edition chunk, filtering and sample rules. Consume one
row at a time, keeping the previous unfiltered row and a 32 KiB zlib window.
Unspecified color is treated as sRGB. Refuse unsupported precision, animation,
orientation metadata or color conversions rather than guessing.
"""
from .image_stream import ImageStream, ImageSource as PngSource, MAX_IMAGE_BYTES, MAX_IMAGE_SIDE
from .srgb_profile import is_srgb_profile
from moxi.inflate import ZlibReader, ZlibSource
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES

comptime MAX_PNG_BYTES = MAX_IMAGE_BYTES
comptime MAX_PNG_SIDE = MAX_IMAGE_SIDE
comptime _MAX_PROFILE = 64*1024
comptime _MAX_CHUNKS = 65536
comptime _IHDR = 0x49484452
comptime _PLTE = 0x504C5445
comptime _IDAT = 0x49444154
comptime _IEND = 0x49454E44
comptime _TRNS = 0x74524E53
comptime _SRGB = 0x73524742
comptime _GAMA = 0x67414D41
comptime _CHRM = 0x6348524D
comptime _ICCP = 0x69434350
comptime _CICP = 0x63494350
comptime _EXIF = 0x65584966
comptime _ACTL = 0x6163544C
comptime _FCTL = 0x6663544C
comptime _FDAT = 0x66644154
comptime _GRAY = 0
comptime _RGB = 2
comptime _INDEXED = 3
comptime _GRAY_ALPHA = 4
comptime _RGBA = 6
comptime _NONE = 0
comptime _SUB = 1
comptime _UP = 2
comptime _AVERAGE = 3
comptime _PAETH = 4


def is_png(prefix: Span[UInt8, _]) -> Bool:
    return (len(prefix) >= 8 and prefix[0] == 137 and prefix[1] == 80
            and prefix[2] == 78 and prefix[3] == 71 and prefix[4] == 13
            and prefix[5] == 10 and prefix[6] == 26 and prefix[7] == 10)


struct _Chunks[R: PngSource](ZlibSource):
    var stream: ImageStream[Self.R]
    var chunks: Int
    var kind: Int
    var left: Int
    var crc: UInt32
    var table: List[UInt32]

    def __init__(out self, var stream: ImageStream[Self.R]):
        self.stream = stream^
        self.chunks = 0
        self.kind = 0
        self.left = 0
        self.crc = 0
        self.table = List[UInt32](length=256,fill=0)
        for i in range(256):
            var x = UInt32(i)
            for _ in range(8):
                x = (x >> 1) ^ (UInt32(0xEDB88320) if (x & 1) != 0 else UInt32(0))
            self.table[i] = x

    def _word(mut self) raises -> Int:
        var result = 0
        for _ in range(4):
            result = result*256+Int(self.stream.byte())
        return result

    def start(mut self) raises:
        self.chunks += 1
        self.left = self._word()
        if self.chunks > _MAX_CHUNKS or self.left > MAX_PNG_BYTES:
            raise Error("PNG chunk limit")
        self.crc = 0xFFFFFFFF
        self.kind = 0
        self.left += 4
        for _ in range(4):
            var c = Int(self.data())
            if not (65 <= c <= 90 or 97 <= c <= 122):
                raise Error("Invalid PNG chunk name")
            self.kind = (self.kind << 8) | c
        if self.kind & 0x2000:
            raise Error("Invalid PNG reserved bit")

    @always_inline
    def data(mut self) raises -> UInt8:
        if not self.left:
            raise Error("Missing PNG data")
        self.left -= 1
        var b = self.stream.byte()
        self.crc = (self.crc >> 8) ^ self.table[Int((self.crc ^ UInt32(b)) & 255)]
        return b

    def number(mut self, n: Int) raises -> Int:
        var result = 0
        for _ in range(n):
            result = 256*result+Int(self.data())
        return result

    def end(mut self) raises:
        if self.left or UInt32(self._word()) != ~self.crc:
            raise Error("Invalid PNG chunk size or checksum")

    def skip(mut self) raises:
        if (not (self.kind & 0x20000000) or self.kind == _ICCP or self.kind == _CICP
                or self.kind == _EXIF or self.kind == _ACTL or self.kind == _FCTL or self.kind == _FDAT):
            raise Error("Unsupported PNG chunk")
        while self.left:
            _ = self.data()

    @always_inline
    def byte(mut self) raises -> UInt8:
        # Only IDAT can span chunks. A truncated profile must stop here.
        if not self.left and self.kind == _IDAT:
            self._advance()
        return self.data()

    def _advance(mut self) raises:
        while not self.left:
            self.end()
            self.start()
            if self.kind != _IDAT:
                raise Error("Incomplete PNG data stream")

    def finish(mut self) raises:
        var adjacent = True
        while True:
            self.end()
            self.start()
            if self.kind == _IEND:
                self.end()
                if not self.stream.at_end():
                    raise Error("Data after PNG end marker")
                return
            if self.kind == _IDAT and adjacent and not self.left:
                continue
            if self.kind == _TRNS or self.kind == _CHRM or self.kind == _GAMA or self.kind == _SRGB:
                raise Error("Late PNG metadata")
            adjacent = False
            self.skip()


def _profile[R: PngSource](var input: _Chunks[R]) raises -> _Chunks[R]:
    # PNG 11.3.2.3. The name is a keyword, never a color-space identifier.
    var space = True
    var length = 0
    while True:
        var c = Int(input.data())
        if not c:
            break
        length += 1
        if length > 79 or c < 32 or 127 <= c <= 160 or (space and c == 32):
            raise Error("Invalid PNG profile name")
        space = c == 32
    if space or input.data() != 0 or input.left > _MAX_PROFILE:
        raise Error("Unsupported PNG profile")
    var stream = ZlibReader[_Chunks[R]](input^,_MAX_PROFILE)
    var size = 0
    var data = List[UInt8](capacity=4)
    for _ in range(4):
        var b = stream.byte()
        size = 256*size+Int(b)
        data.append(b)
    stream.expect_size(size)
    data.reserve(size)
    for _ in range(4,size):
        data.append(stream.byte())
    if not is_srgb_profile(data[:]):
        raise Error("Unsupported PNG color profile")
    return stream^.finish_and_take()


struct _Format(Movable):
    var width: Int
    var height: Int
    var depth: Int
    var color: Int
    var stride: Int
    var transparent: Int
    var palette: List[UInt32]

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.depth = 0
        self.color = 0
        self.stride = 0
        self.transparent = -1
        self.palette = List[UInt32]()

    def header[R: PngSource](mut self, mut input: _Chunks[R], budget: Int) raises:
        var signature = List[UInt8](capacity=8)
        for _ in range(8):
            signature.append(input.stream.byte())
        if not is_png(signature[:]):
            raise Error("Missing PNG signature")
        input.start()
        if input.kind != _IHDR or input.left != 13:
            raise Error("Missing PNG header")
        self.width = input.number(4)
        self.height = input.number(4)
        if not (1 <= self.width <= MAX_PNG_SIDE and 1 <= self.height <= MAX_PNG_SIDE):
            raise Error("Unsupported PNG dimensions")
        var across = (self.width+TILE_SIDE-1)//TILE_SIDE
        var down = (self.height+TILE_SIDE-1)//TILE_SIDE
        if budget < 0 or across*down > budget//TILE_BYTES:
            raise Error("PNG exceeds pixel budget")
        self.depth = Int(input.data())
        self.color = Int(input.data())
        if (self.depth != 8 and not ((self.color == _GRAY or self.color == _INDEXED)
                and (self.depth == 1 or self.depth == 2 or self.depth == 4))):
            raise Error("Unsupported PNG bit depth")
        if self.color == _GRAY or self.color == _INDEXED:
            self.stride = 1
        elif self.color == _GRAY_ALPHA:
            self.stride = 2
        elif self.color == _RGB:
            self.stride = 3
        elif self.color == _RGBA:
            self.stride = 4
        else:
            raise Error("Unsupported PNG color type")
        if input.number(3):
            raise Error("Unsupported PNG compression, filtering or interlacing")
        input.end()

    def metadata[R: PngSource](mut self, var input: _Chunks[R]) raises -> _Chunks[R]:
        var trns = False
        var gamma = False
        var chroma = False
        var srgb = False
        while True:
            input.start()
            var kind = input.kind
            if kind == _IDAT:
                if self.color == _INDEXED and not len(self.palette):
                    raise Error("Missing PNG palette")
                return input^
            if kind == _PLTE:
                if (len(self.palette) or trns or not 3 <= input.left <= 768 or input.left%3
                        or self.color == _GRAY or self.color == _GRAY_ALPHA
                        or (self.color == _INDEXED and input.left//3 > (1 << self.depth))):
                    raise Error("Invalid PNG palette")
                while input.left:
                    self.palette.append((UInt32(input.number(3)) << 8) | 255)
            elif kind == _TRNS:
                if trns:
                    raise Error("Repeated PNG transparency")
                trns = True
                if self.color == _INDEXED:
                    if not 1 <= input.left <= len(self.palette):
                        raise Error("Invalid palette transparency")
                    for i in range(input.left):
                        self.palette[i] = (self.palette[i] & 0xFFFFFF00) | UInt32(input.data())
                elif self.color == _RGB or self.color == _GRAY:
                    self.transparent = 0
                    for _ in range(self.stride):
                        var sample = input.number(2)
                        if sample >= (1 << self.depth):
                            raise Error("Invalid transparent sample")
                        self.transparent = self.transparent*256+sample
                else:
                    raise Error("Unexpected PNG transparency")
            elif kind == _ICCP:
                if srgb or len(self.palette) or self.color == _GRAY or self.color == _GRAY_ALPHA:
                    raise Error("Unexpected PNG color profile")
                input = _profile(input^)
                srgb = True
            elif kind == _SRGB:
                if srgb or len(self.palette) or input.number(1) > 3:
                    raise Error("Invalid PNG rendering intent")
                srgb = True
            elif kind == _GAMA:
                if gamma or len(self.palette) or input.number(4) != 45455:
                    raise Error("Unsupported PNG gamma")
                gamma = True
            elif kind == _CHRM:
                if chroma or len(self.palette):
                    raise Error("Invalid PNG chromaticities")
                for value in [31270,32900,64000,33000,30000,60000,15000,6000]:
                    if input.number(4) != value:
                        raise Error("Unsupported PNG chromaticities")
                chroma = True
            else:
                input.skip()
            input.end()

    def sample(self, row: List[UInt8], x: Int) raises -> UInt32:
        var i = x*self.stride
        if self.color == _RGBA:
            return ((UInt32(row[i]) << 24) | (UInt32(row[i+1]) << 16)
                    | (UInt32(row[i+2]) << 8) | UInt32(row[i+3]))
        if self.color == _RGB:
            var rgb = (Int(row[i]) << 16) | (Int(row[i+1]) << 8) | Int(row[i+2])
            return UInt32(rgb*256+(0 if rgb == self.transparent else 255))
        if self.color == _GRAY_ALPHA:
            return UInt32(row[i])*0x01010100 | UInt32(row[i+1])
        var index = x*self.depth
        var mask = (1 << self.depth)-1
        var value = (Int(row[index//8]) >> (8-self.depth-index%8)) & mask
        if self.color == _INDEXED:
            if value >= len(self.palette):
                raise Error("Missing PNG palette entry")
            return self.palette[value]
        var gray = UInt32(value*255//mask)
        return gray*0x01010100 | UInt32(0 if value == self.transparent else 255)


def _paeth(a: Int, b: Int, c: Int) -> Int:
    var da = abs(b-c)
    var db = abs(a-c)
    var dc = abs(a+b-2*c)
    return a if da <= db and da <= dc else b if db <= dc else c


def read_png[R: PngSource](var source: R, budget: Int) raises -> PixelPlane:
    return decode_png(ImageStream[R](source^),budget)


def decode_png[R: PngSource](var reader: ImageStream[R], budget: Int) raises -> PixelPlane:
    var input = _Chunks[R](reader^)
    var info = _Format()
    info.header(input,budget)
    input = info.metadata(input^)
    var size = (info.width*info.depth*info.stride+7)//8
    var stream = ZlibReader[_Chunks[R]](input^,(size+1)*info.height)
    var plane = PixelPlane(info.width,info.height,budget)
    var previous = List[UInt8](length=size,fill=0)
    var row = List[UInt8](length=size,fill=0)
    var values = List[UInt32](length=TILE_SIDE,fill=0)
    plane.begin()
    for y in range(info.height):
        var kind = Int(stream.byte())
        if kind > _PAETH:
            raise Error("Unknown PNG row filter")
        stream.read(row)
        for i in range(size if kind else 0):
            var delta = Int(row[i])
            var a = Int(row[i-info.stride]) if i >= info.stride else 0
            var b = Int(previous[i])
            if kind == _SUB:
                delta += a
            elif kind == _UP:
                delta += b
            elif kind == _AVERAGE:
                delta += (a+b)//2
            elif kind == _PAETH:
                var c = Int(previous[i-info.stride]) if i >= info.stride else 0
                delta += _paeth(a,b,c)
            row[i] = UInt8(delta & 255)
        for x in range(0,info.width,TILE_SIDE):
            var n = min(info.width-x,TILE_SIDE)
            for j in range(n):
                values[j] = info.sample(row,x+j)
            plane.put_run(x,y,values,n)
        swap(row,previous)
    stream.finish()
    stream.source.finish()
    if plane.pending_count():
        plane.install_initial()
    else:
        plane.cancel()
    return plane^
