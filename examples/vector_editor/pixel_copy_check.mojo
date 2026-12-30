"""Mixed, history-free drawings survive block boundaries and reject torn copies."""
from moxi.pixel_tiles import TILE_BYTES
from moxi.compositing import BlendMode
from moxi_vector.studio import Studio, LayerStyle, Mark, PixelOrigin
from moxi_vector.ink import InkVertex
from moxi_vector.archive import encode_archive
from recovery import Recovery
import base
import pixel_wire


def refuse(mut book: Studio, mut reader: Recovery, var data: List[UInt8]):
    var payload = book.pixel_bytes()
    var count = len(book.layers)
    var remaining = reader.base_remaining
    var rejected = False
    try:
        reader.apply(book,data^)
    except:
        rejected = True
    assert rejected and book.pixel_bytes() == payload and len(book.layers) == count
    assert reader.base_remaining == remaining and not book.cursor


def check_empty() raises:
    var source = Studio()
    source.add_pixel_layer(17,130)
    var writer = base.CopyCursor()
    assert not len(writer.next_pixels(source))
    var reader = Recovery()
    var book = Studio()
    reader.apply(book,encode_archive(Studio(),17,130))
    assert base.manifest(source)[1] == pixel_wire.SRGB8_V1
    reader.apply(book,base.manifest(source))
    assert not reader.prefix.pending() and not reader.base_remaining
    assert book.current_layer == 1 and book.pixel_editable(1)
    assert book.planes[0].height == 130 and not book.pixel_bytes()


def check_copy() raises:
    var source = Studio()
    source.append_mark(Mark([InkVertex(2,3,1)],0xFF008080,0))
    source.add_pixel_layer(1025,2)
    source.begin_pixels(1)
    for x in range(0,1025,64):
        source.planes[0].put(x,1,UInt32(0xABCDEF00+x//64))
    assert source.commit_pixels()
    source.move_pixels(1,PixelOrigin(-17,21))
    var locked = LayerStyle(False,True,42,BlendMode.MULTIPLY,alpha_locked=True)
    assert source.change_layer(1,locked)
    source.add_pixel_layer(64,64)
    source.add_pixel_layer(65,65)
    source.begin_pixels(3)
    source.planes[2].put(64,64,0xFFFFFFFF)
    assert source.commit_pixels()
    source.move_pixels(3,PixelOrigin(19,-27))
    assert source.move_layer(3,0)
    var header = base.manifest(source)
    var reader = Recovery()
    var book = Studio()
    reader.apply(book,encode_archive(Studio(),1025,65))
    assert header[1] == base.WITH_ORIGINS
    for i in [1,2,3,4,12,15,19,23,24]:
        var bad = header.copy()
        bad[i] = 1 if i == 24 else 0
        if i == 4:
            bad[5] = 0
        if i == 12 or i == 15 or i == 19 or i == 23:
            bad[i] = 255
        refuse(book,reader,bad^)
    book.pixel_budget = 17*TILE_BYTES
    refuse(book,reader,header.copy())
    book.pixel_budget = 20*TILE_BYTES
    reader.apply(book,header^)
    assert book.pixel_count == 3 and book.order.at(0) == 3
    for i in range(4):
        assert book.layers[i].origin == source.layers[i].origin
    assert book.layers[1].style == locked and book.current_layer == source.current_layer
    assert reader.prefix.pending() and reader.base_remaining == 1
    var writer = base.CopyCursor()
    writer.slot = 0
    var first = writer.next_pixels(source)
    var second = writer.next_pixels(source)
    var third = writer.next_pixels(source)
    var last = writer.next_pixels(source)
    assert first[3] == pixel_wire.TILES_PER_BLOCK and second[3] == first[3]
    assert third[3] == 1 and last[2] == 3 and not len(writer.next_pixels(source))
    var marks = writer.next_block(source)
    refuse(book,reader,marks.copy())
    refuse(book,reader,last.copy())
    for n in range(len(first)):
        var short = first.copy()
        while len(short) > n:
            _ = short.pop()
        refuse(book,reader,short^)
    reader.apply(book,first.copy())
    # Reusing a tile from an earlier block with different bytes is still invalid.
    first[pixel_wire.HEADER+pixel_wire.TILE_HEADER+pixel_wire.RUN_HEADER] ^= 1
    refuse(book,reader,first^)
    assert reader.prefix.counts[1] == 9
    reader.apply(book,second^)
    reader.apply(book,third^)
    assert reader.prefix.pending() and reader.prefix.layer == 3
    reader.apply(book,last^)
    assert not reader.prefix.pending() and book.pixel_bytes() == 18*TILE_BYTES
    var invalid = marks.copy()
    invalid[base.BLOCK_HEADER+1] = 1
    refuse(book,reader,invalid^)
    assert not len(book.marks)
    reader.apply(book,marks^)
    assert not reader.base_remaining and len(book.marks) == 1
    assert not book.cursor and not book.can_redo()
    for x in range(0,1025,64):
        assert book.planes[0].sample(x,1) == source.planes[0].sample(x,1)
    assert book.planes[2].sample(64,64) == 0xFFFFFFFF
    assert not book.planes[1].tile_count()
    book.begin_pixels(3)
    book.planes[2].put(64,64,0)
    assert book.commit_pixels()
    book.undo()
    assert book.planes[2].sample(64,64) == 0xFFFFFFFF and not book.cursor
    book.redo()
    assert not book.planes[2].sample(64,64)


def main() raises:
    check_empty()
    check_copy()
    print("Passed mixed history-free copy, malformed headers, torn blocks and post-copy edits")
