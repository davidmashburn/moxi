"""Replay mixed recovery and reject malformed spans before changing history."""
from moxi.pixel_lasso import PixelVertex
import moxi.pixel_marquee as modes
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_scale import ScaleAnchor
import moxi.pixel_transform as turns
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi_vector.studio import Studio, LayerStyle, PixelOrigin
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD, LAYER_RECORD
import scale_tools as sizes
from pixel_tools import SCALE
import pixel_wire
import ink_wire


def preview(mut book: Studio) raises:
    book.begin_pixels(1)
    for x in range(62,64):
        book.planes[0].put(x,0,0xFF00FF80)
    book.planes[0].put(1,1,0x12345600)
    book.planes[0].put(2,1,0xABCDEF00)
    book.planes[0].put(65,64,0xABCDEFFF)


def refused(mut book: Studio, mut cold: Recovery, var data: List[UInt8]):
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var payload = book.pixel_bytes()
    var rejected = False
    try:
        cold.apply(book,data^)
    except:
        rejected = True
    assert rejected and book.cursor == cursor and book.revision == revision
    assert book.pixel_target < 0 and book.can_redo() == redo and book.pixel_bytes() == payload


def check_channels() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,64,4))
    book.add_pixel_layer(64,4)
    # All four encodings in a single tile. The first two pixels are
    # invisible, with distinct RGB that must survive a lossless copy.
    var values: List[UInt32] = [0x12345600,0xABCDEF00,0x11335500,0x113355FF,
                                0x113355FE,0x113355FE,0x01020304,0x89ABCDEF]
    var expected: List[UInt8] = [
        pixel_wire.PATCH,1,1,1,0,0,0, 0,0,0,0,4,0,
        0,0,2,64, 0,0x56,0x34,0x12,0xEF,0xCD,0xAB,
        64,0,2,192, 0x55,0x33,0x11,0,255,
        128,0,2,128, 0xFE,0x55,0x33,0x11,
        192,0,2,0, 4,3,2,1,0xEF,0xCD,0xAB,0x89]
    book.begin_pixels(1)
    for i in range(len(values)):
        book.planes[0].put(i%2,i//2,values[i])
    assert pixel_wire.encode(book,len(expected)) == expected
    book.cancel_pixels()
    for pos in [15,26]:
        for count in [0,1,65]:
            var bad = expected.copy()
            bad[pos] = UInt8(count)
            refused(book,cold,bad^)
    var short = List[UInt8]()
    for i in range(len(expected)):
        refused(book,cold,short.copy())
        short.append(expected[i])
    cold.apply(book,expected^)
    for i in range(len(values)):
        assert book.planes[0].sample(i%2,i//2) == values[i]
    book.undo()
    # A pre-packing writer used literal RGBA for both shared patterns.
    var legacy: List[UInt8] = [
        pixel_wire.PATCH,1,1,1,0,0,0, 0,0,0,0,2,0,
        0,0,2,0, 0,0x56,0x34,0x12,0,0xEF,0xCD,0xAB,
        64,0,2,0, 0,0x55,0x33,0x11,255,0x55,0x33,0x11]
    cold.apply(book,legacy^)
    for i in range(4):
        assert book.planes[0].sample(i%2,i//2) == values[i]


def check_edges() raises:
    var book = Studio()
    var restored = Studio()
    book.add_pixel_layer(129,65)
    restored.add_pixel_layer(129,65)
    for pass_index in range(3):
        book.begin_pixels(1)
        for y in range(65):
            for x in range(129):
                if pass_index != 1 or (x+y)%2:
                    var value = UInt32(x+y*129+1) * 0x10203
                    book.planes[0].put(x,y,value if pass_index == 0 else 0)
        # Undo a single tentative write in an otherwise changed tile.
        var before = book.planes[0].sample(9,12,False)
        book.planes[0].put(9,12,0xAA00FF80)
        book.planes[0].put(9,12,before)
        var data = pixel_wire.encode(book)
        var writer = pixel_wire.PatchWriter(book)
        assert not writer.advance(book,1)
        var rejected = False
        try:
            _ = writer.finish(book)
        except:
            rejected = True
        assert rejected
        while not writer.advance(book,2):
            pass
        assert writer.finish(book) == data
        assert book.commit_pixels()
        pixel_wire.decode(restored,data^)
        for y in range(65):
            for x in range(129):
                assert restored.planes[0].sample(x,y) == book.planes[0].sample(x,y)
    assert not restored.planes[0].tile_count()


def check_move() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,66,65))
    cold.apply(book,pixel_wire.create(1,66,65))
    var to = PixelOrigin(-MAX_SIDE,MAX_SIDE)
    var data = pixel_wire.move(1,to)
    assert len(data) == pixel_wire.MOVE_BYTES
    for n in range(len(data)):
        var short = data.copy()
        while len(short) > n:
            _ = short.pop()
        refused(book,cold,short^)
    for i in [1,2,6,10]:
        var bad = data.copy()
        bad[i] = 255
        refused(book,cold,bad^)
    var long = data.copy()
    long.append(0)
    refused(book,cold,long^)
    refused(book,cold,pixel_wire.move(1,PixelOrigin(0,0)))
    assert book.change_layer(1,LayerStyle(True,True,100))
    refused(book,cold,data.copy())
    assert book.change_layer(1,LayerStyle(False,False,100))
    refused(book,cold,data.copy())
    assert book.change_layer(1,LayerStyle(True,False,100,alpha_locked=True))
    cold.apply(book,data.copy())
    refused(book,cold,data^)
    assert book.layers[1].origin == to and not book.pixel_bytes()
    assert book.change_layer(1,LayerStyle(True,False,100))
    preview(book)
    assert book.commit_pixels()
    var payload = book.pixel_bytes()
    book.move_pixels(1,PixelOrigin(11,-8))
    assert book.pixel_bytes() == payload
    for _ in range(2):
        book.undo()
        assert book.layers[1].origin == to and book.planes[0].sample(65,64) == 0xABCDEFFF
        book.undo()
        assert book.layers[1].origin == to and not book.planes[0].sample(65,64)
        book.undo()
        book.undo()
        assert book.layers[1].origin == PixelOrigin(0,0)
        book.redo()
        book.redo()
        book.redo()
        book.redo()
        assert book.layers[1].origin == PixelOrigin(11,-8)
        assert book.planes[0].sample(65,64) == 0xABCDEFFF
    book.undo()
    book.undo()
    book.move_pixels(1,PixelOrigin(-3,17))
    assert not book.can_redo() and not book.pixel_bytes()
    book.undo()
    assert book.layers[1].origin == to


def check_patch_batches() raises:
    var book = Studio()
    var cold = Recovery()
    var tiles = pixel_wire.TILES_PER_BLOCK+1
    var width = tiles*64
    cold.apply(book,encode_archive(book,Float64(width),1))
    cold.apply(book,pixel_wire.create(1,width,1))
    book.begin_pixels(1)
    for i in range(tiles):
        book.planes[0].put(i*64,0,0xFF000080)
    assert book.commit_pixels()
    var flags = pixel_wire.LOCK_ALPHA | UInt8(1)
    cold.apply(book,[LAYER_RECORD,1,100,flags])
    book.begin_pixels(1)
    for i in range(tiles):
        book.planes[0].put(i*64,0,0x00FF0080)
    var record = pixel_wire.encode(book)
    assert book.commit_pixels()
    book.undo()
    var cursor = book.cursor
    var payload = book.pixel_bytes()
    assert payload == tiles*(TILE_BYTES+7) and book.can_redo()
    var stride = pixel_wire.TILE_HEADER+pixel_wire.RUN_HEADER+4
    var last = pixel_wire.HEADER+stride*(tiles-1)
    assert len(record) == last+stride
    book.planes[0].presented()
    for failure in range(5):
        var bad = record.copy()
        if failure == 0:
            bad[last] = bad[pixel_wire.HEADER]
        elif failure == 1:
            _ = bad.pop()
        elif failure == 2:
            bad.append(0)
        elif failure == 3:
            bad[len(bad)-4] = 129  # Violates locked alpha in the last tile.
        else:
            bad[len(bad)-2] = 0
            bad[len(bad)-1] = 255  # Restates the committed color.
        refused(book,cold,bad^)
        assert not cold.pixel_reader and not book.planes[0].needs_repaint()
        assert book.planes[0].sample(0,0) == 0xFF000080
    var limit = book.pixel_budget
    for failure in range(2):
        cold.start_record(book,record.copy())
        assert not cold.resume_pixels(book)
        assert book.cursor == cursor and book.pixel_target == -1 and book.can_redo()
        assert book.pixel_bytes() == payload and not book.planes[0].needs_repaint()
        assert book.planes[0].sample(0,0) == 0xFF000080
        refused(book,cold,[UNDO_RECORD])
        if failure == 0:
            book.pixel_budget = payload+(tiles-1)*TILE_BYTES
            var rejected = False
            try:
                _ = cold.resume_pixels(book)
            except:
                rejected = True
            assert rejected and not cold.pixel_reader and book.cursor == cursor and book.can_redo()
            assert book.pixel_bytes() == payload and not book.planes[0].needs_repaint()
            book.pixel_budget = limit
        else:
            assert cold.resume_pixels(book)
    assert book.cursor == cursor+1 and not book.can_redo() and book.pixel_bytes() == payload
    assert book.planes[0].needs_repaint() and len(book.planes[0].damage()) == tiles
    for i in range(tiles):
        assert book.planes[0].sample(i*64,0) == 0x00FF0080
    book.undo()
    assert book.planes[0].sample(0,0) == 0xFF000080
    book.redo()
    assert book.planes[0].sample(0,0) == 0x00FF0080

    # Fully cleared tiles contribute no new buffer. Keep the old samples
    # for undo, even when the replacement directory is empty.
    cold.apply(book,[LAYER_RECORD,1,100,1])
    book.begin_pixels(1)
    for i in range(tiles):
        book.planes[0].put(i*64,0,0)
    var clear = pixel_wire.encode(book)
    book.cancel_pixels()
    cold.apply(book,clear^)
    assert not book.planes[0].tile_count() and book.pixel_bytes() == payload
    book.undo()
    assert book.planes[0].tile_count() == tiles and book.pixel_bytes() == payload
    book.redo()
    assert not book.planes[0].tile_count() and book.pixel_bytes() == payload


def check_layer_batches() raises:
    var book = Studio()
    var cold = Recovery()
    var tiles = pixel_wire.TILES_PER_BLOCK+1
    var width = tiles*64
    cold.apply(book,encode_archive(book,Float64(width),64))
    var plane = PixelPlane(width,64,tiles*TILE_BYTES)
    plane.begin()
    for i in range(tiles):
        plane.put(i*64,0,UInt32(i+1))
    plane.install_initial()
    var record = pixel_wire.place(plane,1)
    for kind in [pixel_wire.PLACE,pixel_wire.COPY_AREA]:
        var layer = len(book.layers)
        var cursor = book.cursor
        var payload = book.pixel_bytes()
        var head = pixel_wire.PLACE_HEADER if kind == pixel_wire.PLACE else pixel_wire.HEADER
        var stride = pixel_wire.TILE_HEADER+(8 if kind == pixel_wire.PLACE else 0)
        assert record[0] == kind and len(record) == head+stride*tiles
        # Force the last tile to repeat the first across batches, or
        # truncate the last tile. Neither error may publish the first eight.
        for failure in range(3):
            var bad = record.copy()
            if failure == 0:
                bad[head+stride*(tiles-1)] = bad[head]
                bad[head+stride*(tiles-1)+1] = bad[head+1]
            elif failure == 1:
                _ = bad.pop()
            else:
                bad.append(0)
            refused(book,cold,bad^)
            assert not cold.pixel_reader and len(book.layers) == layer
        cold.start_record(book,record.copy())
        assert not cold.resume_pixels(book)
        assert book.cursor == cursor and len(book.layers) == layer and book.pixel_bytes() == payload
        refused(book,cold,[UNDO_RECORD])
        assert cold.resume_pixels(book) and not cold.pixel_reader
        # The copied layer replaces its undone predecessor in the redo
        # branch. Only the current layers remain charged after publication.
        assert book.cursor == cursor+1 and not book.can_redo()
        assert book.pixel_bytes() == layer*tiles*TILE_BYTES
        for i in range(tiles):
            assert book.planes[layer-1].sample(i*64,0) == UInt32(i+1)
        if kind == pixel_wire.PLACE:
            var copy = pixel_wire.SelectionCopy(book,PixelMarquee(0,0,Float64(width),64,False,False))
            assert copy.advance(book,tiles)
            record = copy^.publish(book)
            book.undo()


def check_mask_turn() raises:
    var book = Studio()
    var cold = Recovery()
    var tiles = pixel_wire.TILES_PER_BLOCK*2+1
    var width = (tiles+1)*64
    cold.apply(book,encode_archive(book,Float64(width),64))
    book.add_pixel_layer(width,64)
    book.begin_pixels(1)
    book.planes[0].put(width-1,0,0x112233FF)
    assert book.commit_pixels()
    var channel = PixelChannel(width,64,False)
    for i in range(tiles):
        channel.add(i*64,7,1)
    var hidden = LayerMask(ChannelRef(channel^),False).inverted()
    book.set_mask(1,hidden)
    var before = book.pixel_bytes()
    var cursor = book.cursor
    var command = pixel_wire.transform(1,turns.RIGHT)
    for short in [True,False]:
        book.pixel_budget = before*2-Int(short)
        cold.start_record(book,command.copy())
        for _ in range(3):
            assert not cold.resume_pixels(book)
            assert book.cursor == cursor and book.pixel_bytes() == before
            assert book.planes[0].mask == hidden
        if short:
            # The mask fits, but the final color tile does not.
            var rejected = False
            try:
                _ = cold.resume_pixels(book)
            except:
                rejected = True
            assert rejected and not cold.pixel_reader
            assert book.cursor == cursor and book.pixel_bytes() == before
            assert book.planes[0].mask == hidden
        else:
            assert cold.resume_pixels(book)
    var turned = book.planes[0].mask
    assert turned.present() and not turned.enabled and turned.fits(64,width)
    assert book.planes[0].sample(63,width-1) == 0x112233FF
    for i in range(tiles):
        assert turned.channel.coverage(56,i*64,0) == 0
        assert turned.channel.coverage(55,i*64,0) == 255
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].mask == hidden and book.cursor == cursor
    cold.apply(book,[REDO_RECORD])
    assert book.planes[0].mask == turned and book.pixel_bytes() == before*2


    # Even a completed private result cannot overwrite a later mask edit.
    book.pixel_budget = before*3
    var stale = pixel_wire.LayerReader(book,command^)
    while not stale.advance(book):
        pass
    book.set_mask(1,turned.inverted())
    var refused_stale = False
    try:
        stale.publish(book)
    except:
        refused_stale = True
    assert refused_stale and book.planes[0].mask == turned.inverted()
    assert book.planes[0].width == 64 and book.cursor == cursor+2


