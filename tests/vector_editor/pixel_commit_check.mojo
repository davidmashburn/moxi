"""Detect changed and empty tiles regardless of byte position or row order."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, TILE_SIDE


def check_positions() raises:
    # Every row and column, every byte lane, including zero-alpha color.
    for channel in range(4):
        var value = UInt32(1) << UInt32(8*channel)
        for row in range(TILE_SIDE):
            var x = TILE_SIDE-1-row
            var plane = PixelPlane(TILE_SIDE,TILE_SIDE,3*TILE_BYTES)
            plane.begin()
            plane.put(x,row,value)
            plane.put(TILE_SIDE-1,TILE_SIDE-1,0x80000000)
            assert plane.commit()
            plane.begin()
            plane.put(x,row,0)
            assert plane.commit() and plane.tile_count() == 1
            assert plane.sample(TILE_SIDE-1,TILE_SIDE-1) == 0x80000000
            assert plane.undo() and plane.sample(x,row) == value
            plane.begin()
            plane.put(x,row,0)
            plane.put(x,row,value)
            assert not plane.commit() and plane.can_redo()
            assert plane.redo() and plane.sample(x,row) == 0
            plane.begin()
            plane.put(TILE_SIDE-1,TILE_SIDE-1,0)
            assert plane.commit() and not plane.tile_count()
            assert plane.undo() and plane.tile_count() == 1
            assert plane.redo() and not plane.tile_count()


def measure(row: Int) raises:
    comptime n = 256
    var plane = PixelPlane(n*TILE_SIDE,TILE_SIDE,3*n*TILE_BYTES)
    plane.begin()
    for i in range(n):
        plane.put((i+1)*TILE_SIDE-1,row,1)
    var start = perf_counter_ns()
    var changed = plane.commit()
    var add = perf_counter_ns()-start
    assert changed and plane.tile_count() == n
    plane.begin()
    for i in range(n):
        var x = (i+1)*TILE_SIDE-1
        plane.put(x,row,0)
        plane.put(x,row,1)
    start = perf_counter_ns()
    changed = plane.commit()
    var restored = perf_counter_ns()-start
    assert not changed and plane.payload_bytes() == n*TILE_BYTES
    plane.begin()
    for i in range(n):
        plane.put((i+1)*TILE_SIDE-1,row,0)
    start = perf_counter_ns()
    changed = plane.commit()
    var clear = perf_counter_ns()-start
    assert changed and not plane.tile_count()
    assert plane.undo() and plane.tile_count() == n
    print("commit",row,add,restored,clear)


def main() raises:
    check_positions()
    if len(argv()) == 2 and argv()[1] == "--measure":
        for row in [0,32,63]:
            measure(row)
    print("Passed tile byte positions, untouched rows, clear and redo")
