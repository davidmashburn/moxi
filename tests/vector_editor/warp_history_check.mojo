"""Recovery, undo and invalid perspective records on a translated masked layer."""
import moxi.pixel_transform as turns
from moxi.pixel_warp import WarpCorners, WarpPoint, CORNER_LIMIT
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi_vector.studio import Studio, PixelOrigin
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire


def refused(mut book: Studio, mut cold: Recovery, var data: List[UInt8]):
    var revision = book.revision
    var cursor = book.cursor
    var bytes = book.pixel_bytes()
    var redo = book.can_redo()
    var origin = book.layers[1].origin
    var mask = book.planes[0].mask
    var rejected = False
    try:
        cold.apply(book,data^)
    except:
        rejected = True
    assert rejected and not cold.pixel_reader
    assert book.cursor == cursor and book.revision == revision and book.can_redo() == redo
    assert book.pixel_bytes() == bytes and book.planes[0].mask == mask and book.layers[1].origin == origin


def compare(actual: PixelPlane, expected: PixelPlane) raises:
    assert actual.width == expected.width and actual.height == expected.height
    assert actual.mask.channel.base and not actual.mask.enabled
    for y in range(expected.height):
        for x in range(expected.width):
            assert actual.sample(x,y) == expected.sample(x,y)
            assert actual.mask.channel.coverage(x,y,0) == expected.mask.channel.coverage(x,y,0)


def check(kind: Int) raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,240,160))
    book.add_pixel_layer(177,97)
    book.begin_pixels(1)
    for y in range(3,97,7):
        for x in range(0,177,3):
            book.planes[0].put(x,y,0xAB64FF00 | UInt32((x+y)%256))
    assert book.commit_pixels()
    var origin = PixelOrigin(-69,17)
    book.move_pixels(1,origin)
    var channel = PixelChannel(177,97,False)
    channel.add(0,63,UInt64(7)<<61)
    channel.add(64,63,71)
    var hidden = LayerMask(ChannelRef(channel^),False).inverted()
    book.set_mask(1,hidden)
    var cursor = book.cursor
    var frame = WarpCorners(WarpPoint(-19,5),WarpPoint(186,9),WarpPoint(171,139),WarpPoint(-7,109))
    var op = turns.PixelTransform(book.planes[0],kind,1<<20,frame=frame)
    var record = pixel_wire.transform(1,op)
    assert len(record) == 28 and record[3] == UInt8(kind)
    for i in range(8):
        var n = 4+i*3
        var u = Int(record[n])+256*Int(record[n+1])+65536*Int(record[n+2])
        var p = frame.corner(i//2)
        assert u-CORNER_LIMIT == (p.x if not i%2 else p.y)
    for failure in range(7):
        var bad = record.copy()
        if failure == 0:
            _ = bad.pop()
        elif failure == 1:
            bad.append(0)
        elif failure == 2:
            bad[2] = 0
        elif failure == 3:
            bad[3] = 255
        elif failure == 4:
            bad[6] = 255
        elif failure == 5:
            for i in range(6):
                bad[10+i] = bad[4+i]
        else:
            for i in range(6):
                bad[4+i] = record[10+i]
                bad[10+i] = record[4+i]
        refused(book,cold,bad^)
    var budget = book.pixel_budget
    book.pixel_budget = book.pixel_bytes()+TILE_BYTES-1
    refused(book,cold,record.copy())
    book.pixel_budget = budget
    while not op.advance(book.planes[0],1):
        pass
    var expected = op^.finish()
    cold.start_record(book,record.copy())
    assert cold.pixel_reader and not cold.resume_pixels(book)
    assert book.cursor == cursor and book.planes[0].mask == hidden
    cold.pixel_reader = None
    cold.start_record(book,record.copy())
    while not cold.resume_pixels(book):
        assert book.cursor == cursor and book.layers[1].origin == origin
    for redo in range(2):
        if redo:
            cold.apply(book,[REDO_RECORD])
        assert book.cursor == cursor+1 and book.layers[1].origin == PixelOrigin(-88,22)
        compare(book.planes[0],expected)
        cold.apply(book,[UNDO_RECORD])
        assert book.layers[1].origin == origin and book.planes[0].mask == hidden
        assert book.cursor == cursor and book.planes[0].width == 177
    cold.start_record(book,record.copy())
    assert not cold.resume_pixels(book)
    book.move_pixels(1,PixelOrigin(-MAX_SIDE,0))
    var stale = False
    try:
        _ = cold.resume_pixels(book)
    except:
        stale = True
    assert stale and not cold.pixel_reader and book.planes[0].mask == hidden
    refused(book,cold,record^)


def main() raises:
    check(turns.WARP)
    check(turns.WARP_NEAREST)
    print("Perspective history, registration, cancellation, stale and malformed records passed")