def check_turn_batches() raises:
    var book = Studio()
    var cold = Recovery()
    var tiles = pixel_wire.TILES_PER_BLOCK*2+1
    var width = tiles*64
    cold.apply(book,encode_archive(book,Float64(width),64))
    book.add_pixel_layer(width,64)
    book.begin_pixels(1)
    for i in range(tiles):
        book.planes[0].put(i*64,0,UInt32(i+1))
    assert book.commit_pixels()
    var before = book.pixel_bytes()
    var cursor = book.cursor
    var command = pixel_wire.transform(1,turns.RIGHT)

    # A later batch can still exceed the document budget. No tile
    # from the partial result may become part of the recovered drawing.
    book.pixel_budget = before*2-1
    cold.start_record(book,command.copy())
    assert cold.pixel_reader and not cold.resume_pixels(book)
    assert not cold.resume_pixels(book)
    var rejected = False
    try:
        _ = cold.resume_pixels(book)
    except:
        rejected = True
    assert rejected and not cold.pixel_reader
    assert book.cursor == cursor and book.pixel_bytes() == before
    assert book.planes[0].width == width and book.planes[0].sample(0,0) == 1

    book.pixel_budget = before*2
    cold.start_record(book,command^)
    assert not cold.resume_pixels(book)
    refused(book,cold,[UNDO_RECORD])
    assert not cold.resume_pixels(book)
    assert book.cursor == cursor and book.planes[0].width == width
    assert cold.resume_pixels(book) and not cold.pixel_reader
    assert book.cursor == cursor+1 and book.planes[0].height == width
    for i in range(tiles):
        assert book.planes[0].sample(63,i*64) == UInt32(i+1)
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].width == width and book.cursor == cursor


