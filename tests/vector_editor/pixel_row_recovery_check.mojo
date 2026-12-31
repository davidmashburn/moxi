"""Full-height tiles and short edge tiles through the recovery entry points."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio
from recovery import Recovery
import pixel_wire


def fail_last(mut cold: Recovery, mut book: Studio, data: List[UInt8]) raises:
    var cursor = book.cursor
    var revision = book.revision
    var redo = book.can_redo()
    var payload = book.pixel_bytes()
    for i in range(3):
        var bad = data.copy()
        if not i:
            bad[len(bad)-5] |= 32  # reserved height bit in final run
        elif i == 1:
            bad[len(bad)-9] = 0  # remove tile flag, leaving an invalid width
        else:
            _ = bad.pop()
        var failed = False
        try:
            cold.apply(book,bad^)
        except:
            failed = True
        assert failed and not cold.pixel_reader
        assert book.cursor == cursor and book.revision == revision and book.pixel_target == -1
        assert book.can_redo() == redo and book.pixel_bytes() == payload


def round_trip(tiles: Int, height: Int) raises:
    var width = tiles*64-3
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,Float64(width),Float64(height)))
    cold.apply(book,pixel_wire.create(1,width,height))
    book.begin_pixels(1)
    for y in range(height):
        for x in range(width):
            book.planes[0].put(x,y,UInt32(0x22446600+x//64))
    var size = pixel_wire.HEADER+tiles*14
    var writer = pixel_wire.PatchWriter(book,size)
    while not writer.advance(book,1):
        pass
    var patch = writer.finish(book)
    assert len(patch) == size
    assert book.commit_pixels()
    book.undo()
    assert book.can_redo() and book.planes[0].tile_count() == 0
    fail_last(cold,book,patch)
    assert book.planes[0].tile_count() == 0
    cold.apply(book,patch^)
    assert not book.can_redo() and book.planes[0].tile_count() == tiles
    book.undo()
    assert not book.planes[0].tile_count()
    book.redo()
    var keys = book.planes[0].stored_keys()
    var restored = PixelPlane(width,height,tiles*TILE_BYTES)
    var remaining = tiles
    while remaining:
        var data = pixel_wire.snapshot(book.planes[0],1,keys,tiles-remaining)
        var count = min(remaining,pixel_wire.TILES_PER_BLOCK)
        assert len(data) == pixel_wire.HEADER+count*14
        var bad = data.copy()
        bad[len(bad)-5] |= 32
        var failed = False
        try:
            _ = pixel_wire.load_snapshot(restored,1,remaining,bad)
        except:
            failed = True
        assert failed and restored.tile_count() == tiles-remaining
        remaining = pixel_wire.load_snapshot(restored,1,remaining,data)
        assert restored.tile_count() == tiles-remaining
    var image = pixel_wire.place(restored,2,pixel_wire.PLACE_HEADER+tiles*14)
    assert len(image) == pixel_wire.PLACE_HEADER+tiles*14
    fail_last(cold,book,image)
    assert len(book.layers) == 2
    cold.apply(book,image^)
    assert len(book.layers) == 3
    for y in range(height):
        for x in range(width):
            var expected = UInt32(0x22446600+x//64)
            assert book.planes[0].sample(x,y) == expected
            assert restored.sample(x,y) == expected
            assert book.planes[1].sample(x,y) == expected
    book.undo()
    assert len(book.layers) == 2
    book.redo()
    assert book.planes[1].sample(0,height-1) == 0x22446600


def main() raises:
    round_trip(1,64)
    round_trip(pixel_wire.TILES_PER_BLOCK+1,59)
    print("Repeated rows passed direct and batched patch, snapshot, placement and damaged tail replay")
