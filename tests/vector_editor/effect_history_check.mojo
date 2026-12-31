"""Project layer effects without changing samples, spatial edits or mask coverage."""
from moxi.pixel_effects import PixelEffects, PixelEffect, LayerEffects, NEGATIVE, EXPOSURE, EFFECT_BYTES
from moxi.pixel_tiles import PixelTileSink, TileBounds, TILE_BYTES
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_transform import PixelTransform, FLIP_X
from moxi.png_writer import PngWriter
from moxi.image_stream import ImageSource
from moxi.image_reader import read_image
from moxi_vector.studio import Studio, PixelOrigin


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


@fieldwise_init
struct Display(PixelTileSink):
    var color: UInt32
    var calls: Int

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        assert len(data) == TILE_BYTES
        self.calls += 1
        self.color = 0
        for i in range(4):
            self.color = (self.color << 8) | UInt32(data[i])
        assert data[4] == 0xAB and data[7] == 0


def reject(mut book: Studio, effects: LayerEffects, revision: UInt64, layer: Int = 1) raises:
    var before = book.revision
    var used = book.pixel_bytes()
    var redo = book.can_redo()
    var failed = False
    try:
        book.set_effects(layer,effects,revision)
    except:
        failed = True
    assert failed and before == book.revision
    assert book.pixel_bytes() == used and book.can_redo() == redo


def main() raises:
    var book = Studio()
    book.add_pixel_layer(65,1)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xFF22117F)
    book.planes[0].put(1,0,0xABCDEF00)
    assert book.commit_pixels()
    var ch = PixelChannel(65,1,False)
    var row = List[UInt32](length=64,fill=0)
    row[0] = 128
    ch.add_alpha(0,0,row)
    book.set_mask(1,LayerMask(ChannelRef(ch^)))
    var base = book.pixel_bytes()
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    var effect = LayerEffects(stack)
    stack.append(PixelEffect(EXPOSURE,-100))
    var second = LayerEffects(stack)
    assert len(effect) == 1 and len(second) == 2
    assert effect == LayerEffects(effect.recipe())
    reject(book,effect,book.revision-1)
    reject(book,effect,book.revision,0)
    book.planes[0].presented()
    book.set_effects(1,effect,book.revision)
    reject(book,effect,book.revision)
    assert book.pixel_bytes() == base+EFFECT_BYTES
    var display = Display(0,0)
    assert not book.planes[0].visit_updates(display,0,0,65,1)
    book.planes[0].visit_tiles(display,0,0,65,1)
    assert display.calls == 1 and display.color == 0x00DDEE40
    var preview = Display(0,0)
    book.planes[0].visit_tiles(preview,0,0,65,1,True,LayerEffects())
    assert preview.color == 0xFF221140
    book.planes[0].visit_tiles(preview,0,0,1,1,True,second)
    assert preview.color == second.apply(0xFF221140)
    book.planes[0].visit_tiles(preview,0,0,65,1,False,LayerEffects())
    assert preview.color == display.color and book.planes[0].effects == effect
    book.planes[0].presented()
    book.begin_pixels(1)
    reject(book,second,book.revision)
    book.planes[0].put(0,0,0x667788FF)
    assert book.planes[0].visit_updates(display,0,0,65,1)
    assert display.calls == 2 and display.color == 0x99887780
    var png = PngWriter(book.planes[0],TileBounds(0,0,65,1))
    assert png.advance(book.planes[0])
    var image = read_image(Bytes(png.output.copy(),0),2*TILE_BYTES)
    assert image.sample(0,0) == 0x00DDEE40 and image.sample(1,0) == 0
    assert book.commit_pixels()
    # The undone stroke still owns its delta until the next divergent edit.
    var retained = book.pixel_bytes()
    assert retained > base+EFFECT_BYTES
    book.undo()
    assert book.planes[0].sample(0,0) == 0xFF22117F
    assert book.planes[0].sample(1,0) == 0xABCDEF00
    book.undo()
    assert not len(book.planes[0].effects) and book.pixel_bytes() == retained
    assert not book.planes[0].tracks_updates()
    book.redo()
    assert book.planes[0].effects == effect
    book.set_effects(1,second,book.revision)
    assert not book.can_redo() and book.pixel_bytes() == base+2*EFFECT_BYTES
    book.undo()
    var limit = book.pixel_budget
    book.pixel_budget = book.pixel_bytes()+EFFECT_BYTES-1
    reject(book,second,book.revision)
    book.pixel_budget = limit
    book.duplicate_pixels(1)
    assert book.planes[1].effects == effect and book.effect_cursor == 1
    assert len(book.parked_effects) == 1
    book.set_effects(2,LayerEffects(),book.revision)
    assert not len(book.planes[1].effects) and book.planes[0].effects == effect
    book.undo()
    book.undo()
    book.redo()
    assert book.planes[1].effects == effect
    var flip = PixelTransform(book.planes[1],FLIP_X,limit-book.pixel_bytes())
    while not flip.advance(book.planes[1],1):
        pass
    assert flip.result.effects == effect
    book.replace_pixels(2,flip^.finish(),PixelOrigin(0,0))
    assert book.planes[1].sample(64,0) == 0xFF22117F
    assert book.planes[1].effects == effect
    book.undo()
    assert book.planes[1].effects == effect and book.planes[1].sample(0,0) == 0xFF22117F
    book.redo()
    assert book.planes[1].sample(64,0) == 0xFF22117F
    print("Passed layer effect coverage, active tiles, PNG, memory refusal, history, duplicate and flip")