def check_rotation_and_shear() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,129,67))
    book.add_pixel_layer(129,67)
    book.begin_pixels(1)
    for y in range(3,67,7):
        for x in range(0,129,3):
            book.planes[0].put(x,y,0xAB64FF00 | UInt32(x+y))
    assert book.commit_pixels()
    var origin = PixelOrigin(-69,17)
    book.move_pixels(1,origin)
    var channel = PixelChannel(129,67,False)
    channel.add(64,66,31)
    var hidden = LayerMask(ChannelRef(channel^),False).inverted()
    book.set_mask(1,hidden)
    var cursor = book.cursor
    for kind in [turns.ROTATE,turns.ROTATE_NEAREST,turns.SHEAR_X,turns.SHEAR_Y,
                 turns.SHEAR_X_NEAREST,turns.SHEAR_Y_NEAREST]:
        var shearing = turns.is_shear(kind)
        var limit = 129 if kind == turns.SHEAR_Y or kind == turns.SHEAR_Y_NEAREST else 67
        if not shearing:
            limit = 180
        for value in [-limit,-33,41,limit]:
            var op = turns.PixelTransform(book.planes[0],kind,1 << 20,
                                          degrees=0 if shearing else value,shear=value if shearing else 0)
            var record = pixel_wire.transform(1,op)
            if shearing:
                assert len(record) == 7
                assert Int(record[4])+256*Int(record[5])+65536*Int(record[6]) == value+(1 << 20)
            else:
                assert len(record) == pixel_wire.ROTATE_BYTES
                assert Int(record[4])+256*Int(record[5]) == value+180
            for failure in range(7):
                var bad = record.copy()
                if failure == 0:
                    _ = bad.pop()
                elif failure == 1:
                    bad.append(0)
                elif failure == 2:
                    bad[3] = turns.RIGHT
                elif shearing and (failure == 3 or failure == 4):
                    # Zero displacement and one past the allowed slope.
                    bad[4] = 0 if failure == 3 else UInt8(limit+1)
                    bad[5] = 0
                    bad[6] = 16
                elif failure == 3:
                    bad[4] = 180
                    bad[5] = 0
                elif failure == 4:
                    bad[4] = 105
                    bad[5] = 1
                elif failure == 5:
                    bad[2] = 0
                else:
                    _ = bad.pop()
                    _ = bad.pop()
                refused(book,cold,bad^)
            if shearing:
                var budget = book.pixel_budget
                book.pixel_budget = book.pixel_bytes()+TILE_BYTES-1
                refused(book,cold,record.copy())
                book.pixel_budget = budget
                assert book.planes[0].mask == hidden and book.layers[1].origin == origin
            while not op.advance(book.planes[0],1):
                pass
            var position = PixelOrigin(origin.x+op.dx,origin.y+op.dy)
            var expected = op^.finish()
            cold.start_record(book,record^)
            assert cold.pixel_reader and not cold.resume_pixels(book)
            assert book.cursor == cursor and book.planes[0].mask == hidden
            while not cold.resume_pixels(book):
                assert book.cursor == cursor
            assert book.cursor == cursor+1 and book.layers[1].origin == position
            for redo in range(2):
                if redo:
                    cold.apply(book,[REDO_RECORD])
                ref result = book.planes[0]
                assert result.width == expected.width and result.height == expected.height
                assert result.mask.channel.base and not result.mask.enabled
                for y in range(result.height):
                    for x in range(result.width):
                        assert result.sample(x,y) == expected.sample(x,y)
                        assert result.mask.channel.coverage(x,y,0) == expected.mask.channel.coverage(x,y,0)
                cold.apply(book,[UNDO_RECORD])
                assert book.cursor == cursor and book.layers[1].origin == origin
                assert book.planes[0].mask == hidden and book.planes[0].width == 129


def check_size_drags():
    var spec = sizes.ResampleSettings(200,100,SCALE)
    var o = PixelOrigin(0,0)
    var grip = InkSample(7,50,25)
    var release = InkSample(7,30,15)
    assert not spec.change(sizes.DRAG_SIZE,0,200,100)
    assert spec.grips.enabled
    assert not spec.drag(grip,2,o,200,100,True,True,False,False)
    assert not spec.drag(release,2,o,200,100,True,False,False,False)
    assert not spec.change(sizes.PIN,0,200,100)
    assert not spec.choosing_pin
    assert spec.grips.dragging and spec.grips.trial_width == 140
    assert not spec.input(sizes.WIDTH_PX,"42",200,100)
    assert not spec.change(sizes.LINK,0,200,100)
    assert not spec.change(sizes.NEAREST,0,200,100)
    assert spec.linked and not spec.nearest and spec.width_text == "100"
    assert spec.drag(release,2,o,200,100,True,False,True,False)
    assert spec.width_text == "140" and spec.height_text == "70"
    assert spec.horizontal == 70 and spec.vertical == 70
    assert not spec.change(sizes.LINK,0,200,100)
    var top = InkSample(8,100,15)
    assert not spec.drag(top,2,o,200,100,False,True,False,False)
    assert spec.drag(InkSample(8,150,5),2,o,200,100,False,False,True,False)
    assert spec.width_text == "140" and spec.height_text == "90"
    assert spec.linked_height == 70 and spec.vertical == 90
    assert spec.change(sizes.LINK,0,200,100)
    assert spec.height_text == "70"
    assert not spec.input(sizes.WIDTH_PX,"",200,100)
    assert not spec.drag(grip,2,o,200,100,True,True,False,False)
    assert spec.warning and not spec.grips.dragging
    assert spec.change(sizes.ORIGINAL,0,200,100)
    assert not spec.warning and spec.target_width == 200
    assert spec.grips.pin == ScaleAnchor()
    assert not spec.change(sizes.PIN_FIRST,0,200,100)
    assert spec.grips.pin == ScaleAnchor()
    for i in range(ScaleAnchor.COUNT):
        assert not spec.change(sizes.PIN,0,200,100)
        assert spec.choosing_pin
        assert not spec.change(sizes.LINK,0,200,100)
        assert not spec.input(sizes.WIDTH_PX,"10",200,100)
        assert not spec.drag(grip,2,o,200,100,True,True,False,False)
        assert spec.linked and spec.width_text == "200" and not spec.grips.dragging
        assert not spec.change(Int32(sizes.PIN_FIRST+i),0,200,100)
        assert not spec.choosing_pin and spec.grips.pin.index == i
        assert spec.input(sizes.WIDTH_PX,"150",200,100)
        assert spec.target_height == 75 and spec.grips.pin.index == i
        assert spec.change(sizes.ORIGINAL,0,200,100)
        assert spec.grips.pin.index == i
    assert not spec.change(sizes.DRAG_SIZE,0,200,100)
    assert not spec.grips.enabled


