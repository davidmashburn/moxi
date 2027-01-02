"""Luma indexing, partial opacity, alpha lock and frozen gradient colors."""
from moxi.pixel_adjustment import PixelAdjustment, GRADIENT_MAP, GRAYSCALE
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


def main() raises:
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
