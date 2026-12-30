"""Compare incremental fill with an independent four-neighbor reference."""
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_flood import PixelFlood


def reference(width: Int, height: Int, step: Int) raises:
    var plane = PixelPlane(width,height,32*TILE_BYTES)
    var n = width*height
    var seen = List[Bool](length=n,fill=False)
    var wall = List[Bool](length=n,fill=False)
    var start = n//2
    plane.begin()
    for i in range(n):
        var x = i%width
        var y = i//width
        if i != start and ((i*317+x*y*71+step*61)%137 < 28 or x == 8 or y == 4):
            wall[i] = True
            plane.put(x,y,0x112233FF)
        elif i%11 == 1:
            plane.put(x,y,0x88331100)
    _ = plane.commit()
    var stack = List[Int]()
    stack.append(start)
    while len(stack):
        var i = stack.pop()
        if seen[i] or wall[i]:
            continue
        seen[i] = True
        if i%width:
            stack.append(i-1)
        if i%width+1 < width:
            stack.append(i+1)
        if i >= width:
            stack.append(i-width)
        if i+width < n:
            stack.append(i+width)
    plane.begin()
    var flood = PixelFlood(plane,start%width,start//width,0xAA21FF80)
    assert not flood.advance(plane,0)
    while not flood.advance(plane,step):
        pass
    for i in range(n):
        var x = i%width
        var y = i//width
        var old = plane.sample(x,y,False)
        assert plane.sample(x,y) == (0xAA21FF80 if seen[i] else old)
    assert plane.commit()
    assert plane.undo() and not (plane.sample(start%width,start//width) & 255)
    assert plane.redo() and plane.sample(start%width,start//width) == 0xAA21FF80


def limits() raises:
    for cap in [1,4]:
        var plane = PixelPlane(MAX_SIDE,MAX_SIDE,2*TILE_BYTES)
        plane.begin()
        plane.put(0,0,0xFFFFFFFF)
        assert plane.commit() and plane.undo()
        plane.begin()
        var flood = PixelFlood(plane,MAX_SIDE-1,MAX_SIDE-1,0xFF00FFFF,limit=cap)
        var refused = False
        try:
            _ = flood.advance(plane,1024)
        except:
            refused = True
        assert refused and not plane.pending_count() and not plane.tile_count()
        assert plane.redo() and plane.sample(0,0) == 0xFFFFFFFF
    var small = PixelPlane(64,65,2*TILE_BYTES)
    small.begin()
    var flood = PixelFlood(small,0,0,0xFFFFFFFF)
    assert not flood.advance(small,1)
    assert small.sample(0,0) == 0xFFFFFFFF and not small.sample(0,1)
    small.cancel()
    assert not small.payload_bytes() and not small.can_undo()


def threshold() raises:
    var plane = PixelPlane(67,1,8*TILE_BYTES)
    plane.begin()
    for i in range(67):
        plane.put(i,0,0x20202080)
    plane.put(63,0,0x26202080)
    plane.put(64,0,0x20202083)
    plane.put(65,0,0x28202080)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    var flood = PixelFlood(plane,0,0,0xFF000080,4)
    assert flood.advance(plane,100)
    assert plane.sample(62,0) == 0x90101080
    assert plane.sample(63,0) == 0x93101080
    assert plane.sample(64,0) == 0x90101083
    assert plane.sample(65,0) == 0x28202080
    assert plane.sample(66,0) == 0x20202080
    assert plane.commit()
    plane.begin()
    var again = PixelFlood(plane,62,0,0xFF0000FF)
    assert again.advance(plane,100) and plane.commit()
    assert plane.sample(62,0) == 0xFF0000FF and plane.sample(63,0) == 0x93101080
    plane.begin()
    var same = PixelFlood(plane,62,0,0xFF0000FF)
    assert same.advance(plane,0) and not plane.commit()


def main() raises:
    for rows in [1,7,64,1024]:
        reference(131,139,rows)
        reference(64,64,rows)
        reference(1,129,rows)
        reference(129,1,rows)
    limits()
    threshold()
    print("Contiguous pixel fill, tolerance, locked alpha, memory limits and undo passed")