def check_size_controls():
    var spec = sizes.ResampleSettings(1,100,SCALE)
    assert spec.target_width == 1 and spec.target_height == 50
    _ = spec.change(sizes.LINK,0,1,100)
    assert spec.input(sizes.HEIGHT_PX,"87",1,100)
    assert spec.change(sizes.LINK,0,1,100)
    assert spec.target_height == 50 and spec.horizontal == 50
    assert spec.input(sizes.HEIGHT_PX,"83",1,100)
    _ = spec.change(sizes.LINK,0,1,100)
    _ = spec.change(sizes.LINK,0,1,100)
    assert spec.target_width == 1 and spec.target_height == 83

    var big = sizes.ResampleSettings(100,MAX_SIDE,SCALE)
    assert not big.input(sizes.WIDTH_PX,"101",100,MAX_SIDE)
    assert big.warning and big.target_width == 50
    assert big.input(sizes.HEIGHT_PX,String(MAX_SIDE),100,MAX_SIDE)
    assert not big.warning and big.target_width == 100
    _ = big.change(sizes.LINK,0,100,MAX_SIDE)
    assert big.input(sizes.WIDTH_PX,"400",100,MAX_SIDE)
    assert big.change(sizes.LINK,0,100,MAX_SIDE)
    assert big.target_width == 100 and big.target_height == MAX_SIDE

    var small = sizes.ResampleSettings(5,11,SCALE)
    assert small.input(sizes.WIDTH_PX,"1",5,11)
    assert small.target_width == 1 and small.target_height == 2
    assert not small.input(sizes.HEIGHT_PX,"",5,11)
    assert small.warning and small.target_height == 2
    assert not small.input(sizes.WIDTH_PX,"1",5,11)
    assert not small.warning and small.height_text == "2"
    assert small.input(sizes.WIDTH_PX,"99999",5,11)
    assert small.target_height == 219998 and small.horizontal == 1999980
    assert sizes._caption("Width",small.horizontal) == "Width >9999%"
    assert not small.input(sizes.WIDTH_PX,"999999",5,11)
    assert small.warning and small.target_width == 99999
    _ = small.change(sizes.LINK,0,5,11)
    assert not small.warning
    assert small.input(sizes.WIDTH_PX,String(MAX_SIDE),5,11)
    assert small.input(sizes.HEIGHT_PX,"1",5,11)
    assert small.target_width == MAX_SIDE and small.target_height == 1
    assert small.change(sizes.LINK,0,5,11)
    assert small.target_width == 476625 and small.target_height == MAX_SIDE
    assert small.change(sizes.WIDTH,0,5,11)
    assert small.target_width == 1 and small.target_height == 3
    assert sizes._caption("Height",sizes._percent(MAX_SIDE,1)) == "Height <1%"
    assert sizes._caption("Height",sizes._percent(1000,73)) == "Height 7%"


def check_scale_anchors() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,128,64))
    book.add_pixel_layer(7,6)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xFF0000FF)
    book.planes[0].put(6,5,0x00FF0000)
    assert book.commit_pixels()
    var channel = PixelChannel(7,6,False)
    channel.add(0,0,1)
    var hidden = LayerMask(ChannelRef(channel^),False).inverted()
    book.set_mask(1,hidden)
    var origin = PixelOrigin(-8,7)
    book.move_pixels(1,origin)
    var before = book.pixel_bytes()
    for kind in [turns.SMOOTH,turns.NEAREST]:
        var op = turns.PixelTransform(book.planes[0],kind,8*TILE_BYTES,width=12,height=3)
        var centered = pixel_wire.transform(1,op)
        assert op.dx == -3 and op.dy == 2
        assert len(centered) == pixel_wire.SCALE_BYTES and Int(centered[3]) == kind
        assert not op.advance(book.planes[0],1)
        op.pin(ScaleAnchor(0))
        while not op.advance(book.planes[0],1):
            pass
        var mask = op.result.mask
        assert mask.present()
        for i in range(ScaleAnchor.COUNT):
            op.pin(ScaleAnchor(i))
            var dx = 0 if i%3 == 0 else -3 if i%3 == 1 else -5
            var dy = 0 if i < 3 else 2 if i < 6 else 3
            assert op.dx == dx and op.dy == dy
            assert op.result.mask == mask
            var command = pixel_wire.transform(1,op)
            if i == ScaleAnchor.CENTER:
                assert command == centered
            else:
                assert len(command) == pixel_wire.PIN_BYTES and Int(command[pixel_wire.SCALE_BYTES]) == i
                for bad_anchor in [ScaleAnchor.CENTER,ScaleAnchor.COUNT,255]:
                    var bad = command.copy()
                    bad[pixel_wire.SCALE_BYTES] = UInt8(bad_anchor)
                    refused(book,cold,bad^)
                var short = command.copy()
                _ = short.pop()
                refused(book,cold,short^)
                var extra = command.copy()
                extra[3] = UInt8(kind)
                refused(book,cold,extra^)
            cold.apply(book,command^)
            for redo in range(2):
                if redo:
                    cold.apply(book,[REDO_RECORD])
                assert book.layers[1].origin == PixelOrigin(origin.x+dx,origin.y+dy)
                var retained = before+book.planes[0].payload_bytes()
                assert book.pixel_bytes() == retained
                var replay = book.planes[0].mask
                assert replay.present() and replay.channel.base and not replay.enabled
                for y in range(3):
                    for x in range(12):
                        assert book.planes[0].sample(x,y) == op.result.sample(x,y)
                        assert replay.channel.coverage(x,y,0) == mask.channel.coverage(x,y,0)
                cold.apply(book,[UNDO_RECORD])
                assert book.layers[1].origin == origin and book.planes[0].mask == hidden
                assert book.planes[0].width == 7 and book.planes[0].height == 6
                assert book.pixel_bytes() == retained  # Redo still owns the resized layer.
        for index in [-1,9]:
            var rejected = False
            try:
                op.pin(ScaleAnchor(index))
            except:
                rejected = True
            assert rejected and op.anchor.index == 8 and op.dx == -5 and op.dy == 3
        book.move_pixels(1,PixelOrigin(-MAX_SIDE,0))
        refused(book,cold,pixel_wire.transform(1,op))
        book.move_pixels(1,origin)


def check_scale() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,128,64))
    book.add_pixel_layer(128,64)
    book.begin_pixels(1)
    book.planes[0].put(63,0,0xFF0000FF)
    book.planes[0].put(64,0,0x00FF0000)
    assert book.commit_pixels()
    var origin = PixelOrigin(-8,7)
    book.move_pixels(1,origin)
    var before = book.pixel_bytes()
    for kind in [turns.SMOOTH,turns.NEAREST]:
        var op = turns.PixelTransform(book.planes[0],kind,8*TILE_BYTES,width=256,height=64)
        var record = pixel_wire.transform(1,op)
        assert len(record) == pixel_wire.SCALE_BYTES
        for failure in range(7):
            var bad = record.copy()
            if failure == 0:
                _ = bad.pop()
            elif failure == 1:
                bad.append(0)
            elif failure == 2:
                bad[3] = turns.CROP
            elif failure == 3:
                bad[5] = 0
            elif failure == 4:
                bad[5] = 0
                bad[4] = 128
            elif failure == 5:
                bad[8] = 0
            else:
                bad[6] = 16  # MAX_SIDE + 256
            refused(book,cold,bad^)
        cold.apply(book,record^)
        assert book.layers[1].origin == PixelOrigin(-72,7)
        assert book.planes[0].width == 256 and book.planes[0].height == 64
        if kind == turns.NEAREST:
            assert book.planes[0].sample(127,0) == 0xFF0000FF
            assert book.planes[0].sample(128,0) == 0x00FF0000
        else:
            assert book.planes[0].sample(127,0) == 0xFF0000BF
            assert book.planes[0].sample(128,0) == 0xFF000040
        assert book.pixel_bytes() == before+2*TILE_BYTES
        cold.apply(book,[UNDO_RECORD])
        assert book.layers[1].origin == origin and book.planes[0].width == 128
        assert book.planes[0].sample(64,0) == 0x00FF0000
        cold.apply(book,[REDO_RECORD])
        assert book.planes[0].width == 256
        cold.apply(book,[UNDO_RECORD])

        for size in [(1,1),(13,1025),(1025,3)]:
            var wide = turns.PixelTransform(book.planes[0],kind,64*TILE_BYTES,
                                            width=size[0],height=size[1])
            var command = pixel_wire.transform(1,wide)
            assert len(command) == pixel_wire.SCALE_BYTES
            var position = PixelOrigin(origin.x+wide.dx,origin.y+wide.dy)
            while not wide.advance(book.planes[0],1):
                pass
            var expected = wide^.finish()
            cold.apply(book,command^)
            for redo in range(2):
                if redo:
                    cold.apply(book,[REDO_RECORD])
                assert book.layers[1].origin == position
                assert book.planes[0].width == size[0] and book.planes[0].height == size[1]
                for y in range(size[1]):
                    for x in range(size[0]):
                        assert book.planes[0].sample(x,y) == expected.sample(x,y)
                cold.apply(book,[UNDO_RECORD])
                assert book.layers[1].origin == origin and book.planes[0].width == 128
                assert book.planes[0].sample(64,0) == 0x00FF0000
        var huge = turns.PixelTransform(book.planes[0],kind,book.pixel_budget,width=MAX_SIDE,height=MAX_SIDE)
        refused(book,cold,pixel_wire.transform(1,huge))


