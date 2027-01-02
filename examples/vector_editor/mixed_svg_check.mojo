"""Stream mixed plain SVG through short writes, emit independent fixtures."""
from std.sys import argv
from moxi.pixel_tiles import MAX_SIDE, TILE_BYTES
from moxi.compositing import BlendMode
from moxi_vector.svg_stream import SvgByteSink, SvgStream
from moxi_vector.svg_document import read_ordinary, read_artwork
from moxi_vector.drawing_svg import DrawingSvgSource
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle, PlainSvgProjection, PixelOrigin, plain_svg


@fieldwise_init
struct Sink(SvgByteSink):
    var bytes: List[UInt8]

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        var count = min(17,len(data))
        for i in range(count):
            self.bytes.append(data[i])
        return count


@fieldwise_init
struct Source(DrawingSvgSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var count = min(7,min(len(dest),len(self.data)-self.at))
        for i in range(count):
            dest[i] = self.data[self.at+i]
        self.at += count
        return count


def project(book: Studio, width: Float64, height: Float64, limit: Int) raises -> List[UInt8]:
    var stream = SvgStream(Sink(List[UInt8]()),limit,chunk_bytes=71,exact=True,compact_integrals=True)
    stream.begin_page(width,height)
    var job = PlainSvgProjection(width,height)
    var steps = 0
    var before = stream.accepted
    while not job.advance(stream,book,1,1):
        steps += 1
        assert stream.accepted-before <= 12000
        before = stream.accepted
        assert steps <= 128
    assert stream.max_buffered <= 71 and stream.delivered == stream.accepted
    assert job.advance(stream,book,1,1)
    var bytes = List[UInt8]()
    swap(bytes,stream.sink.bytes)
    return bytes^


def mixed(path: String) raises:
    var book = Studio()
    book.append_mark(Mark([InkVertex(14,20,6)],0x204080FF))
    book.add_pixel_layer(190,160)
    book.begin_pixels(1)
    var seed = UInt32(1)
    for y in range(132):
        for x in range(158):
            seed = seed*1664525+1013904223
            book.planes[0].put(x,y,seed)
    assert book.commit_pixels()
    book.move_pixels(1,PixelOrigin(-11,5))
    assert book.change_layer(1,LayerStyle(True,False,53,BlendMode.MULTIPLY))
    assert book.change_layer(2,LayerStyle(True,False,100))
    book.append_mark(Mark([InkVertex(24,26,8)],0x00FFEEFF,2))
    book.add_pixel_layer(64,64)
    book.begin_pixels(3)
    book.planes[1].put(5,8,0xBB2244FF)
    assert book.commit_pixels()
    assert book.change_layer(3,LayerStyle(False,False,100))
    assert book.move_layer(2,0)
    assert book.move_layer(1,1)
    var bytes = project(book,128,124,100000)
    assert String(from_utf8=bytes[:]) == plain_svg(book,128,124)
    with open(path,"w") as output:
        output.write_bytes(bytes[:])
    var rejected = False
    try:
        _ = project(book,128,124,len(bytes)-1)
    except:
        rejected = True
    assert rejected
    var doc = read_artwork(Source(bytes.copy(),0))
    ref imported = doc.studio
    assert len(imported.layers) == 3 and len(imported.marks) == 2
    assert imported.pixel_count == 1 and imported.is_pixel(1)
    assert imported.layers[1].origin == PixelOrigin(0,5)
    assert imported.layers[1].style == LayerStyle(True,False,53,BlendMode.MULTIPLY)
    for y in range(119):
        for x in range(128):
            var expected = book.planes[0].sample(x+11,y)
            if not (expected & 255):
                expected = 0
            assert imported.planes[0].sample(x,y) == expected
    imported.begin_pixels(1)
    imported.planes[0].put(22,22,0xFFEEDDFF)
    assert imported.commit_pixels()
    imported.undo()
    assert imported.planes[0].sample(22,22) == book.planes[0].sample(33,22)
    rejected = False
    try:
        _ = read_ordinary(Source(bytes^,0))
    except:
        rejected = True
    assert rejected


def sparse(path: String) raises:
    var book = Studio()
    book.add_pixel_layer(MAX_SIDE,MAX_SIDE)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x12345678)
    book.planes[0].put(MAX_SIDE-1,MAX_SIDE-1,0xF1E2D3FF)
    book.planes[0].put(3024,503,0xDECADE00)
    assert book.commit_pixels()
    var data = project(book,MAX_SIDE,MAX_SIDE,1500)
    with open(path,"w") as output:
        output.write_bytes(data[:])


