"""Exercise dense pixel undo on each subset of RGBA, including hidden RGB."""
from std.bit import pop_count
from std.sys import argv
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi_vector.studio import Studio
import pixel_wire


def sample(x: Int, y: Int, channels: Int) -> UInt32:
    var i = x+97*y
    var value = UInt32(0x32456B00) | UInt32(255 if i%5 else 0)
    # Leave scattered gaps and entire untouched rows, including the first.
    if y%11 and i%13:
        for k in range(4):
            if (channels >> k) & 1:
                value ^= UInt32(1+(i*(2*k+1)+31*k)%255) << UInt32(8*k)
    return value


def paint(mut book: Studio, channels: Int) raises:
    book.begin_pixels(1)
    var row = List[UInt32](length=TILE_SIDE,fill=0)
    for base in range(0,book.planes[0].width,TILE_SIDE):
        for y in range(TILE_SIDE):
            for j in range(TILE_SIDE):
                row[j] = sample(base+j,y,channels)
            book.planes[0].put_run(base,y,row,TILE_SIDE)


def check(plane: PixelPlane, channels: Int) raises:
    for y in range(TILE_SIDE):
        for x in range(plane.width):
            if plane.sample(x,y) != sample(x,y,channels):
                raise Error("Dense undo changed a sample")


def run(n: Int, channels: Int, measure: Bool) raises:
    var book = Studio()
    book.add_pixel_layer(n*TILE_SIDE,TILE_SIDE)
    paint(book,0)
    var initial = pixel_wire.encode(book)
    if not book.commit_pixels():
        raise Error("Missing base")
    var start = book.pixel_bytes()
    paint(book,channels)
    var patch = pixel_wire.encode(book)
    var wire = len(patch)
    var t = perf_counter_ns()
    if not book.commit_pixels():
        raise Error("Missing edit")
    var commit = perf_counter_ns()-t
    var extra = book.pixel_bytes()-start
    var stored = Int(pop_count(UInt32(channels)))
    var per_tile = TILE_BYTES if n > 64 or stored == 4 else stored*(TILE_SIDE*TILE_SIDE+1)
    if extra != n*per_tile:
        raise Error("Unexpected history size")
    var edited = book.planes[0].duplicate(book.pixel_budget)
    book.undo()
    check(book.planes[0],0)
    check(edited,channels)
    var original = book.planes[0].duplicate(book.pixel_budget)
    book.redo()
    check(book.planes[0],channels)
    check(original,0)
    if measure:
        comptime pairs = 20
        t = perf_counter_ns()
        for _ in range(pairs):
            book.undo()
            book.redo()
        var pair = (perf_counter_ns()-t)//pairs
        print("planes",channels,n,extra,wire,commit,pair)
        check(book.planes[0],channels)
    if book.pixel_bytes() != start+extra:
        raise Error("Undo changed the history size")
    var fresh = Studio()
    fresh.add_pixel_layer(n*TILE_SIDE,TILE_SIDE)
    pixel_wire.decode(fresh,initial^)
    pixel_wire.decode(fresh,patch^)
    if fresh.pixel_bytes() != start+extra:
        raise Error("Replay changed the history size")
    check(fresh.planes[0],channels)
    fresh.undo()
    check(fresh.planes[0],0)
    fresh.redo()
    check(fresh.planes[0],channels)


def main() raises:
    if len(argv()) == 1:
        for channels in range(1,16):
            run(1,channels,False)
        for n in range(64,66):
            run(n,8,False)
            run(n,14,False)
        print("Passed dense RGBA subsets, duplicates, undo, replay and large edits")
    elif len(argv()) == 2 and argv()[1] == "--measure":
        # Channel mask, tiles, added history bytes, patch bytes,
        # commit ns and mean ns per warm undo/redo pair.
        for k in range(1,5):
            run(64,16-(1 << (4-k)),True)
    else:
        raise Error("Expected --measure")
