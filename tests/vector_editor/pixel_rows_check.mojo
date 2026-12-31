"""Independent little-endian recovery fixtures. SVG never opts in."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.pixel_runs import read_tiles
from moxi_vector.wire import append_unsigned as put


def tile(offset: Int, code: Int, color: UInt32, count: Int = 0x8001) -> List[UInt8]:
    var data = List[UInt8]()
    put(data,0,4)
    put(data,UInt64(count),2)
    put(data,UInt64(offset),2)
    put(data,UInt64(code),2)
    put(data,UInt64(color),4)
    return data^


def reject(data: List[UInt8], recovery: Bool = True, width: Int = 64, height: Int = 64,
           existing: Bool = False) raises:
    var plane = PixelPlane(width,height,2*TILE_BYTES)
    if existing:
        plane.begin()
        plane.put(0,1,7)
        assert plane.commit()
    plane.begin()
    var failed = False
    try:
        _ = read_tiles(plane,data,1,0,recovery)
    except:
        failed = True
        plane.cancel()
    assert failed
    assert plane.tile_count() == Int(existing)
    if existing:
        assert plane.sample(0,1) == 7 and plane.sample(0,0) == 0


def check(data: List[UInt8], first: UInt32, second: UInt32) raises:
    reject(data,False)
    for i in range(len(data)):
        var prefix = List[UInt8]()
        for j in range(i):
            prefix.append(data[j])
        reject(prefix)
    var plane = PixelPlane(64,64,2*TILE_BYTES)
    plane.begin()
    assert read_tiles(plane,data,1,0,True) == len(data)
    assert plane.commit()
    for y in range(64):
        assert plane.sample(61,y) == 0
        assert plane.sample(62,y) == (first if y >= 61 else UInt32(0))
        assert plane.sample(63,y) == (second if y >= 61 else UInt32(0))


def main() raises:
    # Width two, height three, ending at the very last sample.
    comptime pos = 61*64+62
    check(tile(pos,0x8102,0xABCD1200),0xABCD1200,0xABCD1200)
    var alpha = tile(pos,0x4102,0xABCD1234)
    put(alpha,0x030201,3)
    check(alpha,0xABCD1234,0x03020134)
    var rgb = tile(pos,0xC102,0x00ABCDEF)
    rgb.append(71)
    check(rgb,0xABCDEF00,0xABCDEF47)
    var raw = tile(pos,0x0102,0x12345600)
    put(raw,0x11223344,4)
    check(raw,0x12345600,0x11223344)

    for recovery in range(2):
        var old = tile(63,0x8001,7,1)
        var plane = PixelPlane(64,64,TILE_BYTES)
        plane.begin()
        assert read_tiles(plane,old,1,0,recovery == 1) == len(old)
        assert plane.commit() and plane.sample(63,0) == 7
    var full = tile(0,0x9FC0,7)
    var all = PixelPlane(64,64,TILE_BYTES)
    all.begin()
    assert read_tiles(all,full,1,0,True) == 14
    assert all.commit()
    for y in range(64):
        for x in range(64):
            assert all.sample(x,y) == 7
    reject(full,True,63,64)
    reject(full,True,64,63)
    reject(full,existing=True)
    reject(tile(0,0x8081,0))
    reject(tile(0,0x8081,7,1))
    reject(tile(0,0x8001,7))
    reject(tile(0,0x8081,7,0x8000))
    reject(tile(0,0x8081,7,0xA001))
    reject(tile(0,0x8080,7))
    reject(tile(0,0x80C1,7))
    reject(tile(63,0x8082,7))
    reject(tile(64,0x9F81,7))
    reject(tile(0,0xA081,7))
    reject(tile(0,0x4081,7))
    reject(tile(0,0xC081,7))
    var overlap = tile(0,0x8102,7,0x8002)
    put(overlap,129,2)
    put(overlap,0x8001,2)
    put(overlap,8,4)
    reject(overlap)
    overlap[14] = 130
    var mixed = PixelPlane(64,64,TILE_BYTES)
    mixed.begin()
    assert read_tiles(mixed,overlap,1,0,True) == len(overlap)
    assert mixed.commit() and mixed.sample(1,2) == 7 and mixed.sample(2,2) == 8
    print("Legacy and repeated pixel rows passed, all modes and invalid spans")
