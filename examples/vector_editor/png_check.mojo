"""Read independent samples with both short and buffered source reads."""
from std.sys import argv
from moxi.png import PngSource, read_png
from moxi.pixel_tiles import TILE_BYTES


@fieldwise_init
struct Input(PngSource):
    var data: List[UInt8]
    var at: Int
    var chunk: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(self.chunk,min(len(dest),len(self.data)-self.at))
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def number(data: List[UInt8], start: Int) -> Int:
    var n = 0
    for i in range(4):
        n |= Int(data[start+i]) << (8*i)
    return n


def verify(data: List[UInt8], start: Int, size: Int, w: Int, h: Int, chunk: Int, budget: Int) raises:
    var bytes = List[UInt8](capacity=size)
    for i in range(size):
        bytes.append(data[start+i])
    var plane = read_png(Input(bytes^,0,chunk),budget)
    assert plane.width == w and plane.height == h
    assert plane.tile_count()*TILE_BYTES == plane.payload_bytes()
    if w == 1:
        assert not plane.tile_count()
    for y in range(h):
        for x in range(w):
            var expected = UInt32(0)
            for c in range(4):
                expected = (expected << 8) | UInt32(data[start+size+(y*w+x)*4+c])
            assert plane.sample(x,y) == expected


def main() raises:
    var data: List[UInt8]
    with open(argv()[1],"r") as f:
        data = f.read_bytes()
    var at = 0
    var total = 0
    while at < len(data):
        var size = number(data,at)
        var width = number(data,at+4)
        var height = number(data,at+8)
        at += 12
        for step in [1,17,32768]:
            var failed = False
            try:
                verify(data,at,size,width,height,step,6*TILE_BYTES)
            except error:
                if width:
                    print("Failed valid fixture",total,width,height,step)
                    raise error^
                failed = True
            assert failed == (width == 0), String("Wrong PNG admission at ",total)
        if width == 129:
            var rejected = False
            try:
                verify(data,at,size,width,height,512,6*TILE_BYTES-1)
            except:
                rejected = True
            assert rejected
        at += size+4*width*height
        total += 1
    assert at == len(data) and total > 150
    print("Passed PNG fixtures with short and buffered reads:",total)
