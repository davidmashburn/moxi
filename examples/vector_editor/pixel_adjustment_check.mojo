from moxi.pixel_adjustment import PixelAdjustment, BRIGHTNESS, CONTRAST, GRAYSCALE, NEGATIVE, CLEAR
import moxi.pixel_adjustment as adjust
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES


def colors() raises:
    var plane = PixelPlane(67,1,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xFF000080)
    plane.put(1,0,0x00FF00FF)
    plane.put(63,0,0x204080FF)
    plane.put(64,0,0x0000FF01)
    plane.put(65,0,0x3D271100)
    plane.put(66,0,0xFFFFFF7F)
    assert plane.commit()
    for kind in [BRIGHTNESS,CONTRAST,GRAYSCALE,NEGATIVE,CLEAR]:
        plane.begin(alpha_locked=kind != CLEAR)
        var edit = PixelAdjustment(plane,kind,100)
        assert not edit.advance(plane,0) and not edit.advance(plane,1)
        assert plane.pending_count() == 1
        assert edit.advance(plane,1)
        assert plane.sample(65,0) == 0x3D271100
        assert plane.sample(63,0,False) == 0x204080FF
        if kind == GRAYSCALE:
            assert plane.sample(0,0) == 0x36363680
            assert plane.sample(1,0) == 0xB6B6B6FF
            assert plane.sample(64,0) == 0x12121201
        elif kind == NEGATIVE:
            assert plane.sample(63,0) == 0xDFBF7FFF
            assert plane.sample(66,0) == 0x0000007F
        elif kind == CLEAR:
            assert plane.sample(63,0) == 0x20408000
            assert plane.sample(66,0) == 0xFFFFFF00
        elif kind == BRIGHTNESS:
            assert plane.sample(64,0) == 0xFFFFFF01
        else:
            assert plane.sample(63,0) == 0x000181FF
        assert plane.commit() and plane.undo()
        assert plane.sample(63,0) == 0x204080FF
    for kind in [BRIGHTNESS,CONTRAST]:
        plane.begin()
        var edit = PixelAdjustment(plane,kind,-100)
        assert edit.advance(plane,2)
        assert plane.sample(63,0) == (UInt32(0x000000FF) if kind == BRIGHTNESS else UInt32(0x808080FF))
        plane.cancel()
        assert plane.can_redo()
    plane.begin()
    var same = PixelAdjustment(plane,GRAYSCALE,0)
    assert same.advance(plane,2) and not plane.commit() and plane.can_redo()
    plane.begin(alpha_locked=True)
    var clear = PixelAdjustment(plane,CLEAR,50)
    var denied = False
    try:
        _ = clear.advance(plane,2)
    except:
        denied = True
    assert denied and plane.can_redo() and not plane.pending_count()


def adjustments() raises:
    var plane = PixelPlane(5,1,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xFF000080)
    plane.put(1,0,0x204080FF)
    plane.put(2,0,0x7F7F7F01)
    plane.put(3,0,0x808080CC)
    plane.put(4,0,0x11223300)
    assert plane.commit()
    for kind in range(adjust.COUNT):
        for amount in [adjust.minimum(kind)-1,adjust.maximum(kind)+1]:
            var rejected = False
            try:
                _ = PixelAdjustment(plane,kind,amount)
            except:
                rejected = True
            assert rejected
        if kind < adjust.HUE:
            continue
        for amount in [adjust.minimum(kind),adjust.default_amount(kind),adjust.maximum(kind),0]:
            plane.begin(alpha_locked=True)
            var edit = PixelAdjustment(plane,kind,amount)
            assert edit.advance(plane,1)
            assert plane.sample(4,0) == 0x11223300
            if kind == adjust.THRESHOLD:
                assert plane.sample(2,0) == (UInt32(0xFFFFFF01) if amount == 0 else UInt32(1))
                assert plane.sample(3,0) == (UInt32(0x000000CC) if amount == 255 else UInt32(0xFFFFFFCC))
            else:
                assert plane.sample(2,0) == 0x7F7F7F01
                if not amount:
                    assert not plane.pending_count()
                elif kind == adjust.HUE:
                    assert plane.sample(0,0) == (UInt32(0xFFFF0080) if amount == 60 else UInt32(0x00FFFF80))
                    assert plane.sample(1,0) == (UInt32(0x602080FF) if amount == 60 else UInt32(0x806020FF))
                elif amount == -100:
                    assert plane.sample(1,0) == 0x505050FF
                elif amount == 100:
                    assert plane.sample(1,0) == 0x0035A0FF
            plane.cancel()
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var half = PixelAdjustment(plane,adjust.HUE,120)
    assert half.advance(plane,1) and plane.commit()
    assert plane.sample(0,0) == 0x7F800080 and plane.sample(1,0) == 0x204080FF
    assert plane.undo() and plane.sample(0,0) == 0xFF000080
    assert plane.redo() and plane.sample(0,0) == 0x7F800080


def sparse() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,3*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xFFFFFFFF)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0x000000FF)
    assert plane.commit()
    plane.begin()
    var edit = PixelAdjustment(plane,NEGATIVE,100)
    assert not edit.advance(plane,1) and plane.pending_count() == 1
    var failed = False
    try:
        _ = edit.advance(plane,1)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.payload_bytes() == 2*TILE_BYTES
    var selection = PixelMarquee(0,0,0.5,1,False,False)
    plane.begin(selection=selection)
    var half = PixelAdjustment(plane,CLEAR,50)
    assert half.advance(plane,2) and plane.commit()
    assert plane.sample(0,0) == 0xFFFFFFBF
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x000000FF
    assert plane.undo() and plane.redo()
    assert plane.sample(0,0) == 0xFFFFFFBF


def main() raises:
    colors()
    adjustments()
    sparse()
    print("Sparse color adjustments, edge coverage, alpha lock, rollback and history passed")
