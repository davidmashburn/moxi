"""Replay and save a masked layer whose bounds are independent of its contents."""
import moxi.pixel_transform as turns
from moxi.pixel_tiles import MAX_SIDE, TILE_BYTES, TileBounds
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, NEGATIVE
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio, PixelOrigin
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import base
import pixel_wire


def refused(mut book: Studio, mut cold: Recovery, var data: List[UInt8]):
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var charge = book.pixel_bytes()
    var origin = book.layers[1].origin
    var mask = book.planes[0].mask
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    assert book.cursor == cursor and book.revision == revision and book.can_redo() == redo
    assert book.pixel_bytes() == charge and book.layers[1].origin == origin and book.planes[0].mask == mask


def check_result(book: Studio) raises:
    assert book.layers[1].origin == PixelOrigin(0,0)
    ref plane = book.planes[0]
    assert plane.width == 780 and plane.height == 160
    assert plane.mask.channel.base and not plane.mask.enabled and len(plane.effects) == 1
    assert plane.mask.channel.coverage(80,0,0) == 0
    assert plane.mask.channel.coverage(1,0,0) == 255
    assert not plane.sample(1,0)
    for i in range(10):
        assert plane.sample(17+i*64,0) == 0xAC017F00 | UInt32(i)
    assert not plane.sample(17,159)


def main() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(Studio(),780,160))
    cold.apply(book,pixel_wire.create(1,640,78))
    var origin = PixelOrigin(17,-11)
    book.move_pixels(1,origin)
    book.begin_pixels(1)
    book.planes[0].put(0,10,0xFFFFFFFF)
    for i in range(10):
        book.planes[0].put(i*64,11,0xAC017F00 | UInt32(i))
    assert book.commit_pixels()
    var channel = PixelChannel(640,78,False)
    channel.add(0,11,UInt64(1)<<63)
    var hidden = LayerMask(ChannelRef(channel^),False).inverted()
    book.set_mask(1,hidden)
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    book.set_effects(1,LayerEffects(stack),book.revision)
    var box = TileBounds(-17,11,763,171)
    var op = turns.PixelTransform(book.planes[0],turns.BOUNDARY,1<<20,box)
    var record = pixel_wire.transform(1,op)
    assert len(record) == 16 and record[3] == UInt8(turns.BOUNDARY)
    var cursor = book.cursor
    var before = book.pixel_bytes()
    var limit = book.pixel_budget
    book.pixel_budget = before+10*TILE_BYTES+512+book.planes[0].effects.payload_bytes()-1
    refused(book,cold,record.copy())
    book.pixel_budget += 1
    cold.start_record(book,record.copy())
    assert not cold.resume_pixels(book)
    assert book.cursor == cursor and book.pixel_bytes() == before and book.planes[0].mask == hidden
    cold.pixel_reader = None
    cold.apply(book,record.copy())
    assert book.cursor == cursor+1 and book.pixel_bytes() == book.pixel_budget
    check_result(book)
    book.pixel_budget = limit
    var saved = Studio()
    var reader = Recovery()
    reader.apply(saved,encode_archive(Studio(),780,160))
    reader.apply(saved,base.manifest(book))
    var writer = base.CopyCursor()
    while reader.prefix.pending():
        var block = writer.next_pixels(book)
        assert len(block) > 0
        reader.apply(saved,block^)
    assert not saved.cursor and not len(writer.next_pixels(book))
    check_result(saved)
    cold.apply(book,[UNDO_RECORD])
    assert book.cursor == cursor and book.layers[1].origin == origin and book.planes[0].mask == hidden
    assert book.planes[0].sample(0,10) == 0xFFFFFFFF
    for i in range(9):
        var bad = record.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[2] = 0
        elif i == 3:
            bad[3] = turns.CROP
        elif i == 4:
            for j in range(3):
                bad[10+j] = 0
        else:
            bad[6+(i-5)*3] = 255
        refused(book,cold,bad^)
    cold.apply(book,[REDO_RECORD])
    check_result(book)
    cold.apply(book,[UNDO_RECORD])
    cold.start_record(book,record.copy())
    assert not cold.resume_pixels(book)
    book.move_pixels(1,PixelOrigin(-MAX_SIDE,0))
    var failed = False
    try:
        _ = cold.resume_pixels(book)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    refused(book,cold,record^)
    assert book.planes[0].mask == hidden and book.planes[0].width == 640
    print("Passed layer frame recovery, origin and mask undo, exact budget, cold copy, stale and malformed records")