# Independent 1x1 PNGs made with zlib, including the two padding cases.
comptime COLOR = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMQMgmrAAACDQEVqX6lxgAAAABJRU5ErkJggg=="
comptime CLEAR = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII="
comptime ROOT = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">'
comptime BOX = '<rect width="8" height="8"/>'
comptime PREFIX = 'data:image/png;base64,'


def source(body: String) -> Source:
    var text = String(ROOT,body,"</svg>")
    var data = List[UInt8]()
    for byte in text.as_bytes():
        data.append(byte)
    return Source(data^,0)


def reject(body: String, limit: Int = 4*TILE_BYTES) raises:
    var failed = False
    try:
        _ = read_artwork(source(body),max_decoded_bytes=limit)
    except:
        failed = True
    assert failed, body


def scaled_images(image: String, empty: String) raises:
    var layer = image.replace("href=", "transform='scale(65 2)' x='-1' opacity='.5' href=")
    reject(layer,3*TILE_BYTES-1)
    var enlarged = read_artwork(source(layer),max_decoded_bytes=3*TILE_BYTES)
    assert enlarged.studio.pixel_bytes() == 2*TILE_BYTES
    assert enlarged.studio.layers[1].origin == PixelOrigin(-65,0)
    assert enlarged.studio.layers[1].style.opacity == 50
    assert enlarged.studio.planes[0].sample(64,1) == 0x12345678
    reject(String(layer,image),4*TILE_BYTES-1)
    var both = read_artwork(source(String(layer,image)),max_decoded_bytes=4*TILE_BYTES)
    assert both.studio.pixel_count == 2 and both.studio.pixel_bytes() == 3*TILE_BYTES
    var clear = empty.replace('width="1"', 'width="129"')
    var centered = read_artwork(source(clear),max_decoded_bytes=TILE_BYTES)
    assert centered.studio.layers[1].origin == PixelOrigin(64,0)
    var stretch = clear.replace("href=", "preserveAspectRatio='none' href=")
    reject(stretch,4*TILE_BYTES-1)
    var blank = read_artwork(source(stretch),max_decoded_bytes=4*TILE_BYTES)
    assert blank.studio.planes[0].width == 129 and blank.studio.pixel_bytes() == 0

    # Opaque red beside transparent blue. Interpolation must not introduce
    # a blue fringe but a fully transparent sample keeps its hidden color.
    var pair = String('<image width="4" height="6" href="',PREFIX,
                      "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADUlEQVR4nGP4z8AARgAO+gL+9R5MqQAAAABJRU5ErkJggg==",'"/>')
    var fitted = read_artwork(source(pair))
    assert fitted.studio.layers[1].origin == PixelOrigin(0,2)
    ref plane = fitted.studio.planes[0]
    assert plane.width == 4 and plane.height == 2
    var expected: List[UInt32] = [0xFF0000FF,0xFF0000BF,0xFF000040,0x0000FF00]
    for x in range(4):
        for y in range(2):
            assert plane.sample(x,y) == expected[x]

    # A 129x1 strip, one third green, two thirds blue. The two planes
    # occupy six tiles, but the separable work spans a 3x3 tile rectangle.
    var strip = String('<image width="1" height="129" preserveAspectRatio="none" href="',PREFIX,
                       "iVBORw0KGgoAAAANSUhEUgAAAIEAAAABCAYAAAD5EM2IAAAAE0lEQVR4nGNg+D+EIMP/UUwDDAC7dQEOnuLMsAAAAABJRU5ErkJggg==",'"/>')
    reject(strip,9*TILE_BYTES-1)
    var reduced = read_artwork(source(strip),max_decoded_bytes=9*TILE_BYTES)
    assert reduced.studio.pixel_bytes() == 3*TILE_BYTES
    for y in range(129):
        assert reduced.studio.planes[0].sample(0,y) == 0x0055AAFF


