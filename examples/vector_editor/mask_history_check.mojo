"""Masks share the pixel undo timeline, while painting always edits straight RGBA."""
from moxi.pixel_tiles import PixelTileSink, PixelPlane, TileBounds, TILE_BYTES
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_transform import PixelTransform, LEFT
from moxi.png_writer import PngWriter
from moxi.image_stream import ImageSource
from moxi.image_reader import read_image
from moxi_vector.studio import Studio, PixelOrigin, LayerStyle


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
    var alpha: Int
    var calls: Int

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        assert len(data) == TILE_BYTES
        self.calls += 1
        if bounds.x == 0:
            self.alpha = Int(data[3])
            assert not data[7]
        else:
            assert bounds.x == 64 and bounds.right == 65 and not data[3]


def soft() raises -> LayerMask:
    var ch = PixelChannel(65,1,False)
    var row = List[UInt32](length=64,fill=0)
    row[0] = 128
    ch.add_alpha(0,0,row)
    return LayerMask(ChannelRef(ch^))


def picture(mut book: Studio) raises:
    book.add_pixel_layer(65,1)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xFF22117F)
    book.planes[0].put(1,0,0xABCDEF00)
    book.planes[0].put(64,0,0x112233FF)
    assert book.commit_pixels()


def reject(mut book: Studio, layer: Int, mask: LayerMask) raises:
    var before = book.revision
    var held = book.pixel_bytes()
    var redo = book.can_redo()
    var failed = False
    try:
        book.set_mask(layer,mask)
    except:
        failed = True
    assert failed and before == book.revision
    assert book.pixel_bytes() == held and book.can_redo() == redo


def display() raises:
    var book = Studio()
    picture(book)
    book.planes[0].presented()
    book.set_mask(1,soft())
    var sink = Display(-1,0)
    assert not book.planes[0].visit_updates(sink,0,0,65,1)
    book.planes[0].visit_tiles(sink,0,0,65,1)
    assert sink.alpha == 64 and sink.calls == 2
    book.planes[0].presented()
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xFF2211FF)
    assert book.planes[0].visit_updates(sink,0,0,65,1)
    assert sink.alpha == 128 and sink.calls == 3
    book.planes[0].visit_tiles(sink,0,0,65,1,False)
    assert sink.alpha == 64 and sink.calls == 5
    var writer = PngWriter(book.planes[0],TileBounds(0,0,65,1))
    assert writer.advance(book.planes[0])
    var image = read_image(Bytes(writer.output.copy(),0),2*TILE_BYTES)
    assert image.sample(0,0) == 0xFF221140
    assert not image.sample(1,0) and not image.sample(64,0)
    assert book.commit_pixels()
    var bounds = TileBounds(65,1,0,0)
    for key in book.planes[0].stored_keys():
        book.planes[0].include_visible(key,bounds)
    assert bounds.x == 0 and bounds.right == 1
    book.undo()
    assert book.planes[0].sample(0,0) == 0xFF22117F
    assert book.planes[0].sample(1,0) == 0xABCDEF00
    assert book.planes[0].sample(64,0) == 0x112233FF
    book.undo()
    assert not book.planes[0].tracks_updates() and not book.planes[0].mask.present()
    book.redo()
    book.redo()
    assert book.planes[0].mask.enabled and book.planes[0].sample(0,0) == 0xFF2211FF


def timeline() raises:
    var book = Studio()
    picture(book)
    var mask = soft()
    var base = book.pixel_bytes()
    book.set_mask(1,mask)
    var size = base+4096
    assert book.pixel_bytes() == size
    var bypass = LayerMask(mask.channel,False)
    book.set_mask(1,bypass)
    assert book.pixel_bytes() == size and not book.planes[0].mask.enabled
    book.move_pixels(1,PixelOrigin(-5,11))
    book.duplicate_pixels(1)
    assert book.planes[1].mask == bypass and book.pixel_bytes() == 2*size
    assert book.layers[2].origin == PixelOrigin(-5,11)
    book.set_mask(2,mask)
    assert book.planes[0].mask == bypass and book.planes[1].mask == mask
    book.set_mask(1,LayerMask())
    assert not book.planes[0].mask.present() and book.parked_bytes == 4096
    book.set_mask(1,soft())
    assert book.pixel_bytes() == 2*size+4096
    for _ in range(7):
        book.undo()
        assert book.pixel_bytes() == 2*size+4096
    assert not book.planes[0].mask.present() and book.pixel_count == 1
    for _ in range(7):
        book.redo()
        assert book.pixel_bytes() == 2*size+4096
    assert book.planes[0].mask.enabled and book.planes[1].mask == mask
    for _ in range(6):
        book.undo()
    assert book.planes[0].mask == mask and book.can_redo()
    book.move_pixels(1,PixelOrigin(0,-1))
    assert book.pixel_bytes() == size and not book.parked_bytes and not book.can_redo()
    assert len(book.parked_masks) == 1 and len(book.planes) == 1
    var copy = PixelPlane(65,1,TILE_BYTES)
    assert copy.copy_masked_tile(book.planes[0],0,0,List[UInt8]())
    book.place_pixel_copy(1,copy^)
    assert book.planes[1].mask == mask and book.pixel_bytes() == size+TILE_BYTES+4096


def budget() raises:
    var book = Studio()
    book.pixel_budget = 2*TILE_BYTES+4096
    picture(book)
    var mask = soft()
    reject(book,0,mask)
    reject(book,1,LayerMask(ChannelRef(PixelChannel(64,1,False))))
    book.begin_pixels(1)
    reject(book,1,mask)
    book.cancel_pixels()
    book.set_mask(1,mask)
    assert book.pixel_bytes() == book.pixel_budget
    reject(book,1,mask)
    reject(book,1,soft())
    book.set_mask(1,LayerMask(mask.channel,False))
    var failed = False
    try:
        _ = PixelTransform(book.planes[0],LEFT,book.pixel_budget)
    except:
        failed = True
    assert failed
    book.set_mask(1,LayerMask())
    assert book.pixel_bytes() == book.pixel_budget
    book.undo()
    book.undo()
    book.undo()
    reject(book,1,soft())
    assert book.can_redo()
    assert book.change_layer(1,LayerStyle(True,True,100))
    assert book.pixel_bytes() == 2*TILE_BYTES and not book.can_redo()
    reject(book,1,mask)


def main() raises:
    display()
    timeline()
    budget()
    print("Layer mask rendering, PNG, source preservation, copy, history, redo truncation and budgets passed")