def check_crop() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,140,70))
    book.add_pixel_layer(140,70)
    book.begin_pixels(1)
    book.planes[0].put(10,5,0xAA112200)
    book.planes[0].put(129,64,0xAABBCC44)
    book.planes[0].put(130,64,0xFF00FFFF)
    assert book.commit_pixels()
    var origin = PixelOrigin(-42,7)
    book.move_pixels(1,origin)
    var selection = PixelMarquee(-31.7,-20,87.2,71.1,True,False)
    var box = turns.crop_bounds(book.planes[0],selection.local(origin.x,origin.y))
    assert box.x == 10 and box.y == 0 and box.right == 130 and box.bottom == 65
    var op = turns.PixelTransform(book.planes[0],turns.CROP,4*TILE_BYTES,box)
    assert op.advance(book.planes[0],16)
    var record = pixel_wire.transform(1,op)
    assert len(record) == pixel_wire.CROP_BYTES
    for failure in range(6):
        var bad = record.copy()
        if failure == 0:
            _ = bad.pop()
        elif failure == 1:
            bad.append(0)
        elif failure == 2:
            bad[3] = turns.RIGHT
        elif failure == 3:
            bad[12] = 10
        elif failure == 4:
            bad[16] = 71
        else:
            bad[4] = 0
            bad[12] = 140
            bad[16] = 70
        refused(book,cold,bad^)
    var before = book.pixel_bytes()
    var limit = book.pixel_budget
    book.pixel_budget = before+2*TILE_BYTES-1
    refused(book,cold,record.copy())
    book.pixel_budget = limit
    cold.apply(book,record^)
    assert book.layers[1].origin == PixelOrigin(-32,7)
    assert book.planes[0].width == 120 and book.planes[0].height == 65
    assert book.planes[0].sample(0,5) == 0xAA112200
    assert book.planes[0].sample(119,64) == 0xAABBCC44
    assert book.pixel_bytes() == before+2*TILE_BYTES
    book.undo()
    assert book.layers[1].origin == origin and book.planes[0].width == 140
    assert book.planes[0].sample(130,64) == 0xFF00FFFF
    book.redo()
    assert book.planes[0].width == 120 and book.layers[1].origin == PixelOrigin(-32,7)


def check_transform() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,66,65))
    book.add_pixel_layer(66,65)
    preview(book)
    assert book.commit_pixels()
    var origin = PixelOrigin(-18,13)
    book.move_pixels(1,origin)
    var before = book.pixel_bytes()
    var right = pixel_wire.transform(1,turns.RIGHT)
    var left = pixel_wire.transform(1,turns.LEFT)
    for i in range(4):
        var bad = right.copy()
        bad[i] = 255
        refused(book,cold,bad^)
    refused(book,cold,pixel_wire.transform(2,turns.RIGHT))
    book.pixel_budget = before+TILE_BYTES-1
    refused(book,cold,right.copy())
    book.pixel_budget = 64*TILE_BYTES
    cold.apply(book,right.copy())
    assert book.planes[0].sample(0,65) == 0xABCDEFFF
    assert book.planes[0].sample(63,1) == 0x12345600
    assert book.layers[1].origin == PixelOrigin(-17,12)
    var after = book.pixel_bytes()
    assert after == before+book.planes[0].payload_bytes()
    book.begin_pixels(1)
    book.planes[0].put(0,65,0xF1F2F3FF)
    assert book.commit_pixels()
    book.duplicate_pixels(1)
    cold.apply(book,left.copy())
    cold.apply(book,pixel_wire.transform(2,turns.FLIP_X))
    var peak = book.pixel_bytes()
    for _ in range(2):
        assert book.layers[1].origin == origin and book.planes[0].width == 66
        assert book.planes[0].sample(65,64) == 0xF1F2F3FF
        assert book.planes[1].sample(64,65) == 0xF1F2F3FF
        for _ in range(4):
            book.undo()
        assert book.pixel_bytes() == peak
        assert book.planes[0].sample(0,65) == 0xABCDEFFF
        book.undo()
        assert book.planes[0].sample(65,64) == 0xABCDEFFF
        assert book.layers[1].origin == origin
        assert book.pixel_bytes() == peak
        for _ in range(5):
            book.redo()
    for _ in range(5):
        book.undo()
    book.move_pixels(1,PixelOrigin(MAX_SIDE,0))
    assert not book.can_redo() and book.pixel_bytes() == before
    refused(book,cold,right.copy())
    book.undo()
    book.undo()
    book.undo()
    assert book.planes[0].tile_count() == 0


def check_selection() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,130,65))
    book.add_pixel_layer(MAX_SIDE,MAX_SIDE)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xFA1212FF)
    book.planes[0].put(63,0,0xAB01AB00)
    book.planes[0].put(64,0,0x12345600)
    book.planes[0].put(65,0,0x00FF0080)
    book.planes[0].put(66,0,0xDEADBE00)
    book.planes[0].put(MAX_SIDE-1,MAX_SIDE-1,0xFFFFFFFF)
    assert book.commit_pixels()
    var origin = PixelOrigin(-14,71)
    book.move_pixels(1,origin)
    var style = LayerStyle(True,False,42,alpha_locked=True)
    assert book.change_layer(1,style)
    var region = PixelMarquee(-14,71,51.5,135,False,False)
    var copy = pixel_wire.SelectionCopy(book,region)
    assert not copy.advance(book,1)
    assert not copy.advance(book,1)
    assert book.current_layer == 1 and book.pixel_bytes() == 3*TILE_BYTES
    assert copy.advance(book,1)
    var record = copy^.publish(book)
    # One whole tile and three runs per row (full / half / clear) on its neighbor.
    assert len(record) == pixel_wire.HEADER+2*pixel_wire.TILE_HEADER+64*9
    for _ in range(2):
        assert book.layers[2].style == style and book.layers[2].origin == origin
        assert book.planes[1].tile_count() == 2 and book.pixel_bytes() == 5*TILE_BYTES
        assert book.planes[1].sample(0,0) == 0xFA1212FF
        assert book.planes[1].sample(63,0) == 0xAB01AB00
        assert book.planes[1].sample(64,0) == 0x12345600
        assert book.planes[1].sample(65,0) == 0x00FF0040
        assert book.planes[1].sample(66,0) == 0
        assert book.planes[1].sample(MAX_SIDE-1,MAX_SIDE-1) == 0
        assert book.planes[0].sample(65,0) == 0x00FF0080
        assert book.planes[0].sample(66,0) == 0xDEADBE00
        book.undo()
        assert len(book.layers) == 2 and book.can_redo()
        var bad = record.copy()
        _ = bad.pop()
        refused(book,cold,bad^)
        bad = record.copy()
        bad.append(0)
        refused(book,cold,bad^)
        for i in [2,3,4,7,8,9,10]:
            bad = record.copy()
            bad[i] = 255
            refused(book,cold,bad^)
        var shared: List[UInt8] = [pixel_wire.COPY_AREA,pixel_wire.SRGB8_V1,1,2,0,0,0,
                                0,0,0,0,0,0,0,0,0,0,0,0]
        refused(book,cold,shared^)
        for run in [0,1,4096,4097]:
            var partial: List[UInt8] = [pixel_wire.COPY_AREA,pixel_wire.SRGB8_V1,1,1,0,0,0,
                                      0,0,0,0,1,0,UInt8(run & 255),UInt8(run >> 8),0]
            refused(book,cold,partial^)
        var payload = book.pixel_bytes()
        book.pixel_budget = payload+2*TILE_BYTES-1
        refused(book,cold,record.copy())
        for choice in range(3):
            var failed = False
            try:
                var other = pixel_wire.SelectionCopy(
                    book,region if choice < 2 else PixelMarquee(23,222,40,279,True,False),
                    pixel_wire.HEADER if choice == 1 else 1024)
                _ = other.advance(book,10)
            except:
                failed = True
            assert failed and book.can_redo() and book.pixel_bytes() == payload
            book.pixel_budget = 64*TILE_BYTES
        cold.apply(book,record.copy())
    book.undo()
    book.redo()
    assert book.planes[1].sample(65,0) == 0x00FF0040
    # Ellipse and inverse must agree with analytic coverage at every pixel,
    # including partial tiles on the right and bottom.
    for mode in range(8):
        var inverted = mode%2 == 1
        var radius = 17 if mode >= 2 else 0
        var small = Studio()
        small.add_pixel_layer(193,179)
        small.begin_pixels(1)
        for y in range(179):
            for x in range(193):
                small.planes[0].put(x,y,0xFFFFFFFF)
        assert small.commit_pixels()
        var oval = PixelMarquee(0.25,-5.1,192.8,184.1,True,inverted,radius)
        var bounds = turns.crop_bounds(small.planes[0],PixelMarquee(15.5,20,95,165,True,False,radius))
        assert bounds.x == max(0,15-radius) and bounds.y == 20-radius
        assert bounds.right == 95+radius and bounds.bottom == min(179,165+radius)
        if mode >= 6:
            oval = PixelMarquee.polygon([PixelVertex(3.25,0),PixelVertex(185,168),
                                         PixelVertex(192,12),PixelVertex(0,173.25)],radius)
            oval.inverted = inverted
        if mode >= 4:
            var cut = PixelMarquee(23.75,26,137,140,False,False)
            oval = oval.combined(cut,modes.SUBTRACT)
            oval = oval.combined(PixelMarquee(172,166,193,179,True,False),modes.ADD)
            small.move_pixels(1,PixelOrigin(-29,31))
        var page = oval.local(29,-31) if mode >= 4 else oval
        var area = pixel_wire.SelectionCopy(small,page)
        assert area.advance(small,16)
        var saved = area^.publish(small)
        small.undo()
        pixel_wire.decode(small,saved^)
        for y in range(179):
            for x in range(193):
                var weight = UInt32(oval.coverage(x,y))
                var expected = UInt32(0xFFFFFF00) | weight if weight else UInt32(0)
                assert small.planes[1].sample(x,y) == expected


