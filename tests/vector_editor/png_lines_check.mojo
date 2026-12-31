"""Repeated scanlines, including stored blocks and the distance limit."""
from std.sys import argv
from moxi.image_stream import ImageSource
from moxi.pixel_tiles import PixelPlane, TileBounds, TILE_BYTES
from moxi.png import read_png
from moxi.png_writer import PngWriter


@fieldwise_init
struct Bytes(ImageSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8,MutAnyOrigin]) raises -> Int:
        var n = min(len(dest),len(self.data)-self.at)
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def main() raises:
    var args = argv()
    for width in [1,2,3,7,15,23,33,63,127,256,511,768,1024,2047,2048,3072,4096,6144,8191,8192]:
        var plane = PixelPlane(width,18,256*TILE_BYTES)
        plane.begin()
        for y in range(18):
            var seed = UInt32(1+y//9)
            for x in range(width):
                seed = seed*1664525+1013904223
                var value = seed | 1
                if y == 7 and x == width//2:
                    value = 0x212132FF
                plane.put(x,y,value)
        assert plane.commit()
        var png = PngWriter(plane,TileBounds(0,0,width,18))
        var data = List[UInt8]()
        var done = False
        while not done:
            done = png.advance(plane)
            assert 0 < len(png.output) <= 8192+128
            for byte in png.output:
                data.append(byte)
        if 256 <= width < 8192:
            assert len(data) < 18*width
        with open(String(args[1],"/lines-",width,".png"),"w") as output:
            output.write_bytes(data[:])
        var result = read_png(Bytes(data^,0),256*TILE_BYTES)
        assert result.width == width and result.height == 18
        for y in range(18):
            for x in range(width):
                assert result.sample(x,y) == plane.sample(x,y)
    print("Passed repeated PNG scanlines through the window boundary")
