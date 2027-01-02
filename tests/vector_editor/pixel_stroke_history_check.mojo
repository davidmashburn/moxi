"""Measure history after a thin stroke crosses many already occupied tiles."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE
from moxi_vector.studio import Studio
import pixel_wire


comptime PAPER = UInt32(0xE0E0F0FF)
comptime INK = UInt32(0x401A2200)  # Hidden RGB must survive even a long stroke.
comptime DOT = 0
comptime LINE = 1
comptime COLUMN = 2
comptime DENSE = 3
comptime MIXED = 4


def base(mut book: Studio, count: Int) raises:
    book.add_pixel_layer(count*TILE_SIDE,TILE_SIDE)
    book.begin_pixels(1)
    var row = List[UInt32](length=TILE_SIDE,fill=PAPER)
    for tile in range(count):
        for y in range(TILE_SIDE):
            book.planes[0].put_run(tile*TILE_SIDE,y,row,TILE_SIDE)
    if not book.commit_pixels():
        raise Error("Missing base image")


def stroke(mut plane: PixelPlane, kind: Int) raises:
    var span = List[UInt32](length=TILE_SIDE,fill=INK)
    # Reverse tile order and touch unchanged rows. The journal omits no-ops.
    for i in range(plane.width//TILE_SIDE):
        var x = plane.width-(i+1)*TILE_SIDE
        if kind == DOT:
            plane.put(x,0,INK)
        elif kind == LINE:
            plane.put_run(x,32,span,TILE_SIDE)
        elif kind == COLUMN:
            for y in range(TILE_SIDE):
                plane.put_run(x,y,span,4)
        elif kind == DENSE:
            for y in range(TILE_SIDE):
                plane.put_run(x,y,span,TILE_SIDE)
        else:
            for y in range(4):
                plane.put_run(x,y,span,TILE_SIDE)
            for y in range(4,TILE_SIDE):
                plane.put(x,y,PAPER)
            if i%2:
                plane.put(x,4,INK)


def verify(plane: PixelPlane, kind: Int, edited: Bool) raises:
    for x in range(plane.width):
        var i = (plane.width-1-x)//TILE_SIDE
        for y in range(TILE_SIDE):
            var changed = ((x%TILE_SIDE == 0 and y == 0) if kind == DOT else
                           y == 32 if kind == LINE else x%TILE_SIDE < 4 if kind == COLUMN else
                           True if kind == DENSE else y < 4 or (i%2 == 1 and x%TILE_SIDE == 0 and y == 4))
            if plane.sample(x,y) != (INK if edited and changed else PAPER):
                raise Error("Unexpected pixel in long stroke")


def run(n: Int, kind: Int, measure: Bool) raises:
    var book = Studio()
    base(book,n)
    var initial = book.pixel_bytes()
    book.begin_pixels(1)
    stroke(book.planes[0],kind)
    var data = pixel_wire.encode(book)
    var start = perf_counter_ns()
    if not book.commit_pixels():
        raise Error("Missing stroke")
    var elapsed = perf_counter_ns()-start
    var extra = book.pixel_bytes()-initial
    if measure:
        comptime pairs = 16
        start = perf_counter_ns()
        for _ in range(pairs):
            book.undo()
            book.redo()
        var cost = (perf_counter_ns()-start)//pairs
        print("stroke",kind,n,extra,len(data),elapsed,cost)
        verify(book.planes[0],kind,True)
        return

    var per_tile = 7*TILE_SIDE if kind == COLUMN else 7
    var expected = n*per_tile
    if kind == MIXED:
        expected = (n-n//2)*28+n//2*TILE_BYTES
    elif n > 256 or kind == DENSE:
        expected = n*TILE_BYTES
    if extra != expected:
        raise Error("Unexpected long-stroke history size")
    var copy = book.planes[0].duplicate(book.pixel_budget)
    book.undo()
    verify(book.planes[0],kind,False)
    verify(copy,kind,True)
    book.redo()
    verify(book.planes[0],kind,True)
    var fresh = Studio()
    base(fresh,n)
    pixel_wire.decode(fresh,data^)
    verify(fresh.planes[0],kind,True)
    if fresh.pixel_bytes() != book.pixel_bytes():
        raise Error("Replay charged a different amount")
    fresh.undo()
    verify(fresh.planes[0],kind,False)
    fresh.redo()
    verify(fresh.planes[0],kind,True)
    fresh.undo()
    fresh.begin_pixels(1)
    fresh.planes[0].put(0,0,INK)
    if not fresh.commit_pixels() or fresh.pixel_bytes() != initial+7 or fresh.planes[0].can_redo():
        raise Error("Branch retained abandoned history")


def main() raises:
    if len(argv()) == 2 and argv()[1] == "--measure":
        for kind in range(DOT,DENSE+1):
            run(256,kind,True)
        return
    run(65,MIXED,False)
    run(128,COLUMN,False)
    run(256,LINE,False)
    run(257,DOT,False)
    run(65,DENSE,False)
    print("Passed long pixel strokes, payload limits, mixed deltas, duplicates, branch and replay")