def check_duplicate() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,66,65))
    cold.apply(book,pixel_wire.create(1,66,65))
    preview(book)
    assert book.commit_pixels()
    var origin = PixelOrigin(-14,71)
    book.move_pixels(1,origin)
    var record = pixel_wire.duplicate(1)
    assert len(record) == pixel_wire.DUPLICATE_BYTES
    refused(book,cold,[pixel_wire.DUPLICATE,pixel_wire.SRGB8_V1])
    refused(book,cold,[pixel_wire.DUPLICATE,pixel_wire.SRGB8_V1,1,1])
    for i in [1,2]:
        var bad = record.copy()
        bad[i] = 0
        refused(book,cold,bad^)
    refused(book,cold,pixel_wire.duplicate(2))
    assert book.change_layer(1,LayerStyle(True,True,100))
    refused(book,cold,record.copy())
    assert book.change_layer(1,LayerStyle(False,False,100))
    refused(book,cold,record.copy())
    var style = LayerStyle(True,False,42,alpha_locked=True)
    assert book.change_layer(1,style)
    assert book.change_layer(2,LayerStyle(True,False,100))
    assert book.move_layer(1,0)
    var before = book.pixel_bytes()
    book.pixel_budget = 2*before-1
    refused(book,cold,record.copy())
    book.pixel_budget = 2*before
    cold.apply(book,record.copy())
    assert book.pixel_bytes() == 2*before and book.order.at(3) == 3
    assert book.layers[3].plane == 1 and not book.planes[1].can_undo()
    assert book.planes[1].sample(1,1) == 0x12345600
    book.pixel_budget += 2*TILE_BYTES
    book.begin_pixels(3)
    book.planes[1].put(65,64,0x112233FF)
    assert book.commit_pixels()
    book.begin_pixels(1)
    book.planes[0].put(65,64,0x556677FF)
    assert book.commit_pixels()
    for _ in range(2):
        assert book.planes[1].sample(65,64) == 0x112233FF
        assert book.planes[0].sample(65,64) == 0x556677FF
        book.undo()
        book.undo()
        assert book.planes[1].sample(65,64) == 0xABCDEFFF
        book.undo()
        assert book.current_layer == 1 and len(book.layers) == 3
        assert book.planes[0].sample(65,64) == 0xABCDEFFF
        refused(book,cold,record.copy())
        book.redo()
        assert book.current_layer == 3 and book.layers[3].origin == origin
        assert book.layers[3].style == style and book.order.at(0) == 1
        book.redo()
        book.redo()
    book.undo()
    book.undo()
    book.undo()
    book.move_pixels(1,PixelOrigin(1,2))
    assert not book.can_redo() and book.pixel_bytes() == before
    assert len(book.planes) == 1 and book.pixel_cursor == len(book.pixel_edits)


def check_place() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,200,200))
    var plane = PixelPlane(65,69,2*TILE_BYTES)
    var empty = pixel_wire.place(plane,1)
    plane.begin()
    plane.put(0,0,0x12345600)
    plane.put(64,68,0xFEDCBA80)
    plane.install_initial()
    var data = pixel_wire.place(plane,1)
    var failed = False
    try:
        _ = pixel_wire.place(plane,1,len(data)-1)
    except:
        failed = True
    assert failed
    book.place_pixels(plane^)
    assert book.cursor == 1 and book.current_layer == 1
    book.undo()
    assert not book.has_pixels() and book.can_redo()
    for n in range(len(data)):
        var short = List[UInt8]()
        for j in range(n):
            short.append(data[j])
        refused(book,cold,short^)
    var bad = data.copy()
    bad.append(0)
    refused(book,cold,bad^)
    bad = data.copy()
    bad[2] = 2
    refused(book,cold,bad^)
    bad = data.copy()
    bad[11] = 1
    refused(book,cold,bad^)
    book.pixel_budget = 4*TILE_BYTES-1
    refused(book,cold,data.copy())
    book.redo()
    assert book.planes[0].sample(64,68) == 0xFEDCBA80
    book.undo()
    book.pixel_budget = 4*TILE_BYTES
    cold.apply(book,data^)
    assert len(book.planes) == 1 and book.pixel_bytes() == 2*TILE_BYTES
    assert book.planes[0].sample(0,0) == 0x12345600
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x89ABCDEF)
    assert book.commit_pixels()
    book.undo()
    book.undo()
    book.redo()
    assert book.planes[0].sample(0,0) == 0x12345600
    book.redo()
    assert book.planes[0].sample(0,0) == 0x89ABCDEF
    book.undo()
    book.undo()
    cold.apply(book,empty^)
    assert not book.can_redo() and not book.pixel_bytes() and book.is_pixel(1)
    assert book.planes[0].width == 65 and book.planes[0].height == 69


def check_alpha_lock() raises:
    var book = Studio()
    var reader = Recovery()
    reader.apply(book,encode_archive(book,129,1))
    var flags = pixel_wire.LOCK_ALPHA | UInt8(1)
    refused(book,reader,[LAYER_RECORD,0,100,flags])
    refused(book,reader,[LAYER_RECORD,1,100,flags])
    var plane = PixelPlane(129,1,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x12345600)
    plane.put(1,0,0x0000FF40)
    plane.put(2,0,0x0000FFFF)
    plane.install_initial()
    reader.apply(book,pixel_wire.place(plane,1))
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x10101000)
    var hidden = pixel_wire.encode(book)
    book.cancel_pixels()
    book.begin_pixels(1)
    book.planes[0].put(1,0,0x0000FF41)
    var changed = pixel_wire.encode(book)
    book.cancel_pixels()
    reader.apply(book,[LAYER_RECORD,1,100,flags])
    assert book.layers[1].style.alpha_locked
    refused(book,reader,hidden^)
    refused(book,reader,changed^)
    book.begin_pixels(1)
    assert not book.change_layer(1,LayerStyle(True,False,100))
    book.planes[0].paint(0,0,0xFFFFFFFF,once=True)
    book.planes[0].paint(128,0,0xFFFFFFFF,once=True)
    book.planes[0].paint(1,0,0xFFFFFFFF,erase=True,once=True)
    assert book.pixel_bytes() == TILE_BYTES
    assert not book.commit_pixels()
    book.begin_pixels(1)
    for x in range(3):
        book.planes[0].paint(x,0,0xFF000080,once=True)
        book.planes[0].paint(x,0,0xFF000080,once=True)
    var paint = pixel_wire.encode(book)
    assert book.commit_pixels()
    assert book.planes[0].sample(0,0) == 0x12345600
    assert book.planes[0].sample(1,0) == 0x80007F40
    assert book.planes[0].sample(2,0) == 0x80007FFF
    book.undo()
    book.undo()
    assert not book.layers[1].style.alpha_locked
    book.redo()
    assert book.layers[1].style.alpha_locked
    reader.apply(book,paint^)
    assert not book.can_redo() and book.planes[0].sample(1,0) == 0x80007F40
    book.begin_pixels(1)
    var failed = False
    try:
        book.planes[0].put(1,0,0x80007F41)
    except:
        failed = True
    book.cancel_pixels()
    assert failed and book.planes[0].sample(1,0) == 0x80007F40


