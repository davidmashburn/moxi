"""Stream mixed plain SVG through short writes, emit independent fixtures."""
from std.sys import argv
from moxi.pixel_tiles import MAX_SIDE
from moxi.compositing import BlendMode
from moxi_vector.svg_stream import SvgByteSink, SvgStream
from moxi_vector.svg_document import read_ordinary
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
        var count = min(len(dest),len(self.data)-self.at)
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


def main() raises:
    var args = argv()
    mixed(args[1])
    sparse(args[2])
    print("Passed mixed SVG byte limits, short writes, sparse projection and import refusal")
