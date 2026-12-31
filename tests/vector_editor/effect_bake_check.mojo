"""One-step, reversible color bake independent of the editable mask and alpha lock."""
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_effects import (PixelEffects, PixelEffect, LayerEffects, NEGATIVE,
                                BRIGHTNESS, EXPOSURE, HUE, GRAYSCALE)
from moxi.pixel_tiles import TILE_BYTES, TileBounds
from moxi.png_writer import PngWriter
from moxi_vector.studio import Studio, LayerStyle, BakeEffects, PixelOrigin
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire


def refused(mut book: Studio, mut cold: Recovery, var data: List[UInt8]):
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var charge = book.pixel_bytes()
    var before = book.planes[0].effects
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    assert book.revision == revision and book.cursor == cursor and book.can_redo() == redo
    assert book.pixel_bytes() == charge and book.planes[0].effects == before


def main() raises:
    var cold = Recovery()
    var book = Studio()
    cold.apply(book,encode_archive(Studio(),640,16))
    cold.apply(book,pixel_wire.create(1,640,16))
    var record = pixel_wire.bake(1)
    assert len(record) == 3 and pixel_wire.staged(record)
    refused(book,cold,record.copy())
    book.begin_pixels(1)
    for i in range(10):
        book.planes[0].put(64*i,0,0x1122337F)
    book.planes[0].put(1,0,0xABCDEF00)
    assert book.commit_pixels()
    var channel = PixelChannel(640,16,False)
    channel.add_alpha(0,0,List[UInt32](length=64,fill=128))
    var mask = LayerMask(ChannelRef(channel^))
    book.set_mask(1,mask)
    assert book.change_layer(1,LayerStyle(True,False,100,alpha_locked=True))
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(EXPOSURE,-100,enabled=False))
    stack.append(PixelEffect(HUE,120))
    var fx = LayerEffects(stack)
    cold.apply(book,pixel_wire.effect_change(1,fx))
    var stale = BakeEffects(book,1)
    assert not stale.advance(book,1)
    book.move_pixels(1,PixelOrigin(25,5))
    book.undo()
    var failed = False
    try:
        _ = stale.advance(book,1)
    except:
        failed = True
    assert failed
    var before = book.pixel_bytes()
    var cursor = book.cursor
    var png = PngWriter(book.planes[0],TileBounds(0,0,640,1))
    assert png.advance(book.planes[0])
    for i in range(1,3):
        var bad = record.copy()
        bad[i] = 255
        refused(book,cold,bad^)
    var extra = record.copy()
    extra.append(0)
    refused(book,cold,extra^)
    var short = record.copy()
    _ = short.pop()
    refused(book,cold,short^)
    cold.start_record(book,record.copy())
    assert cold.pixel_reader and not cold.resume_pixels(book)
    cold.pixel_reader = None
    assert book.cursor == cursor and book.can_redo() and book.planes[0].effects == fx
    var prepared = BakeEffects(book,1)
    assert prepared.advance(book,10)
    book.pixel_budget = before+10*TILE_BYTES-1
    failed = False
    try:
        prepared^.publish(book)
    except:
        failed = True
    assert failed and book.pixel_bytes() == before and book.can_redo()
    refused(book,cold,record.copy())
    book.pixel_budget += 1
    cold.apply(book,record.copy())
    assert not book.can_redo() and before < book.pixel_bytes() < before+TILE_BYTES
    for _ in range(3):
        assert book.cursor == cursor+1 and not len(book.planes[0].effects)
        assert book.planes[0].sample(0,0) == 0xCCEEDD7F
        assert book.planes[0].sample(576,0) == 0xCCEEDD7F
        assert book.planes[0].sample(1,0) == 0xABCDEF00 and book.planes[0].mask == mask
        var baked = PngWriter(book.planes[0],TileBounds(0,0,640,1))
        assert baked.advance(book.planes[0]) and baked.output == png.output
        cold.apply(book,[UNDO_RECORD])
        assert book.cursor == cursor and book.planes[0].effects == fx and book.planes[0].mask == mask
        assert book.planes[0].sample(0,0) == 0x1122337F and book.planes[0].sample(576,0) == 0x1122337F
        cold.apply(book,[REDO_RECORD])
    cold.apply(book,[UNDO_RECORD])
    stack.replace(0,PixelEffect(BRIGHTNESS,0))
    stack.replace(2,PixelEffect(GRAYSCALE,0))
    var identity = LayerEffects(stack)
    cold.apply(book,pixel_wire.effect_change(1,identity))
    assert book.pixel_bytes() == before+identity.payload_bytes() and not book.can_redo()
    book.pixel_budget = book.pixel_bytes()
    cold.apply(book,record^)
    assert not len(book.planes[0].effects)
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].effects == identity and book.planes[0].sample(0,0) == 0x1122337F
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].effects == fx
    print("Passed staged effects bake, mask and hidden RGB, sparse undo, exact cap, stale and replay")