def minimum_row_bytes(colors: List[UInt32]) -> Int:
    # Independent forward reference. Try every last span of each prefix.
    var costs = List[Int](length=len(colors)+1,fill=0)
    for stop in range(1,len(colors)+1):
        var least = 4+4*stop
        var changed = UInt32(0)
        for start in range(stop-1,-1,-1):
            changed |= colors[start] ^ colors[stop-1]
            var count = stop-start
            var body = 4*count
            if changed == 0:
                body = 4
            elif (changed & 255) == 0:
                body = 1+3*count
            elif (changed >> 8) == 0:
                body = 3+count
            least = min(least,costs[start]+4+body)
        costs[stop] = least
    return costs[len(colors)]


def check_span_choices() raises:
    var book = Studio()
    book.add_pixel_layer(64,64)
    var expected = pixel_wire.HEADER+pixel_wire.TILE_HEADER
    book.begin_pixels(1)
    # Each length starts at a different column. Include repeated colors,
    # invisible gradients, varying opacity and mixed literal endpoints.
    for y in range(64):
        var row = List[UInt32]()
        for x in range(y+1):
            var color = UInt32(0x20304000)
            var part = (x+3*y)%23
            if part >= 19:
                color += UInt32(x*0x010203+1)
            elif part >= 12:
                color += UInt32(x+1)
            elif part >= 5:
                color += UInt32(x+1) << 16
            row.append(color)
            book.planes[0].put(63-y+x,y,color)
        expected += minimum_row_bytes(row)
    var refused_limit = False
    try:
        _ = pixel_wire.encode(book,expected-1)
    except:
        refused_limit = True
    assert refused_limit
    var record = pixel_wire.encode(book,expected)
    assert len(record) == expected
    assert book.commit_pixels()
    var restored = Studio()
    restored.add_pixel_layer(64,64)
    pixel_wire.decode(restored,record^)
    ref plane = book.planes[0]
    var placed = Studio()
    var image = pixel_wire.place(plane,1)
    assert len(image) == expected-pixel_wire.HEADER+pixel_wire.PLACE_HEADER
    pixel_wire.decode(placed,image^)
    var snapshot = pixel_wire.snapshot(plane,1,plane.stored_keys(),0)
    assert len(snapshot) == expected
    var copy = PixelPlane(64,64,TILE_BYTES)
    assert pixel_wire.load_snapshot(copy,1,1,snapshot) == 0
    for y in range(64):
        for x in range(64):
            var sample = plane.sample(x,y)
            assert restored.planes[0].sample(x,y) == sample
            assert placed.planes[0].sample(x,y) == sample
            assert copy.sample(x,y) == sample
    restored.undo()
    assert not restored.planes[0].tile_count()
    restored.redo()
    assert restored.planes[0].sample(63,63) == plane.sample(63,63)


def check_compact_replay() raises:
    var book = Studio()
    var restored = Studio()
    book.pixel_budget = 7*TILE_BYTES
    restored.pixel_budget = book.pixel_budget
    book.add_pixel_layer(129,65)
    restored.add_pixel_layer(129,65)
    for j in range(101):
        if j == 100:
            for _ in range(100):
                book.undo()
                restored.undo()
            assert not book.planes[0].tile_count() and not restored.planes[0].tile_count()
            for _ in range(6):
                book.redo()
                restored.redo()
            assert book.can_redo() and restored.can_redo()
        book.begin_pixels(1)
        for tile in range(3):
            var x = tile*64
            book.planes[0].put(x,63,UInt32((j+1)*256+tile))
            if tile < 2:
                book.planes[0].put(x+63,63,UInt32(j+1) << 24)
            # Replay never sees this restored row.
            book.planes[0].put(x,62,1)
            book.planes[0].put(x,62,0)
        var data = pixel_wire.encode(book)
        assert book.commit_pixels()
        pixel_wire.decode(restored,data^)
        var edits = 6 if j == 100 else j
        assert book.pixel_bytes() == 3*TILE_BYTES+5*edits*7
        assert restored.pixel_bytes() == book.pixel_bytes()
        for tile in range(3):
            assert restored.planes[0].sample(tile*64,63) == UInt32((j+1)*256+tile)
    assert not book.can_redo() and not restored.can_redo()
    book.undo()
    restored.undo()
    assert book.planes[0].sample(127,63) == 6<<24 and restored.planes[0].sample(127,63) == 6<<24
    assert book.planes[0].sample(0,63) == 6*256 and restored.planes[0].sample(0,63) == 6*256


def check_apply_mask() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,1025,1))
    book.add_pixel_layer(1025,1)
    book.begin_pixels(1)
    for x in range(0,1025,64):
        book.planes[0].put(x,0,0x11223380)
    assert book.commit_pixels()
    var record = pixel_wire.apply_mask(1)
    assert len(record) == 4
    refused(book,cold,record.copy())
    var black = LayerMask(ChannelRef(PixelChannel(1025,1,False)))
    var writer = pixel_wire.MaskChange(book,1,black)
    _ = writer^.publish(book)
    var bad = record.copy()
    bad.append(0)
    refused(book,cold,bad^)
    book.pixel_budget = book.pixel_bytes()+17*TILE_BYTES-1
    refused(book,cold,record.copy())
    assert book.planes[0].sample(0,0) == 0x11223380
    book.pixel_budget += 1
    cold.start_record(book,record.copy())
    for _ in range(2):
        assert not cold.resume_pixels(book)
        assert book.planes[0].sample(0,0) == 0x11223380 and book.planes[0].mask.enabled
    assert cold.resume_pixels(book)
    assert not book.planes[0].mask.present()
    assert book.planes[0].sample(1024,0) == 0x11223300
    refused(book,cold,record.copy())
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].mask.enabled and book.planes[0].sample(0,0) == 0x11223380
    cold.apply(book,[REDO_RECORD])
    assert not book.planes[0].mask.present() and book.planes[0].sample(0,0) == 0x11223300
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,[UNDO_RECORD])
    assert not book.planes[0].mask.present() and book.planes[0].sample(0,0) == 0x11223380


