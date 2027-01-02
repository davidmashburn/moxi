"""Bounded replay of RGB tables, monochrome and Colorize, with exact patch fallback."""
from moxi.pixel_adjustment import GRADIENT_MAP, PixelAdjustment, NEGATIVE, LEVELS, COLORIZE, GRAYSCALE, THRESHOLD
from moxi.pixel_color import GrayMode
from moxi.pixel_threshold import ThresholdOptions, VALUE
from moxi.pixel_colorize import PixelColorize
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.archive import encode_archive
from moxi_vector.studio import Studio
from recovery import Recovery
import pixel_wire


comptime TILES = 80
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


def start_layer(mut book: Studio, mut cold: Recovery) raises -> PixelPlane:
    var source = PixelPlane(WIDTH,3,TILES*TILE_BYTES)
    source.begin()
    for x in range(WIDTH):
        source.put(x,0,0x80A0C0FF)
        source.put(x,1,0x60708080)
        source.put(x,2,0xFEFEFE00)
    source.install_initial()
    cold.apply(book,encode_archive(book,WIDTH,3))
    cold.apply(book,pixel_wire.place(source,1))
    book.layers[1].style.alpha_locked = True
    book.begin_pixels(1)
    return source^


def replay_at_limit(mut book: Studio, mut cold: Recovery, var data: List[UInt8]) raises:
    book.pixel_budget = book.pixel_bytes()+(TILES-1)*TILE_BYTES
    rejects(book,cold,data.copy())
    book.pixel_budget += TILE_BYTES
    cold.start_record(book,data^)
    for i in range(TILES//pixel_wire.TILES_PER_BLOCK-1):
        assert not cold.resume_pixels(book)
        assert book.can_redo() and book.planes[0].sample(i*TILE_SIDE,0) == 0x80A0C0FF
    assert cold.resume_pixels(book)
    assert not book.can_redo()


def run(split: Bool) raises:
    var book = Studio()
    var cold = Recovery()
    var source = start_layer(book,cold)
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
    replay_at_limit(book,cold,data^)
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


def point_edit(kind: Int, options: ThresholdOptions = ThresholdOptions(),
               gray: GrayMode = GrayMode.LUMA) raises:
    var book = Studio()
    var cold = Recovery()
    _ = start_layer(book,cold)
    var tint = PixelColorize(360,100,-25) if kind == COLORIZE else PixelColorize()
    var amount = 37 if kind == GRAYSCALE else 156 if kind == THRESHOLD else 0
    var edit = PixelAdjustment(book.planes[0],kind,amount,colorize=tint,threshold=options,gray_mode=gray)
    assert not edit.advance(book.planes[0],1)
    assert not edit.finished_colorize(book.planes[0])
    assert not edit.finished_monochrome(book.planes[0])
    assert edit.advance(book.planes[0],TILES)
    var first = book.planes[0].sample(0,0)
    var second = book.planes[0].sample(0,1)
    if kind == COLORIZE:
        assert edit.finished_colorize(book.planes[0]).value() == tint
        assert first == 0xEA0000FF and second == 0xA5000080
    elif kind == GRAYSCALE:
        var opaque = [0x8A9FB3FF,0x8B9FB3FF,0x8CA0B4FF,0x8CA0B4FF,0x98ACC0FF]
        var translucent = [0x656F7980,0x656F7980,0x66707A80,0x66707A80,0x6C768080]
        assert Int(first) == opaque[gray.value] and Int(second) == translucent[gray.value]
    elif options.channel == VALUE:
        # Both values miss the range, one above and one below.
        assert first == 0x000000FF and second == 0x00000080
    else:
        # Exactly at the cutoff and below it.
        assert first == 0xFFFFFFFF and second == 0x00000080
    var writer = pixel_wire.PatchWriter(book,7)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    assert len(data) == 7 and data[1] == 1 and data[2] == 1
    if kind == COLORIZE:
        assert data[0] == 106 and data[3] == 104 and data[4] == 1 and data[5] == 100 and data[6] == 75
    else:
        assert data[0] == 107 and Int(data[3]) == (1 if kind == GRAYSCALE else 2)
        assert Int(data[4]) == amount and Int(data[5]) == (0 if kind == GRAYSCALE else options.upper)
        assert Int(data[6]) == (gray.value if kind == GRAYSCALE else options.channel)
    assert book.commit_pixels()
    assert not edit.finished_colorize(book.planes[0]) and not edit.finished_monochrome(book.planes[0])
    book.undo()
    if kind == GRAYSCALE:
        var over = data.copy()
        over[4] = 101
        rejects(book,cold,over^)
    for i in range(7):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[1] = 0
        elif i == 3:
            bad[2] = 0
        elif i == 4:
            bad[3] = 105 if kind == COLORIZE else 0
        elif i == 5:
            bad[5] = 101 if kind == COLORIZE else 1
        else:
            bad[6] = 201
        rejects(book,cold,bad^)
    replay_at_limit(book,cold,data^)
    for x in range(WIDTH):
        assert book.planes[0].sample(x,0) == first
        assert book.planes[0].sample(x,1) == second
        assert book.planes[0].sample(x,2) == 0xFEFEFE00
    book.undo()
    book.pixel_budget += TILES*TILE_BYTES
    book.begin_pixels(1,PixelMarquee(0.5,0,WIDTH,3,False,False))
    var partial = PixelAdjustment(book.planes[0],kind,amount,colorize=tint,threshold=options,gray_mode=gray)
    assert partial.advance(book.planes[0],TILES)
    assert not partial.finished_colorize(book.planes[0]) and not partial.finished_monochrome(book.planes[0])
    var selected = pixel_wire.PatchWriter(book)
    selected.prefer_command(book,partial)
    assert selected.advance(book,TILES)
    var patch = selected.finish(book)
    var edge = book.planes[0].sample(0,0)
    assert patch[0] == pixel_wire.PATCH and edge != first and edge != 0x80A0C0FF
    book.cancel_pixels()
    cold.apply(book,patch^)
    assert book.planes[0].sample(0,0) == edge and book.planes[0].sample(1,0) == first


def map_cutoff(count: Int) raises:
    var book = Studio()
    var cold = Recovery()
    var source = PixelPlane(count*TILE_SIDE,1,count*TILE_BYTES)
    source.begin()
    for i in range(count):
        source.put(i*TILE_SIDE,0,0x80A0C0FF)
    source.install_initial()
    cold.apply(book,encode_archive(book,Float64(source.width),1))
    cold.apply(book,pixel_wire.place(source,1))
    book.begin_pixels(1)
    var edit = PixelAdjustment(book.planes[0],GRADIENT_MAP,0,
                               ramp=List[UInt32](length=256,fill=0xABCD00FF))
    assert edit.advance(book.planes[0],count)
    var writer = pixel_wire.PatchWriter(book,1027)
    writer.prefer_command(book,edit)
    assert writer.advance(book,count)
    var data = writer.finish(book)
    if count == 72:
        assert data[0] == pixel_wire.PATCH and len(data) == 1015
    else:
        assert data[0] == 108 and len(data) == 1027
    book.cancel_pixels()
    cold.apply(book,data^)
    assert book.planes[0].sample((count-1)*TILE_SIDE,0) == 0xABCD00FF


def gradient_map() raises:
    var book = Studio()
    var cold = Recovery()
    var source = start_layer(book,cold)
    var ramp = List[UInt32]()
    for i in range(256):
        ramp.append(UInt32(0xDB005480) | UInt32(i) << 16)
    var edit = PixelAdjustment(book.planes[0],GRADIENT_MAP,0,ramp=ramp)
    assert edit.advance(book.planes[0],TILES)
    var first = book.planes[0].sample(0,0)
    var second = book.planes[0].sample(0,1)
    assert first != 0x80A0C0FF and second != 0x60708080
    var failed = False
    try:
        var short = pixel_wire.PatchWriter(book,1026)
        short.prefer_command(book,edit)
    except:
        failed = True
    assert failed
    var writer = pixel_wire.PatchWriter(book,1027)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    assert len(data) == 1027 and data[0] == 108 and data[1] == 1 and data[2] == 1
    for i in range(256):
        var p = 3+4*i
        assert data[p] == 128 and data[p+1] == 84 and Int(data[p+2]) == i and data[p+3] == 219
    assert book.commit_pixels()
    book.undo()
    for i in range(4):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[1] = 0
        else:
            bad[2] = 0
        rejects(book,cold,bad^)
    replay_at_limit(book,cold,data^)
    for x in range(WIDTH):
        assert book.planes[0].sample(x,0) == first
        assert book.planes[0].sample(x,1) == second
        assert book.planes[0].sample(x,2) == 0xFEFEFE00
    book.undo()
    book.pixel_budget += TILES*TILE_BYTES
    book.begin_pixels(1,PixelMarquee(0.5,0,WIDTH,3,False,False))
    var partial = PixelAdjustment(book.planes[0],GRADIENT_MAP,0,ramp=ramp)
    assert partial.advance(book.planes[0],TILES)
    var selected = pixel_wire.PatchWriter(book)
    selected.prefer_command(book,partial)
    assert selected.advance(book,TILES)
    var patch = selected.finish(book)
    var edge = book.planes[0].sample(0,0)
    assert patch[0] == pixel_wire.PATCH and edge != first and edge != 0x80A0C0FF
    book.cancel_pixels()
    cold.apply(book,patch^)
    assert book.planes[0].sample(0,0) == edge and book.planes[0].sample(1,0) == first


def main() raises:
    run(False)
    run(True)
    map_cutoff(72)
    map_cutoff(73)
    gradient_map()
    point_edit(COLORIZE)
    for i in range(GrayMode.COUNT):
        point_edit(GRAYSCALE,gray=GrayMode(i))
    point_edit(THRESHOLD)
    point_edit(THRESHOLD,ThresholdOptions(191,VALUE))
    print("Gradient map, Monochrome, Colorize, shared and split RGB lookup replay, truncation, lock, budget, redo and feathered fallback passed")
