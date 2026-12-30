"""Check bounded output against committed samples and an independent reader."""
from std.sys import argv
from moxi.pixel_tiles import PixelPlane, TileBounds, TILE_BYTES, MAX_SIDE
from moxi.image_stream import ImageSource
from moxi.image_reader import read_image
from moxi.png_writer import PngWriter


@fieldwise_init
struct Bytes(ImageSource):
    var data: List[UInt8]
    var at: Int

    def read(mut self, dest: Span[UInt8, MutAnyOrigin]) raises -> Int:
        var n = min(len(dest),len(self.data)-self.at)
        for i in range(n):
            dest[i] = self.data[self.at+i]
        self.at += n
        return n


def verify(plane: PixelPlane, area: TileBounds, path: String) raises -> Int:
    var writer = PngWriter(plane,area)
    var data = List[UInt8]()
    var done = False
    while not done:
        done = writer.advance(plane)
        assert 0 < len(writer.output) <= 8192+128
        for byte in writer.output:
            data.append(byte)
    assert writer.advance(plane) and not len(writer.output)
    if path:
        with open(path,"w") as output:
            output.write_bytes(data[:])
    var size = len(data)
    var result = read_image(Bytes(data^,0),65*TILE_BYTES)
    assert result.width == area.right-area.x and result.height == area.bottom-area.y
    for y in range(result.height):
        for x in range(result.width):
            var rgba = plane.sample(area.x+x,area.y+y,False)
            assert result.sample(x,y) == (rgba if rgba & 255 else UInt32(0))
    return size


def main() raises:
    var args = argv()
    var p = PixelPlane(MAX_SIDE,MAX_SIDE,1024*TILE_BYTES)
    var x0 = MAX_SIDE-4101
    var y0 = MAX_SIDE-12
    var area = TileBounds(x0,y0,MAX_SIDE,MAX_SIDE)
    var rejected = False
    try:
        _ = PngWriter(p,TileBounds(x0,y0,MAX_SIDE+1,MAX_SIDE))
    except:
        rejected = True
    assert rejected
    assert verify(p,area,"") < 3200
    p.begin()
    var seed = UInt32(1)
    for y in range(12):
        for x in range(4101):
            seed = seed*1664525+1013904223
            var value = seed if y%3 == 1 else UInt32(0xF9A8207F)
            if y%3 == 2:
                value = UInt32(0xABCDEF00)
            p.put(x0+x,y0+y,value)
    assert p.commit()
    p.begin()
    p.put(x0,y0,0x01020304)
    var size = verify(p,area,args[1])
    assert 65000 < size < 74000
    _ = verify(p,TileBounds(x0+3,y0+1,x0+4,y0+2),"")
    _ = verify(p,TileBounds(x0+7,y0+1,x0+139,y0+7),"")
    p.cancel()
    p.begin()
    for n in range(1,260):
        for x in range(n):
            p.put(x,n,0x3DDEFF10)
    assert p.commit()
    _ = verify(p,TileBounds(0,0,260,260),"")
    print("Passed incremental PNG crop, noise, run lengths, alpha scrubbing and preview isolation")
