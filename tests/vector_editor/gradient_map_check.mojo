"""Luma indexing, partial opacity, alpha lock and frozen gradient colors."""
from moxi.pixel_adjustment import PixelAdjustment, GRADIENT_MAP, GRAYSCALE, COLORIZE
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def reject(plane: PixelPlane, size: Int, kind: Int = GRADIENT_MAP, amount: Int = 0,
           lookup: Int = 0) raises:
    var failed = False
    try:
        _ = PixelAdjustment(plane,kind,amount,ramp=List[UInt32](length=size,fill=0),
                            lookup=List[UInt8](length=lookup,fill=0))
    except:
        failed = True
    assert failed


def compare_tiles(kind: Int, fade: Bool) raises:
    var plane = PixelPlane(257,67,40*TILE_BYTES)
    var colors = List[UInt32]()
    if kind == GRADIENT_MAP:
        for i in range(256):
            colors.append((UInt32(255-i) << 24) | (UInt32(i) << 8)
                          | 0x403000 | UInt32(i if fade else 255))
    plane.begin()
    for y in range(plane.height):
        for x in range(plane.width):
            var color = UInt32(x%256)*0x01010100
            if y:
                color = (UInt32((x+y)%256) << 24) | (UInt32((3*x+2*y)%256) << 16) | (UInt32(x%256) << 8)
            plane.put(x,y,color | UInt32((x+7*y)%256 if y else 255))
    plane.install_initial()
    plane.begin(alpha_locked=True)
    var edit = PixelAdjustment(plane,kind,0,ramp=colors)
    while not edit.advance(plane,3):
        pass
    var expected = List[UInt32]()
    for y in range(plane.height):
        for x in range(plane.width):
            var before = plane.sample(x,y,False)
            var result = plane.sample(x,y)
            assert (before & 255) == (result & 255)
            if not (before & 255):
                assert result == before
            expected.append(result)
    plane.cancel()

    # A full selection forces the existing selection-aware row path.
    plane.begin(selection=PixelMarquee(0,0,257,67,False,False),alpha_locked=True)
    var rows = PixelAdjustment(plane,kind,0,ramp=colors)
    while not rows.advance(plane,2):
        pass
    for y in range(plane.height):
        for x in range(plane.width):
            assert expected[y*plane.width+x] == plane.sample(x,y)
    plane.cancel()


def no_room() raises:
    var plane = PixelPlane(128,64,2*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x01234500)
    plane.put(127,63,0xFFFFFFFF)
    plane.install_initial()
    var colors = List[UInt32](length=256,fill=0xFFFFFFFF)
    plane.begin(alpha_locked=True)
    var same = PixelAdjustment(plane,GRADIENT_MAP,0,ramp=colors)
    assert same.advance(plane,2) and not plane.pending_count()
    assert not plane.commit()
    colors[255] = 0x112233FF
    plane.begin()
    var changed = PixelAdjustment(plane,GRADIENT_MAP,0,ramp=colors)
    var failed = False
    try:
        _ = changed.advance(plane,2)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.sample(127,63) == 0xFFFFFFFF and plane.sample(0,0) == 0x01234500


def main() raises:
    compare_tiles(GRADIENT_MAP,False)
    compare_tiles(GRADIENT_MAP,True)
    compare_tiles(COLORIZE,False)
    no_room()
    var plane = PixelPlane(1_000_000,1_000_000,32*TILE_BYTES)
    reject(plane,0)
    reject(plane,255)
    reject(plane,257)
    reject(plane,256,GRAYSCALE)
    reject(plane,256,amount=1)
    reject(plane,256,lookup=256)
    var colors = List[UInt32]()
    plane.begin()
    for x in range(256):
        plane.put(x,0,UInt32(x)*0x01010100 | 95)
        colors.append((UInt32(255-x) << 24) | (UInt32(x) << 16) | 0x77FF)
    plane.put(0,1,0xFF0000FF)
    plane.put(1,1,0xFF000001)
    plane.put(2,1,0xFF0000FF)
    plane.put(3,1,0xFAFCFD00)
    plane.put(999999,999999,0x00FF0080)
    plane.install_initial()
    plane.begin(alpha_locked=True)
    var edit = PixelAdjustment(plane,GRADIENT_MAP,0,ramp=colors)
    colors[0] = 0
    assert not edit.advance(plane,1)
    assert not len(edit.finished_map(plane))
    assert edit.advance(plane,4)
    assert not len(edit.finished_lookup(plane))
    var table = edit.finished_map(plane)
    assert len(table) == 256 and table[0] == 0xFF0077FF
    for x in range(256):
        assert plane.sample(x,0) == (table[x] & 0xFFFFFF00) | 95
    assert plane.sample(0,1) == table[54]
    assert plane.sample(999999,999999) == (table[182] & 0xFFFFFF00) | 128
    assert plane.sample(3,1) == 0xFAFCFD00
    assert plane.commit()
    assert plane.undo() and plane.sample(0,1) == 0xFF0000FF
    assert plane.redo() and plane.sample(0,1) == table[54]
    assert plane.undo()

    colors[54] = 0x0000FF80
    plane.begin(selection=PixelMarquee(0,0,1.5,2,False,False),alpha_locked=True)
    var masked = PixelAdjustment(plane,GRADIENT_MAP,0,ramp=colors)
    assert masked.advance(plane,5)
    assert plane.sample(0,0) == 95
    assert plane.sample(0,1) == 0x7F0080FF
    assert plane.sample(1,1) == 0xBF004001
    assert plane.sample(2,1) == 0xFF0000FF
    assert plane.sample(999999,999999) == 0x00FF0080
    assert not len(masked.finished_map(plane))
    plane.cancel()
    assert plane.sample(1,1) == 0xFF000001
    print("Passed sparse gradient maps, all 256 intensities, alpha, selection and history")
