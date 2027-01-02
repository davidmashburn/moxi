"""A whole-layer removal is replayable without storing its changed pixels."""
from moxi.pixel_adjustment import PixelAdjustment, COLOR_TO_ALPHA
from moxi.pixel_color_to_alpha import ColorToAlpha
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio
from recovery import Recovery
import pixel_wire


comptime TILES = pixel_wire.TILES_PER_BLOCK+2
comptime WIDTH = (TILES-1)*TILE_SIDE+3
comptime HEIGHT = 9


def make_source() raises -> PixelPlane:
    var source = PixelPlane(WIDTH,HEIGHT,TILES*TILE_BYTES)
    source.begin()
    for x in range(WIDTH):
        source.put(x,0,0x80A0C0FF)
        source.put(x,1,0x60708080)
        source.put(x,2,0xFEFEFE00)
        source.put(x,3,0xFFFFFFFF)
        source.put(x,4,0x7DA0C207)
    source.install_initial()
    return source^


def rejects(mut book: Studio, mut cold: Recovery, var data: List[UInt8]) raises:
    var revision = book.revision
    var size = book.pixel_bytes()
    var redo = book.can_redo()
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    assert book.revision == revision and book.can_redo() == redo and book.pixel_target == -1
    assert book.pixel_bytes() == size and book.planes[0].sample(0,0) == 0x80A0C0FF


def main() raises:
    var source = make_source()
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,WIDTH,HEIGHT))
    cold.apply(book,pixel_wire.place(source,1))
    var spec = ColorToAlpha(0x80A0C0FF,4,130)
    book.begin_pixels(1)
    var edit = PixelAdjustment(book.planes[0],COLOR_TO_ALPHA,0,removal=spec)
    assert not edit.advance(book.planes[0],1)
    assert not edit.finished_removal(book.planes[0])
    assert edit.advance(book.planes[0],TILES)
    var failed = False
    try:
        var short = pixel_wire.PatchWriter(book,pixel_wire.REMOVAL_BYTES-1)
        short.prefer_command(book,edit)
    except:
        failed = True
    assert failed
    var writer = pixel_wire.PatchWriter(book,pixel_wire.REMOVAL_BYTES)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    var expected: List[UInt8] = [103,1,1,192,160,128,4,130]
    assert data == expected
    assert book.commit_pixels()
    book.undo()
    assert book.can_redo()
    var revision = book.revision
    var reader = pixel_wire.LayerReader(book,data.copy())
    assert not reader.advance(book)
    failed = False
    try:
        reader.publish(book)
    except:
        failed = True
    assert failed and book.revision == revision and book.can_redo()
    assert reader.advance(book)
    book.redo()
    book.undo()
    failed = False
    try:
        reader.publish(book)
    except:
        failed = True
    assert failed and book.can_redo()

    for i in range(5):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[2] = 0
        elif i == 3:
            bad[6] = bad[7]
        else:
            bad[1] = 0
        rejects(book,cold,bad^)
    book.layers[1].style.alpha_locked = True
    rejects(book,cold,data.copy())
    book.layers[1].style.alpha_locked = False
    book.pixel_budget = book.pixel_bytes()+(TILES-1)*TILE_BYTES
    rejects(book,cold,data.copy())
    book.pixel_budget += TILE_BYTES
    cold.start_record(book,data^)
    assert not cold.resume_pixels(book)
    assert book.can_redo() and book.planes[0].sample(0,0) == 0x80A0C0FF
    assert cold.resume_pixels(book)
    assert not book.can_redo()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            assert book.planes[0].sample(x,y) == spec.apply(source.sample(x,y),255)
    book.undo()
    assert book.planes[0].sample(WIDTH-1,0) == 0x80A0C0FF
    book.redo()
    assert book.planes[0].sample(WIDTH-1,0) == 0x80A0C000

    # A partial selection must retain exact coverage without a live marquee.
    book.undo()
    book.begin_pixels(1,PixelMarquee(0,0,0.5,1,False,False))
    var half = PixelAdjustment(book.planes[0],COLOR_TO_ALPHA,0,removal=spec)
    assert half.advance(book.planes[0],TILES)
    var selected = pixel_wire.PatchWriter(book)
    selected.prefer_command(book,half)
    assert selected.advance(book,1)
    var patch = selected.finish(book)
    assert patch[0] == pixel_wire.PATCH
    book.cancel_pixels()
    cold.apply(book,patch^)
    assert book.planes[0].sample(0,0) == 0x80A0C07F
    assert book.planes[0].sample(1,0) == 0x80A0C0FF
    print("Whole-layer color removal, staged replay, invalid records and selection fallback passed")
