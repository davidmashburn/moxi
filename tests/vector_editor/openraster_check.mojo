"""Verify history-free editable layers, archive order and aggregate limits."""
from std.sys import argv
from moxi.compositing import BlendMode
from moxi.image_stream import ImageSource
from moxi.pixel_tiles import TILE_BYTES
from moxi_vector.openraster import read_openraster
from moxi_vector.studio import LayerStyle, PixelOrigin

comptime BUDGET = 6*TILE_BYTES


@fieldwise_init
struct Input(ImageSource):
    var data: List[UInt8]
    var at: Int
    var chunk: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(self.chunk,min(len(dest),len(self.data)-self.at))
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def reject(var source: Input, budget: Int) raises:
    try:
        _ = read_openraster(source^,budget)
    except:
        return
    raise Error("Unexpected layered archive admission")


def check(var source: Input) raises:
    var doc = read_openraster(source^,BUDGET)
    ref book = doc.studio
    assert doc.width == 97 and doc.height == 81
    assert not book.cursor and book.pixel_count == 3 and book.current_layer == 2
    assert len(book.layers) == 4 and not book.is_pixel(0) and not len(book.marks)
    assert book.pixel_bytes() == BUDGET
    for i in range(3):
        assert book.layers[i+1].plane == i and book.order.at(i+1) == i+1
    assert book.layers[1].pixel_name == "Paper"
    assert book.layers[1].style == LayerStyle(True,False,100)
    assert book.planes[0].sample(96,80) == 0xE6B831FF
    assert book.layers[2].pixel_name == "Shade & ink"
    assert book.layers[2].origin == PixelOrigin(-4,18)
    assert book.layers[2].style == LayerStyle(True,False,60,BlendMode.MULTIPLY)
    assert book.planes[1].sample(60,49) == 0x248AC2FF
    assert book.layers[3].pixel_name == "風"
    assert book.layers[3].origin == PixelOrigin(66,51)
    assert book.layers[3].style == LayerStyle(False,True,75,BlendMode.SCREEN)
    assert book.planes[2].sample(20,8) == 0x140C97FF
    assert not book.pixel_editable(3) and book.pixel_editable(2)
    book.begin_pixels(2)
    book.planes[1].put(0,0,0x11223344)
    assert book.commit_pixels()
    book.undo()
    assert book.planes[1].sample(0,0) == 0x248AC2FF and not book.cursor
    book.redo()
    assert book.planes[1].sample(0,0) == 0x11223344


def main() raises:
    var data: List[UInt8]
    with open(argv()[1],"r") as f:
        data = f.read_bytes()
    var at = 0
    var valid = 0
    var count = 0
    while at < len(data):
        var accepted = data[at] == 1
        var size = 0
        for i in range(4):
            size |= Int(data[at+1+i]) << (8*i)
        at += 5
        var bytes = List[UInt8](capacity=size)
        for i in range(size):
            bytes.append(data[at+i])
        at += size
        for chunk in [1,8192]:
            if accepted:
                check(Input(bytes.copy(),0,chunk))
                reject(Input(bytes.copy(),0,chunk),BUDGET-1)
            else:
                reject(Input(bytes.copy(),0,chunk),BUDGET)
        valid += Int(accepted)
        count += 1
    assert valid == 2 and count >= 20
    if len(argv()) > 2:
        with open(argv()[2],"r") as f:
            check(Input(f.read_bytes(),0,7))
        print("Passed external OpenRaster interchange sample")
    print("Passed",count,"layered archives with byte and buffered reads, budget and edit history")
