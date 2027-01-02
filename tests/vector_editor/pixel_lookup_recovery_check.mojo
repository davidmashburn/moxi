"""Check bounded replay of both RGB table formats and exact patch fallback."""
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, LEVELS
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio
from recovery import Recovery
import pixel_wire


comptime TILES = 56
comptime WIDTH = TILE_SIDE*(TILES-1)+3


def rejects(mut book: Studio, mut cold: Recovery, var data: List[UInt8]) raises:
    var revision = book.revision
    var size = book.pixel_bytes()
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    assert book.revision == revision and book.can_redo() and book.pixel_target == -1
    assert book.pixel_bytes() == size and book.planes[0].sample(0,0) == 0x80A0C0FF


def run(split: Bool) raises:
    var source = PixelPlane(WIDTH,3,TILES*TILE_BYTES)
    source.begin()
    for x in range(WIDTH):
        source.put(x,0,0x80A0C0FF)
        source.put(x,1,0x60708080)
        source.put(x,2,0xFEFEFE00)
    source.install_initial()
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,WIDTH,3))
    cold.apply(book,pixel_wire.place(source,1))
    book.layers[1].style.alpha_locked = True
    book.begin_pixels(1)
    var levels = PixelLevels()
    levels.red = LevelRange(0,255,100,255,0)
    var edit = PixelAdjustment(book.planes[0],LEVELS if split else NEGATIVE,0 if split else 100,levels=levels)
    assert edit.advance(book.planes[0],TILES)
    var size = 772 if split else 260
    var failed = False
    try:
        var short = pixel_wire.PatchWriter(book,size-1)
        short.prefer_command(book,edit)
    except:
        failed = True
    assert failed
    var writer = pixel_wire.PatchWriter(book,size)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    assert len(data) == size and data[0] == 105 and data[1] == 1 and data[2] == 1
    assert Int(data[3]) == (3 if split else 1)
    for i in range(size-4):
        assert Int(data[4+i]) == (i%256 if split and i < 512 else 255-i%256)
    assert book.commit_pixels()
    book.undo()
    assert book.can_redo()
    for i in range(7):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[2] = 0
        elif i == 3:
            bad[3] = 2
        elif i == 4:
            bad[1] = 0
        elif i == 5:
            while len(bad) > (260 if split else 3):
                _ = bad.pop()
        else:
            for j in range(4,len(bad)):
                bad[j] = UInt8((j-4)%256)
        rejects(book,cold,bad^)
    book.pixel_budget = book.pixel_bytes()+(TILES-1)*TILE_BYTES
    rejects(book,cold,data.copy())
    book.pixel_budget += TILE_BYTES
    cold.start_record(book,data^)
    for i in range(TILES//pixel_wire.TILES_PER_BLOCK-1):
        assert not cold.resume_pixels(book)
        assert book.can_redo() and book.planes[0].sample(i*TILE_SIDE,0) == 0x80A0C0FF
    assert cold.resume_pixels(book)
    assert not book.can_redo()
    var invert = UInt32(0xFF000000) if split else UInt32(0xFFFFFF00)
    for x in range(WIDTH):
        for y in range(3):
            var before = source.sample(x,y)
            assert book.planes[0].sample(x,y) == (before ^ invert if y != 2 else before)
    book.undo()
    assert book.planes[0].sample(WIDTH-1,0) == 0x80A0C0FF
    book.redo()
    assert book.planes[0].sample(WIDTH-1,0) == (0x80A0C0FF ^ invert)
    book.undo()
    book.pixel_budget += TILES*TILE_BYTES

    # Even a selection touching every tile must retain exact coverage.
    book.begin_pixels(1,PixelMarquee(0.5,0,WIDTH,3,False,False))
    var partial = PixelAdjustment(book.planes[0],NEGATIVE,100)
    assert partial.advance(book.planes[0],TILES)
    var selected = pixel_wire.PatchWriter(book)
    selected.prefer_command(book,partial)
    assert selected.advance(book,TILES)
    var patch = selected.finish(book)
    assert patch[0] == pixel_wire.PATCH
    var edge = book.planes[0].sample(0,1)
    book.cancel_pixels()
    cold.apply(book,patch^)
    assert book.planes[0].sample(0,1) == edge and edge != 0x9F8F7F80 and edge != 0x60708080
    assert book.planes[0].sample(1,1) == 0x9F8F7F80


def main() raises:
    run(False)
    run(True)
    print("Shared and split RGB lookup replay, truncation, lock, budget, redo and feathered fallback passed")