def check_mask_edits() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,1025,1))
    book.add_pixel_layer(1025,1)
    book.begin_pixels(1)
    book.planes[0].put(0,0,0x102030C0)
    assert book.commit_pixels()
    var channel = PixelChannel(1025,1,False)
    var row = List[UInt32](length=64,fill=0)
    row[0] = 128
    for x in range(0,1025,64):
        channel.add_alpha(x,0,row)
    var mask = LayerMask(ChannelRef(channel^))
    var empty = book.pixel_bytes()
    var failed = False
    try:
        var tiny = pixel_wire.MaskChange(book,1,mask,10)
        _ = tiny.advance(1)
    except:
        failed = True
    assert failed and not book.planes[0].mask.present()
    var writer = pixel_wire.MaskChange(book,1,mask)
    assert not writer.advance(16)
    assert not book.planes[0].mask.present()
    assert writer.advance(1)
    var record = writer^.publish(book)
    assert book.pixel_bytes() == empty+17*4096
    var bypass = pixel_wire.MaskChange(book,1,LayerMask(mask.channel,False))
    assert bypass.advance(1)
    var off = bypass^.publish(book)
    var turn_on = pixel_wire.MaskChange(book,1,mask)
    var on = turn_on^.publish(book)
    var drop = pixel_wire.MaskChange(book,1,LayerMask())
    var remove = drop^.publish(book)
    assert len(off) == 4 and len(on) == 4 and len(remove) == 4
    for _ in range(4):
        book.undo()
    assert book.pixel_bytes() == empty+17*4096 and not book.planes[0].mask.present()
    refused(book,cold,off.copy())
    refused(book,cold,remove.copy())
    var short = record.copy()
    _ = short.pop()
    refused(book,cold,short^)
    var extra = record.copy()
    extra.append(0)
    refused(book,cold,extra^)
    var bad = record.copy()
    bad[3] = 255
    refused(book,cold,bad^)
    book.pixel_budget = empty+34*4096-1
    refused(book,cold,record.copy())
    book.pixel_budget += 1
    var outdated = pixel_wire.MaskChange(book,1,mask)
    assert outdated.advance(17)
    var stale = pixel_wire.LayerReader(book,record.copy())
    while not stale.advance(book):
        pass
    book.redo()
    book.undo()
    failed = False
    try:
        stale.publish(book)
    except:
        failed = True
    assert failed and book.can_redo()
    failed = False
    try:
        _ = outdated^.publish(book)
    except:
        failed = True
    assert failed and book.can_redo() and not book.planes[0].mask.present()
    cold.start_record(book,record.copy())
    for _ in range(2):
        assert not cold.resume_pixels(book)
        assert not book.planes[0].mask.present() and book.can_redo()
    assert cold.resume_pixels(book)
    assert not book.can_redo() and book.planes[0].mask.enabled
    assert book.planes[0].mask.channel.coverage(1024,0,0) == 128
    assert book.planes[0].sample(0,0) == 0x102030C0
    assert book.pixel_bytes() == empty+17*4096
    book.pixel_budget = book.pixel_bytes()
    var active = book.planes[0].mask
    var inverse = pixel_wire.MaskChange(book,1,active.inverted(),4)
    var flipped = inverse^.publish(book)
    assert len(flipped) == 4 and book.pixel_bytes() == book.pixel_budget
    assert not book.planes[0].mask.channel.coverage(-1,0,0)
    assert book.planes[0].mask.channel.coverage(1024,0,0) == 127
    assert book.planes[0].mask.channel.coverage(1,0,0) == 255
    assert active.channel.coverage(1024,0,0) == 128
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].mask == active
    cold.apply(book,[REDO_RECORD])
    assert book.planes[0].mask.channel.coverage(1024,0,0) == 127
    cold.apply(book,flipped^)
    assert book.planes[0].mask.channel.coverage(1024,0,0) == 128
    assert book.pixel_bytes() == book.pixel_budget
    refused(book,cold,on.copy())
    cold.apply(book,off.copy())
    assert not book.planes[0].mask.enabled
    refused(book,cold,off^)
    cold.apply(book,on^)
    assert book.planes[0].mask.enabled
    cold.apply(book,remove^)
    assert not book.planes[0].mask.present()
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].mask.enabled and book.pixel_bytes() == book.pixel_budget
    book.pixel_budget += empty+17*4096
    cold.apply(book,pixel_wire.duplicate(1))
    assert book.planes[1].mask == book.planes[0].mask
    assert book.pixel_bytes() == book.pixel_budget
    cold.apply(book,[UNDO_RECORD])
    book.pixel_budget += empty+17*4096
    var copy = pixel_wire.SelectionCopy(book,PixelMarquee(0,0,1,1,False,False))
    assert copy.advance(book,1)
    var area = copy^.publish(book)
    book.undo()
    cold.apply(book,area^)
    assert book.planes[1].mask == book.planes[0].mask
    assert book.planes[1].sample(0,0) == 0x102030C0
    var white = LayerMask(ChannelRef(PixelChannel(1025,1,True)))
    var uniform = pixel_wire.MaskChange(book,1,white)
    assert uniform.advance(0)
    var solid = uniform^.publish(book)
    book.undo()
    cold.apply(book,solid^)
    assert book.planes[0].mask.payload_bytes() == 0
    assert book.planes[0].mask.channel.coverage(1024,0,0) == 255
    assert book.planes[1].mask.channel.coverage(1024,0,0) == 128


def main() raises:
    var book = Studio()
    check_apply_mask()
    check_mask_edits()
    check_span_choices()
    check_compact_replay()
    check_alpha_lock()
    check_patch_batches()
    check_layer_batches()
    check_crop()
    check_rotation_and_shear()
    check_size_drags()
    check_size_controls()
    check_scale_anchors()
    check_scale()
    check_mask_turn()
    check_turn_batches()
    check_transform()
    check_selection()
    check_duplicate()
    check_move()
    check_place()
    check_channels()
    check_edges()
    var cold = Recovery()
    var header = encode_archive(book,66,65)
    cold.apply(book,header^)
    var create = pixel_wire.create(1,66,65)
    var bad = create.copy()
    bad[3] = 0
    refused(book,cold,bad^)
    cold.apply(book,create.copy())
    refused(book,cold,create^)
    assert book.is_pixel(1) and book.pixel_count == 1
    preview(book)
    var data = pixel_wire.encode(book)
    # Two repeats and a pair of transparent colors sharing one alpha.
    assert len(data) == 46 and data[3] == 2 and data[16] == 128
    var failed = False
    try:
        _ = pixel_wire.encode(book,len(data)-1)
    except:
        failed = True
    assert failed and pixel_wire.encode(book,len(data)) == data
    book.cancel_pixels()
    cold.apply(book,data.copy())
    assert book.pixel_bytes() == 2*TILE_BYTES and book.cursor == 2
    assert book.planes[0].sample(62,0) == 0xFF00FF80 and book.planes[0].sample(63,0) == 0xFF00FF80
    assert book.planes[0].sample(1,1) == 0x12345600 and book.planes[0].sample(2,1) == 0xABCDEF00
    assert book.planes[0].sample(65,64) == 0xABCDEFFF
    refused(book,cold,data.copy())
    preview(book)
    assert not len(pixel_wire.encode(book)) and not book.commit_pixels()
    var ink = List[UInt8]()
    var points: List[InkVertex] = [InkVertex(2,3,1)]
    ink_wire._append(ink,points,0,0xFA0080FF,ink_wire.measure(points,False))
    cold.apply(book,ink.copy())
    ink[1] = 1
    refused(book,cold,ink^)
    assert book.cursor == 3 and len(book.marks) == 1
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,[UNDO_RECORD])
    assert book.cursor == 1 and book.can_redo() and not len(book.marks)
    var prefix = List[UInt8]()
    for i in range(len(data)):
        refused(book,cold,prefix.copy())
        prefix.append(data[i])
    for i in range(12):
        bad = data.copy()
        if i == 0:
            bad[1] = 2
        elif i == 1:
            bad[2] = 0
        elif i == 2:
            bad[3] = 255
        elif i == 3:
            bad[11] = 0
        elif i == 4:
            bad[15] = 0
        elif i == 5:
            bad[13] = 63
        elif i == 6:
            bad[21] = 63
        elif i == 7:
            bad[32] = 0
            bad[34] = 0
        elif i == 8:
            bad[38] = 2
        elif i == 9:
            bad[38] = 64
        elif i == 10:
            bad[39] = 16
        else:
            bad.append(0)
        refused(book,cold,bad^)
        assert not book.planes[0].sample(62,0) and not book.planes[0].sample(65,64)
    book.pixel_budget = 3*TILE_BYTES
    refused(book,cold,data.copy())
    cold.apply(book,[REDO_RECORD])
    cold.apply(book,[REDO_RECORD])
    assert book.planes[0].sample(65,64) == 0xABCDEFFF and len(book.marks) == 1
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,[UNDO_RECORD])
    book.pixel_budget = 4*TILE_BYTES
    cold.apply(book,data^)
    assert book.cursor == 2 and not book.can_redo() and book.pixel_bytes() == 2*TILE_BYTES
    assert book.change_layer(1,LayerStyle(True,True,100))
    refused(book,cold,prefix^)
    print("Mixed journal, bounded patch encoding, invalid spans and atomic recovery passed")
