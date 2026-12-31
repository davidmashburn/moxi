"""Independent little-endian recovery fixtures. SVG never opts in."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.pixel_runs import read_tiles, write_tile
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


def encode(plane: PixelPlane, limit: Int, repeat: Bool, stored: Bool = False,
           recovery: Bool = True) raises -> List[UInt8]:
    var colors = List[UInt32](length=64,fill=0)
    var data = List[UInt8]()
    data.append(52)
    assert write_tile(plane,0,data,colors,limit,stored,recovery,repeat)
    assert data[0] == 52
    return data^


def verify(plane: PixelPlane, expected: List[UInt8]) raises:
    var data = encode(plane,len(expected)+1,True)
    assert len(data) == len(expected)+1
    for i in range(len(expected)):
        assert data[i+1] == expected[i]
    var failed = False
    try:
        _ = encode(plane,len(expected),True)
    except:
        failed = True
    assert failed
    failed = False
    try:
        _ = encode(plane,32000,True,recovery=False)
    except:
        failed = True
    assert failed
    var plain = encode(plane,32000,False)
    assert plain == encode(plane,32000,False,recovery=False)
    assert plain[6] == 0 and len(plain) > len(data)
    var copy = PixelPlane(64,64,TILE_BYTES)
    copy.begin()
    assert read_tiles(copy,data,1,1,True) == len(data) and copy.commit()
    for y in range(64):
        for x in range(64):
            assert copy.sample(x,y) == plane.sample(x,y)


def pair_rows(first: UInt32, second: UInt32, expected: List[UInt8]) raises:
    var plane = PixelPlane(64,64,TILE_BYTES)
    plane.begin()
    for y in range(61,64):
        plane.put(62,y,first)
        plane.put(63,y,second)
    verify(plane,expected)
    assert plane.commit()
    var data = encode(plane,len(expected)+1,True,True)
    assert len(data) == len(expected)+1
    for i in range(len(expected)):
        assert data[i+1] == expected[i]


def check_interruptions() raises:
    var plane = PixelPlane(61,63,2*TILE_BYTES)
    plane.begin()
    for y in range(63):
        if y == 10:
            continue
        for x in range(61):
            if y == 34 and x == 50:
                continue
            var color = UInt32(0x11020300+x)
            if y == 28 and x == 60:
                color += 1
            if y == 17 and x < 20:
                color = 7
            plane.put(x,y,color)
    var data = encode(plane,32000,True)
    assert len(data) < len(encode(plane,32000,False))
    var copy = PixelPlane(61,63,2*TILE_BYTES)
    copy.begin()
    assert read_tiles(copy,data,1,1,True) == len(data) and copy.commit()
    assert plane.commit()
    for y in range(63):
        for x in range(61):
            assert copy.sample(x,y) == plane.sample(x,y)
    plane.begin()
    for y in range(63):
        for x in range(61):
            plane.put(x,y,0)
    var clear = encode(plane,32000,True)
    copy.begin()
    assert read_tiles(copy,clear,1,1,True) == len(clear) and copy.commit()
    assert not copy.tile_count()
    assert copy.undo() and copy.sample(60,62) == 0x1102033C


def check_masks() raises:
    # Every possible bit as a singleton, including the 31/32 boundary.
    var plane = PixelPlane(64,64,2*TILE_BYTES)
    plane.begin()
    var row = List[UInt32](length=64,fill=0)
    for y in range(64):
        plane.put(y,y,UInt32(0xFF775500+y))
        var mask, same = plane.compare_pending_row(0,y,row)
        assert mask == UInt64(1) << UInt64(y) and not same
        assert plane.pending_row(0,y,row) == mask
        for x in range(64):
            assert row[x] == plane.sample(x,y)
    assert plane.commit()
    plane.begin()
    for y in range(64):
        var stored, equal = plane.compare_stored_row(0,y,row)
        assert stored == UInt64(1) << UInt64(y) and not equal
        assert plane.stored_row(0,y,row) == stored
        for x in range(64):
            if x != y:
                plane.put(x,y,UInt32(0xFF775500+y))
        var mask, same = plane.compare_pending_row(0,y,row)
        assert mask == ~stored and not same
        var again, identical = plane.compare_pending_row(0,y,row)
        assert again == mask and identical
    plane.cancel()
    # Even though every new row is blank, the erased column changes.
    plane.begin()
    for y in range(64):
        plane.put(y,y,0)
    var data = encode(plane,32000,True)
    assert data == encode(plane,32000,False)
    plane.cancel()
    plane.begin()
    assert read_tiles(plane,data,1,1,True) == len(data)
    assert plane.commit() and not plane.tile_count()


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

    pair_rows(0xABCD1200,0xABCD1200,tile(pos,0x8102,0xABCD1200))
    pair_rows(0xABCD1234,0x03020134,alpha)
    pair_rows(0xABCDEF00,0xABCDEF47,rgb)
    pair_rows(0x12345600,0x11223344,raw)
    check_masks()
    check_interruptions()

    for recovery in range(2):
        var old = tile(63,0x8001,7,1)
        var plane = PixelPlane(64,64,TILE_BYTES)
        plane.begin()
        assert read_tiles(plane,old,1,0,recovery == 1) == len(old)
        assert plane.commit() and plane.sample(63,0) == 7
    var full = tile(0,0x9FC0,7)
    var solid = PixelPlane(64,64,TILE_BYTES)
    solid.begin()
    for y in range(64):
        for x in range(64):
            solid.put(x,y,7)
    verify(solid,full)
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
