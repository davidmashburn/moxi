"""A large reversible RGB edit should leave room to keep drawing."""
from moxi.pixel_tiles import PixelPlane, TILE_SIDE, TILE_BYTES
from moxi.pixel_adjustment import PixelAdjustment, NEGATIVE, LEVELS
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi_vector.studio import Studio
import pixel_wire


comptime HIDDEN = UInt32(0x12345600)
comptime COLOR = UInt32(0xB0417EFF)
comptime FAINT = UInt32(0x00552A01)
comptime FLIP = UInt32(0xFFFFFF00)
comptime RED = UInt32(0xFF000000)
comptime COUNT = 257
comptime WIDTH = TILE_SIDE*(COUNT-1)+5
comptime SIZE = COUNT*TILE_BYTES
comptime DELTA = COUNT*4


def setup(mut book: Studio) raises:
    var plane = PixelPlane(WIDTH,TILE_SIDE,SIZE)
    plane.begin()
    for i in range(COUNT):
        var x = i*TILE_SIDE
        plane.put(x,0,HIDDEN)
        plane.put(x+1,0,COLOR)
        plane.put(x+4,TILE_SIDE-1,FAINT)
    plane.install_initial()
    book.place_pixels(plane^)


def verify(plane: PixelPlane, mask: UInt32) raises:
    for i in range(COUNT):
        var x = i*TILE_SIDE
        assert plane.sample(x,0) == HIDDEN
        assert plane.sample(x+1,0) == (COLOR ^ mask)
        assert plane.sample(x+2,0) == 0
        assert plane.sample(x+4,TILE_SIDE-1) == (FAINT ^ mask)


def adjust(mut book: Studio, layer: Int, split: Bool) raises -> List[UInt8]:
    book.begin_pixels(layer)
    var levels = PixelLevels()
    levels.red = LevelRange(0,255,100,255,0)
    ref plane = book.planes[book.layers[layer].plane]
    var edit = PixelAdjustment(plane,LEVELS if split else NEGATIVE,0 if split else 100,levels=levels)
    while not edit.advance(plane,8):
        pass
    var writer = pixel_wire.PatchWriter(book,772)
    writer.prefer_command(book,edit)
    var data = writer.finish(book)
    assert len(data) == (772 if split else 260)
    assert book.commit_pixels()
    return data^


def replay() raises:
    var book = Studio()
    setup(book)
    var cold = Studio()
    pixel_wire.decode(cold,pixel_wire.place(book.planes[0],1))
    book.pixel_budget = 2*SIZE+DELTA
    cold.pixel_budget = book.pixel_budget
    for step in range(2):
        var data = adjust(book,1,step == 1)
        pixel_wire.decode(cold,data^)
        var diff = FLIP if step == 0 else FLIP ^ RED
        verify(book.planes[0],diff)
        verify(cold.planes[0],diff)
        assert book.pixel_bytes() == SIZE+(step+1)*DELTA
        assert cold.pixel_bytes() == book.pixel_bytes()
    var twin = book.planes[0].duplicate(SIZE)
    for _ in range(3):
        book.undo()
        verify(book.planes[0],FLIP)
        book.undo()
        verify(book.planes[0],0)
        verify(twin,FLIP ^ RED)
        book.redo()
        book.redo()
        verify(book.planes[0],FLIP ^ RED)
        assert book.pixel_bytes() == SIZE+2*DELTA
    cold.undo()
    cold.undo()
    verify(cold.planes[0],0)
    cold.begin_pixels(1)
    cold.planes[0].put(0,0,COLOR)
    assert cold.commit_pixels() and not cold.can_redo()
    assert cold.pixel_bytes() == SIZE+TILE_BYTES


def exceptions() raises:
    var book = Studio()
    setup(book)
    book.duplicate_pixels(1)
    _ = adjust(book,2,False)
    assert book.pixel_bytes() == 3*SIZE
    verify(book.planes[0],0)
    verify(book.planes[1],FLIP)
    book.undo()
    verify(book.planes[1],0)
    book.begin_pixels(1)
    for i in range(COUNT):
        var x = i*TILE_SIDE
        book.planes[0].put(x+1,0,COLOR ^ RED)
        if i == 0:
            continue  # A visible outlier at the end of the tile.
        var tail = FAINT ^ RED
        if i == 1:
            tail ^= 1  # Alpha change.
        if i == 2:
            book.planes[0].put(x,0,HIDDEN ^ RED)
        if i == 3:
            tail ^= 0x00010000  # Different RGB bits.
        book.planes[0].put(x+4,TILE_SIDE-1,tail)
    assert book.commit_pixels()
    assert book.pixel_bytes() == 2*SIZE+4*TILE_BYTES+(COUNT-4)*4
    book.undo()
    verify(book.planes[0],0)
    book.redo()
    assert book.planes[0].sample(4,TILE_SIDE-1) == FAINT
    assert book.planes[0].sample(2*TILE_SIDE,0) == (HIDDEN ^ RED)


def main() raises:
    replay()
    exceptions()
    print("Passed uniform RGB history, partial edges, hidden color, alpha, replay, branching and duplicates")
