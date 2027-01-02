"""Recovery-only prediction, admission at final size, and rollback at a batch boundary."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.archive import encode_archive
from moxi_vector.pixel_prediction import MAX_RGB_BYTES, predict_rgb
from moxi_vector.pixel_runs import SnapshotWriter, PREDICTED_RGB, TILE_HEADER, read_tiles, write_tile
from moxi_vector.studio import Studio
from moxi_vector.wire import read_unsigned
from recovery import Recovery
import pixel_wire


comptime BATCH = pixel_wire.TILES_PER_BLOCK
comptime WIDTH = (BATCH+1)*64
comptime START = pixel_wire.PLACE_HEADER


def refuse_patch(data: List[UInt8], recovery: Bool) raises:
    var plane = PixelPlane(WIDTH,64,TILE_BYTES)
    plane.begin()
    var failed = False
    try:
        _ = read_tiles(plane,data,1,START,recovery=recovery)
    except:
        failed = True
    plane.cancel()
    assert failed


def fail_last(mut cold: Recovery, mut book: Studio, data: List[UInt8], last: Int) raises:
    var revision = book.revision
    var cursor = book.cursor
    for i in range(6):
        var bad = data.copy()
        if i == 0:
            bad[last+4] |= 1
        elif i == 1:
            bad[last+5] |= 128
        elif i == 2:
            bad[last+TILE_HEADER] = 9
        elif i == 3:
            for j in range(4):
                bad[last+j] = bad[START+j]
        elif i == 4:
            _ = bad.pop()
        else:
            bad.append(0)
        var failed = False
        try:
            cold.apply(book,bad^)
        except:
            failed = True
        assert failed and not cold.pixel_reader and book.can_redo()
        assert book.revision == revision and book.cursor == cursor
        assert len(book.layers) == 1 and not book.has_pixels()


def mixed() raises:
    var source = PixelPlane(128,64,2*TILE_BYTES)
    source.begin()
    var seed = 1
    for y in range(64):
        for x in range(64):
            seed = (1664525*seed+1013904223) & 0xFFFFFFFF
            source.put(x,y,UInt32(seed | 255))
            source.put(x+64,y,UInt32(((x+y)*0x01010100) | 255))
    source.install_initial()
    var legacy = List[UInt8]()
    var colors = List[UInt32](length=64,fill=0)
    assert write_tile(source,0,legacy,colors,32774,True,recovery=True,repeat_rows=True)
    var keys = List[Int]()
    keys.append(0)
    keys.append(1)
    var block = pixel_wire.snapshot(source,1,keys,0)
    for i in range(len(legacy)):
        assert block[pixel_wire.HEADER+i] == legacy[i]
    assert Int(read_unsigned(block,pixel_wire.HEADER+len(legacy)+4,2)) == PREDICTED_RGB
    var restored = PixelPlane(128,64,2*TILE_BYTES)
    assert pixel_wire.load_snapshot(restored,1,2,block) == 0
    for y in range(64):
        for x in range(128):
            assert source.sample(x,y) == restored.sample(x,y)


def compare_candidates() raises:
    # Force both ordering hints, exact repeats, limited palettes, distinct
    # rows, partial alpha and high entropy. Build both candidates in full
    # as an oracle independent of the writer's early exits.
    var writer = SnapshotWriter()
    var colors = List[UInt32](length=64,fill=0)
    var seed = 1
    for trial in range(96):
        var plane = PixelPlane(64,64,TILE_BYTES)
        plane.begin()
        for y in range(64):
            for x in range(64):
                seed = (1664525*seed+1013904223) & 0xFFFFFFFF
                var r = x//(1+trial%4)
                var g = y//(1+trial%5)
                var color = UInt32((r << 24) | (g << 16) | 255)
                if trial%3 == 0 and y < trial%65:
                    color = UInt32(seed | 255)
                if trial%7 == 0 and y == 63:
                    color &= 0xFFFFFF00
                plane.put(x,y,color)
        plane.install_initial()
        var spans = List[UInt8]()
        assert write_tile(plane,0,spans,colors,32774,True,recovery=True,repeat_rows=True)
        var rgb = List[UInt8]()
        var choose = predict_rgb(plane,0,rgb,MAX_RGB_BYTES) and len(rgb)+TILE_HEADER < len(spans)
        var n = len(rgb)+TILE_HEADER if choose else len(spans)
        for i in range(2):
            var limit = n if i == 0 else 32774
            var result = List[UInt8]()
            writer.write(plane,0,result,limit)
            assert len(result) == n
            if choose:
                assert Int(read_unsigned(result,4,2)) == PREDICTED_RGB
                for j in range(len(rgb)):
                    assert result[TILE_HEADER+j] == rgb[j]
            else:
                assert result == spans
        var small = List[UInt8]()
        var failed = False
        try:
            writer.write(plane,0,small,n-1)
        except:
            failed = True
        assert failed


def main() raises:
    compare_candidates()
    mixed()
    var source = PixelPlane(WIDTH,64,(BATCH+1)*TILE_BYTES)
    source.begin()
    for y in range(64):
        for x in range(WIDTH):
            source.put(x,y,UInt32((((x+2*y) & 255)*0x01010100) | 255))
    source.install_initial()
    var data = pixel_wire.place(source,1)
    assert Int(read_unsigned(data,START+4,2)) == PREDICTED_RGB
    var failed = False
    try:
        _ = pixel_wire.place(source,1,len(data)-1)
    except:
        failed = True
    assert failed and pixel_wire.place(source,1,len(data)) == data
    refuse_patch(data,False)
    refuse_patch(data,True)
    var copy = PixelPlane(WIDTH,64,(BATCH+1)*TILE_BYTES)
    copy.begin()
    var last = read_tiles(copy,data,BATCH,START,recovery=True,snapshot=True)
    copy.cancel()
    assert Int(read_unsigned(data,last+4,2)) == PREDICTED_RGB

    var keys = source.stored_keys()
    var first = pixel_wire.snapshot(source,1,keys,0)
    var second = pixel_wire.snapshot(source,1,keys,BATCH)
    assert pixel_wire.load_snapshot(copy,1,BATCH+1,first) == 1
    var short = second.copy()
    _ = short.pop()
    failed = False
    try:
        _ = pixel_wire.load_snapshot(copy,1,1,short)
    except:
        failed = True
    assert failed and copy.tile_count() == BATCH
    assert pixel_wire.load_snapshot(copy,1,1,second) == 0

    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,Float64(WIDTH),64))
    cold.apply(book,pixel_wire.create(1,64,64))
    book.undo()
    fail_last(cold,book,data,last)
    cold.apply(book,data^)
    for y in range(64):
        for x in range(WIDTH):
            assert source.sample(x,y) == book.planes[0].sample(x,y)
            assert source.sample(x,y) == copy.sample(x,y)
    book.undo()
    assert not book.has_pixels()
    book.redo()
    assert book.planes[0].sample(WIDTH-1,63) == source.sample(WIDTH-1,63)
    print("Predicted RGB passed mixed recovery, exact-fit placement and late rejection")
