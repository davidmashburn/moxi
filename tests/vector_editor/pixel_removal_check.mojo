"""Only selected source pixels change. A partial preview never leaks on error."""
from moxi.pixel_adjustment import PixelAdjustment, COLOR_TO_ALPHA, BRIGHTNESS
from moxi.pixel_color_to_alpha import ColorToAlpha
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES


def reject(plane: PixelPlane, settings: ColorToAlpha, kind: Int = COLOR_TO_ALPHA) raises:
    var failed = False
    try:
        _ = PixelAdjustment(plane,kind,0,removal=settings)
    except:
        failed = True
    assert failed


def main() raises:
    var plane = PixelPlane(67,2,4*TILE_BYTES)
    reject(plane,ColorToAlpha(0,-1,255))
    reject(plane,ColorToAlpha(0,254,256))
    reject(plane,ColorToAlpha(0,0,0))
    reject(plane,ColorToAlpha(0,130,120))
    reject(plane,ColorToAlpha(0),BRIGHTNESS)
    plane.begin()
    plane.put(1,0,0xFFFFFFFF)
    plane.put(2,0,0x12345600)
    plane.put(63,1,0x808080FF)
    plane.put(64,1,0xFF808080)
    assert plane.commit()

    plane.begin(alpha_locked=True)
    var locked = PixelAdjustment(plane,COLOR_TO_ALPHA,0)
    var failed = False
    try:
        _ = locked.advance(plane,1)
    except:
        failed = True
    assert failed and not plane.pending_count()
    plane.begin()
    var preview = PixelAdjustment(plane,COLOR_TO_ALPHA,0)
    assert not preview.advance(plane,1)
    assert preview.advance(plane,1)
    assert plane.sample(64,1) == 0xFF000040
    assert plane.sample(64,1,False) == 0xFF808080
    plane.cancel()
    assert plane.sample(1,0) == 0xFFFFFFFF and plane.sample(64,1) == 0xFF808080

    plane.begin(selection=PixelMarquee(0,0,63.5,2,False,False))
    var half = PixelAdjustment(plane,COLOR_TO_ALPHA,0)
    assert half.advance(plane,2) and plane.pending_count() == 1
    assert plane.commit()
    assert plane.sample(1,0) == 0xFFFFFF00
    assert plane.sample(2,0) == 0x12345600
    assert plane.sample(63,1) == 0x555555BF
    assert plane.sample(64,1) == 0xFF808080
    assert plane.undo() and plane.sample(63,1) == 0x808080FF
    assert plane.redo() and plane.sample(63,1) == 0x555555BF

    var big = PixelPlane(MAX_SIDE,MAX_SIDE,3*TILE_BYTES)
    big.begin()
    big.put(0,0,0x202020FF)
    big.put(MAX_SIDE-1,MAX_SIDE-1,0x202020FF)
    assert big.commit()
    big.begin()
    var edit = PixelAdjustment(big,COLOR_TO_ALPHA,0,removal=ColorToAlpha(0,1,128))
    assert not edit.advance(big,1) and big.pending_count() == 1
    failed = False
    try:
        _ = edit.advance(big,1)
    except:
        failed = True
    assert failed and not big.pending_count() and big.payload_bytes() == 2*TILE_BYTES
    assert big.sample(0,0) == 0x202020FF and big.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x202020FF
    print("Sparse color removal, selection, alpha lock, history and rollback passed")
