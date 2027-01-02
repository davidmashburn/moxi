"""Whole-layer filters use bounded replay against the original, even across batches."""
from std.collections import List
from moxi.pixel_adjustment import PixelAdjustment, BLUR, SHARPEN
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio
from recovery import Recovery
import pixel_wire


comptime WIDTH = 30*TILE_SIDE+3
comptime HEIGHT = 7


def rejects(mut book: Studio, mut cold: Recovery, var data: List[UInt8]) raises:
    var revision = book.revision
    var size = book.pixel_bytes()
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader and book.can_redo()
    assert book.revision == revision and book.pixel_target == -1
    assert book.pixel_bytes() == size and not book.planes[0].sample(TILE_SIDE,0)


def run(mode: UInt8, locked: Bool) raises:
    var book = Studio()
    var cold = Recovery()
    var source = PixelPlane(WIDTH,HEIGHT,31*TILE_BYTES)
    source.begin()
    # Half the tiles are missing. Blur can reach them from either side.
    for x in range(0,WIDTH,2*TILE_SIDE):
        for y in range(HEIGHT):
            source.put(x,y,0x803060FF)
            source.put(x+1,y,0xFFFEFE00)
            source.put(min(x+TILE_SIDE-1,WIDTH-1),y,0x20D0C080)
            source.put(x+2,y,0x20508080)
    source.install_initial()
    cold.apply(book,encode_archive(book,WIDTH,HEIGHT))
    cold.apply(book,pixel_wire.place(source,1))
    book.layers[1].style.alpha_locked = locked
    book.begin_pixels(1)
    var kind = SHARPEN if mode == 3 else BLUR
    var amount = 200 if kind == SHARPEN else 16
    var edit = PixelAdjustment(book.planes[0],kind,amount,gaussian=mode == 2)
    assert not edit.advance(book.planes[0],1)
    assert not edit.finished_filter(book.planes[0])
    while not edit.advance(book.planes[0],3):
        assert not edit.finished_filter(book.planes[0])
    assert edit.finished_filter(book.planes[0])
    var count = book.planes[0].pending_count()
    assert count > pixel_wire.TILES_PER_BLOCK
    var expected = List[UInt32]()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            expected.append(book.planes[0].sample(x,y))
    assert Bool(expected[TILE_SIDE]) == (kind == BLUR and not locked)
    var delta = pixel_wire.PatchWriter(book)
    assert delta.advance(book,count)
    var bytes = len(delta.finish(book))
    var writer = pixel_wire.PatchWriter(book,7)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    assert len(data) == 7 and data[0] == 109 and data[1] == 1 and data[2] == 1
    assert data[3] == mode and Int(data[4]) == amount and data[5] == UInt8(locked) and not data[6]
    assert book.commit_pixels()
    assert not edit.finished_filter(book.planes[0])
    book.undo()
    for i in range(9):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[1] = 0
        elif i == 3:
            bad[2] = 255
        elif i == 4:
            bad[3] = 4
        elif i == 5:
            bad[4] = 0
        elif i == 6:
            bad[4] += 1
        elif i == 7:
            bad[5] ^= 1
        else:
            bad[6] = 1
        rejects(book,cold,bad^)

    # An allocation failure after sealing earlier blocks must retain redo.
    var budget = book.pixel_budget
    book.pixel_budget = book.pixel_bytes()+(count-1)*TILE_BYTES
    rejects(book,cold,data.copy())
    book.pixel_budget += TILE_BYTES
    cold.start_record(book,data^)
    assert not cold.resume_pixels(book)
    while not cold.resume_pixels(book):
        assert book.can_redo() and book.planes[0].sample(0,0) == source.sample(0,0)
    book.pixel_budget = budget
    assert not book.can_redo()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            assert book.planes[0].sample(x,y) == expected[y*WIDTH+x]
    book.undo()
    assert book.planes[0].sample(0,0) == source.sample(0,0)
    book.redo()
    assert book.planes[0].sample(0,0) == expected[0]
    book.undo()

    book.begin_pixels(1,PixelMarquee(0.5,0,WIDTH,HEIGHT,False,False))
    var partial = PixelAdjustment(book.planes[0],kind,amount,gaussian=mode == 2)
    assert partial.advance(book.planes[0],100)
    assert not partial.finished_filter(book.planes[0])
    var selected = pixel_wire.PatchWriter(book)
    selected.prefer_command(book,partial)
    assert selected.advance(book,100)
    var patch = selected.finish(book)
    assert patch[0] == pixel_wire.PATCH
    var edge = book.planes[0].sample(0,0)
    assert edge != expected[0]
    book.cancel_pixels()
    cold.apply(book,patch^)
    assert book.planes[0].sample(0,0) == edge
    print("filter",mode,"locked",locked,"changed tiles",count,"patch bytes",bytes,"command bytes",7)


def main() raises:
    for mode in range(1,4):
        run(UInt8(mode),False)
        run(UInt8(mode),True)
    print("Sparse box, Gaussian and sharpen recovery, lock, budget, redo and feathered fallback passed")
