"""Layered OpenRaster round trip with independent file and replay checks."""
from std.sys import argv
from moxi.image_stream import ImageSource
from moxi.zip_writer import ZIP_CHUNK
from moxi_vector.openraster import read_openraster
from moxi_vector.ora_stack import MAX_STACK_LAYERS
from moxi_vector.ora_writer import OpenRasterWriter
from moxi_vector.studio import Studio


@fieldwise_init
struct Input(ImageSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(len(dest),len(self.data)-self.at)
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def encode(book: Studio) raises -> List[UInt8]:
    var writer = OpenRasterWriter(book,97,81)
    var data = List[UInt8]()
    var last = False
    while not last:
        assert writer.progress().byte_length() > 0
        last = writer.advance(book)
        assert len(writer.output) <= ZIP_CHUNK
        for b in writer.output:
            data.append(b)
    assert writer.advance(book) and not len(writer.output)
    return data^


def interrupted(mut writer: OpenRasterWriter, book: Studio) raises:
    try:
        _ = writer.advance(book)
    except:
        return
    raise Error("Continued export from changed drawing")


def main() raises:
    var files = argv()
    var data: List[UInt8]
    with open(files[1],"r") as f:
        data = f.read_bytes()
    var doc = read_openraster(Input(data^,0))
    ref book = doc.studio
    var writer = OpenRasterWriter(book,97,81)
    assert not writer.advance(book)
    book.current_layer = 1
    interrupted(writer,book)
    writer = OpenRasterWriter(book,97,81)
    book.begin_pixels(1)
    interrupted(writer,book)
    book.cancel_pixels()
    writer = OpenRasterWriter(book,97,81)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xABCDEF00)
    assert book.commit_pixels()
    interrupted(writer,book)
    book.current_layer = 2
    var result = encode(book)
    assert result == encode(book)
    with open(files[2],"w") as f:
        f.write_bytes(result[:])
    var reopened = read_openraster(Input(result^,0))
    ref other = reopened.studio
    assert other.pixel_count == 3 and other.current_layer == 2
    assert reopened.width == doc.width and reopened.height == doc.height
    for i in range(1,4):
        assert book.layers[i].style == other.layers[i].style
        assert book.layers[i].origin == other.layers[i].origin
        assert book.layers[i].pixel_name == other.layers[i].pixel_name
        ref plane = book.planes[i-1]
        ref copy = other.planes[i-1]
        assert plane.width == copy.width and plane.height == copy.height
        for y in range(plane.height):
            for x in range(plane.width):
                assert plane.sample(x,y) == copy.sample(x,y)
    assert other.planes[0].sample(0,0) == 0xABCDEF00
    assert not other.cursor and book.cursor
    # Escaped names push stack.xml beyond one ZIP write.
    var many = Studio()
    var name = String()
    for _ in range(255):
        name += "&"
    for i in range(MAX_STACK_LAYERS):
        many.add_pixel_layer(1,1)
        many.layers[i+1].pixel_name = name
    var large = read_openraster(Input(encode(many),0))
    assert large.studio.pixel_count == MAX_STACK_LAYERS
    assert large.studio.layers[MAX_STACK_LAYERS].pixel_name == name
    print("Passed layered ORA replay, interruptions, hidden RGBA and large manifest")
