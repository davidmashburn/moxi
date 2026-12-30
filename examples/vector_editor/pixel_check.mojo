"""Sparse pixel editing, allocation limits and exact history."""
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES
from std.time import perf_counter_ns
from std.sys import argv


def check_sparse() raises:
    var plane = PixelPlane(MAX_SIDE, MAX_SIDE, 4*TILE_BYTES)
    assert plane.payload_bytes() == 0 and not plane.tile_count()
    var far = MAX_SIDE - 1
    plane.begin()
    for i in range(1000):
        plane.put(far,far,UInt32(i+1))
    plane.put(far,far,0xAB003400)
    plane.put(0,0,0x12345678)
    assert plane.payload_bytes() == 2*TILE_BYTES and plane.tile_count() == 0
    assert plane.sample(far,far) == 0xAB003400 and plane.sample(far,far,False) == 0
    assert plane.sample(0,0) == 0x12345678 and plane.sample(far,0) == 0
    assert plane.commit() and plane.tile_count() == 2
    assert len(plane.damage()) == 2 and plane.damage()[0].right == MAX_SIDE
    for _ in range(4):
        assert plane.undo() and not plane.tile_count() and plane.sample(0,0) == 0
        assert len(plane.damage(True)) == 2 and plane.payload_bytes() == 2*TILE_BYTES
        assert plane.redo() and plane.sample(far,far) == 0xAB003400
        assert plane.sample(0,0) == 0x12345678 and not plane.can_redo()
    plane.begin()
    plane.put(0,0,0)
    plane.put(far,far,1)
    plane.put(far,far,0xAB003400)
    assert plane.commit() and plane.tile_count() == 1
    assert len(plane.damage()) == 1 and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo() and plane.sample(0,0) == 0x12345678
    plane.begin()
    plane.put(0,0,0x12345678)
    plane.put(88,0,4)
    plane.put(88,0,0)
    assert not plane.commit() and plane.can_redo()
    assert plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo() and plane.can_redo()
    plane.begin()
    plane.put(1,2,3)
    assert plane.commit() and not plane.can_redo()
    assert plane.payload_bytes() == TILE_BYTES and plane.tile_count() == 1
    assert plane.undo() and not plane.can_undo() and plane.sample(1,2) == 0
    plane.discard_redo()
    assert not plane.can_redo() and not plane.payload_bytes()


def check_limits() raises:
    for width in [-1,0,MAX_SIDE+1]:
        var failed = False
        try:
            _ = PixelPlane(width,2,TILE_BYTES)
        except:
            failed = True
        assert failed
    var plane = PixelPlane(65,66,3*TILE_BYTES-1)
    plane.begin()
    plane.put(64,65,0x10FF0080)
    assert plane.commit()
    var bounds = plane.damage()[0]
    assert bounds.x == 64 and bounds.y == 64 and bounds.right == 65 and bounds.bottom == 66
    plane.begin()
    plane.put(64,65,0xFFFFFFFF)
    assert not plane.undo()
    plane.cancel()
    assert plane.sample(64,65) == 0x10FF0080 and plane.payload_bytes() == TILE_BYTES
    assert plane.undo() and not plane.tile_count()
    for x in [0,-1,65]:
        plane.begin()
        plane.put(64,65,0x11111111)
        var failed = False
        try:
            plane.put(x,0,0xFFFFFFFF)
        except:
            failed = True
        assert failed and not plane.commit() and plane.can_redo()
        assert plane.payload_bytes() == TILE_BYTES and plane.sample(64,65) == 0
    assert plane.redo() and plane.sample(64,65) == 0x10FF0080
    plane.begin()
    plane.put(64,65,0x20406080)
    assert plane.commit() and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo() and plane.sample(64,65) == 0x10FF0080
    assert plane.redo() and plane.sample(64,65) == 0x20406080


def check_seams() raises:
    var plane = PixelPlane(257,257,25*TILE_BYTES)
    plane.begin()
    for y in range(257):
        for x in range(257):
            plane.put(x,y,UInt32(y*257+x+1))
    assert plane.commit() and plane.tile_count() == 25
    assert len(plane.damage()) == 25
    for y in range(257):
        for x in range(257):
            assert plane.sample(x,y) == UInt32(y*257+x+1)
    assert plane.undo() and not plane.tile_count()
    assert plane.redo() and plane.sample(256,256) == 66049


def check_paint() raises:
    var plane = PixelPlane(100,100,8*TILE_BYTES)
    plane.begin()
    plane.paint(63,63,0xFF000080)
    plane.paint(63,63,0x0000FF80)
    assert plane.sample(63,63) == 0x5500AAC0
    plane.paint(64,63,0x00FF00FF,127)
    plane.paint(64,63,0xFF00FF00)
    assert plane.sample(64,63) == 0x00FF007F
    assert plane.commit() and plane.tile_count() == 2
    plane.begin()
    plane.paint(63,63,0,128,True)
    plane.paint(64,63,0,255,True)
    assert plane.sample(63,63) == 0x5500AA60
    assert plane.sample(64,63) == 0x00FF0000
    assert plane.commit()
    assert plane.undo() and plane.sample(64,63) == 0x00FF007F
    assert plane.redo() and plane.sample(64,63) == 0x00FF0000


def measure() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,512*TILE_BYTES)
    var start = perf_counter_ns()
    plane.begin()
    for i in range(256):
        plane.put(i*4096,i*4096,0x10203080)
    assert plane.commit() and plane.tile_count() == 256
    var sparse = perf_counter_ns()-start
    start = perf_counter_ns()
    plane.begin()
    for i in range(256):
        plane.paint(i*4096,i*4096,0x40506080)
    assert plane.commit() and plane.tile_count() == 256
    var edit = perf_counter_ns()-start
    start = perf_counter_ns()
    for _ in range(100):
        assert plane.undo() and plane.redo()
    var pair = (perf_counter_ns()-start)//100
    assert plane.payload_bytes() == 512*TILE_BYTES
    print("256 tiles, ns: first",sparse,"repaint",edit,"undo+redo",pair,
          "payload",plane.payload_bytes())


def main() raises:
    check_sparse()
    check_limits()
    check_seams()
    check_paint()
    if len(argv()) > 1:
        measure()
    print("Sparse pixel seams, cancellation, payload budget and history passed")
