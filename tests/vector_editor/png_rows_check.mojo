"""Only editable PNG rows retain hidden colors and ignore adjustments."""
from moxi.image_stream import ImageSource
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_mask import LayerMask
from moxi.pixel_effects import LayerEffects, PixelEffects, PixelEffect, NEGATIVE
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


def main() raises:
    var plane = PixelPlane(130,64,16*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x123456FF)
    plane.put(64,0,0x12345600)
    plane.put(129,63,0xABCDEF7F)
    assert plane.commit()
    var recipe = PixelEffects()
    recipe.append(PixelEffect(NEGATIVE,100))
    var channel = PixelChannel(130,64,True)
    channel.add(0,0,1)
    plane.install_mask(LayerMask(ChannelRef(channel^)))
    plane.install_effects(LayerEffects(recipe))
    plane.begin()
    plane.put(129,63,0xCCCCCCFF)
    for editable in [False,True]:
        var writer = PngWriter(TileBounds(0,0,130,64))
        var rows = EditableRows()
        var data = List[UInt8]()
        var done = False
        while not done:
            if editable:
                done = writer.advance_rows(rows,plane)
            else:
                done = writer.advance(plane)
            for byte in writer.output:
                data.append(byte)
        var result = read_png(Bytes(data^,0),3*TILE_BYTES)
        if editable:
            assert result.sample(0,0) == 0x123456FF
            assert result.sample(64,0) == 0x12345600
            assert result.sample(129,63) == 0xABCDEF7F
        else:
            assert result.sample(0,0) == 0
            assert result.sample(64,0) == 0
            assert result.sample(129,63) == 0x5432107F
    print("Passed editable and public PNG row isolation")
