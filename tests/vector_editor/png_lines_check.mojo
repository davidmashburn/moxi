"""Repeated scanlines, including stored blocks and the distance limit."""
from std.sys import argv
from moxi.image_stream import ImageSource
from moxi.pixel_tiles import PixelPlane, TileBounds, TILE_BYTES
from moxi.png import read_png
from moxi.png_writer import EditableRows, PngWriter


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


def crop(path: String, editable: Bool) raises:
    # A cropped span starts mid-tile. Repeat a noisy row with a different
    # modular step per channel, then switch to a solid transparent row.
    var width = 8195
    var plane = PixelPlane(width+27,10,160*TILE_BYTES)
    plane.begin()
    for y in range(7):
        var seed = UInt32(17)
        for x in range(width):
            seed = seed*1664525+1013904223
            var color = UInt32(0)
            comptime for i in range(4):
                var shift = UInt32(i*8)
                var byte = ((seed >> shift)+UInt32(y*(i*61+1))) & 255
                color |= byte << shift
            plane.put(x+23,y+2,color if y < 6 else UInt32(0xABCDEF00))
    assert plane.commit()
    var writer = PngWriter(plane,TileBounds(23,2,width+23,9))
    var rows = EditableRows()
    var done = False
    with open(path,"w") as output:
        while not done:
            if editable:
                done = writer.advance_rows(rows,plane)
            else:
                done = writer.advance(plane)
            assert 0 < len(writer.output) <= 8192+128
            output.write_bytes(writer.output[:])


def main() raises:
    var args = argv()
    # A white row gives a weighted Adler sum above 2^32. Its second
    # block is completely full and its final block has just four bytes.
    var white = PixelPlane(4096,1,64*TILE_BYTES)
    white.begin()
    for x in range(4096):
        white.put(x,0,0xFFFFFFFF)
    var changed = white.commit()
    assert changed
    var opaque = PngWriter(white,TileBounds(0,0,4096,1))
    with open(String(args[1],"/white.png"),"w") as output:
        for block in range(3):
            var last = opaque.advance(white)
            assert last == (block == 2)
            output.write_bytes(opaque.output[:])
    crop(String(args[1],"/projected.png"),False)
    crop(String(args[1],"/editable.png"),True)
    for width in [1,2,3,7,15,23,33,63,127,256,511,768,1024,2047,2048,3072,4096,6144,8191,8192,8193,10239,16384,32768]:
        var plane = PixelPlane(width,18,512*TILE_BYTES)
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
        if width >= 256:
            assert len(data) < 18*width
        with open(String(args[1],"/lines-",width,".png"),"w") as output:
            output.write_bytes(data[:])
        var result = read_png(Bytes(data^,0),512*TILE_BYTES)
        assert result.width == width and result.height == 18
        for y in range(18):
            for x in range(width):
                assert result.sample(x,y) == plane.sample(x,y)
    for width in [8191,8192,32768,32769]:
        for height in [1,2]:
            var writer = PngWriter(TileBounds(0,0,width,height))
            var wide = height == 2 and 8192 <= width <= 32768
            assert len(writer._above_row) == (width if wide else 0)
            assert not wide or not len(writer._fixed.prior)
    print("Passed repeated PNG scanlines and wide filter storage bounds")