def embedded_jpeg(image: String) raises:
    # tests/jpeg_fixtures.py, 8x16 grayscale blocks at 32 and 224.
    # Orientation 6 rotates the lower block to the left before fitting.
    var jpeg = String(
        "/9j/4QBARXhpZgAASUkqAAgAAAACABIBAwABAAAABgAAAGmHBAABAAAAJgAAAAAAAAABAAGg",
        "AwABAAAAAQAAAAAAAAD/2wBDAAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI",
        "CAgICAgICAgICAgICAgICAgICAgICAgICAgICAj/wAALCAAQAAgBAREA/8QAMwAAAAAMAAAA",
        "AAAAAAAAAAAAAAECAwQFBgcICQoLEAADAAAAAAAAAAAAAAAAAAAAAfD/2gAIAQEAAD8Ac+Rg",
        "H//Z")
    var prefix = String("data:image/jpeg;base64,")
    var photo = String('<image xmlns:l="http://www.w3.org/1999/xlink" l:href="',prefix,
                       jpeg,'" width="32" height="32"/>')
    reject(photo,2*TILE_BYTES-1)
    reject(String(image,photo),3*TILE_BYTES-1)
    var doc = read_artwork(source(String(image,photo,BOX)),max_decoded_bytes=3*TILE_BYTES)
    assert doc.studio.pixel_count == 2 and doc.studio.marks[0].layer == 3
    assert doc.studio.layers[2].origin == PixelOrigin(0,8)
    ref plane = doc.studio.planes[1]
    assert plane.width == 32 and plane.height == 16
    assert plane.sample(0,0) == 0xE0E0E0FF and plane.sample(31,15) == 0x202020FF
    reject(photo.replace(prefix,PREFIX))
    reject(photo.replace(prefix,"data:image/jpg;base64,"))
    reject(photo.replace(jpeg,jpeg+"AAAA"))
    reject(photo.replace("H//Z",""))
    reject(photo.replace("H//Z","H//Z="))


def images() raises:
    var image = String('<image width="1" height="1" href="',PREFIX,COLOR,'"/>')
    var empty = image.replace(COLOR,CLEAR)
    var free = read_artwork(source(String(BOX,image,image,BOX)),max_decoded_bytes=2*TILE_BYTES)
    assert len(free.studio.layers) == 4 and free.studio.pixel_count == 2
    assert free.studio.is_pixel(1) and free.studio.is_pixel(2)
    var data = image.replace("href=", "opacity='.63' x='1px' href=").replace("Jggg==","Jg\ngg= =")
    var doc = read_artwork(source(String('<g transform="translate(-8,2)">',data,'</g>')))
    assert not doc.studio.is_pixel(0) and doc.studio.current_layer == 1
    assert doc.studio.is_pixel(1) and doc.studio.layers[1].origin == PixelOrigin(-7,2)
    assert doc.studio.layers[1].style.opacity == 63
    assert doc.studio.planes[0].sample(0,0) == 0x12345678
    var transparent = read_artwork(source(empty),max_decoded_bytes=TILE_BYTES)
    assert transparent.studio.pixel_count == 1 and transparent.studio.pixel_bytes() == 0
    var group = read_artwork(source(String('<g opacity=".5">',image,'</g>',BOX)))
    assert len(group.studio.layers) == 3 and group.studio.is_pixel(1)
    assert group.studio.layers[1].style.opacity == 50 and group.studio.layers[0].style.opacity == 100
    assert group.studio.current_layer == 2 and group.studio.marks[0].layer == 2
    reject(image,TILE_BYTES-1)
    reject(String(empty,image),TILE_BYTES)
    for bad in [String("Jggg"),String("Jggg="),String("Jggh=="),String("Jggg==="),
                String("Jggg==A"),String("Jggg==&"),String("JgggAA==")]:
        reject(image.replace("Jggg==",bad))
    reject(empty.replace("YII=","YIJ="))
    reject(image.replace("nGMQ","nGM+"))
    reject(image.replace(PREFIX,"data:image/jpeg;base64,"))
    reject(image.replace(PREFIX,"https://example.invalid/"))
    reject(image.replace("href=","bad:href="))
    reject(image.replace("href=","xmlns:l='urn:wrong' l:href="))
    reject(image.replace("href=",String("xmlns:l='http://www.w3.org/1999/xlink' l:href='",PREFIX,COLOR,"' href=")))
    reject(image.replace("width=", "x='0.5' width="))
    embedded_jpeg(image)
    scaled_images(image,empty)
    reject(image.replace("width=", "transform='scale(-2)' width="))
    reject(image.replace("width=", "style='opacity:.2' width="))
    reject(image.replace('width="1"', 'width="2"'))
    reject(image.replace('width="1"', ''))
    reject(image.replace('"/>','/>'))
    reject(String('<g opacity=".5">',BOX,image,'</g>'))
    reject(String('<g opacity=".5">',image,BOX,'</g>'))
    reject(String('<g opacity=".5">',image,image,'</g>'))
    reject(String('<defs><clipPath id="c">',BOX,'</clipPath></defs><g clip-path="url(#c)">',image,'</g>'))
    reject(String('<g id="item">',image,'</g><use href="#item"/>'))
    reject(String(image,'<path/>'))


def main() raises:
    var args = argv()
    mixed(args[1])
    sparse(args[2])
    images()
    print("Passed mixed SVG limits, sparse export, PNG and JPEG import, placement, history and refusals")
