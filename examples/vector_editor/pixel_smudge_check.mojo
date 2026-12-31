"""Distance-based pickup, alpha mixing and transaction safety."""
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_smudge import PixelSmudge
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def check_carry() raises:
    var plane = PixelPlane(132,3,8*TILE_BYTES)
    plane.begin()
    plane.put(63,1,0xFF0000FF)
    plane.put(64,1,0x0000FFFF)
    plane.put(65,1,0x00FF0000)
    assert plane.commit()
    plane.begin()
    var stroke = PixelSmudge(1,50)
    stroke.draw(plane,63.5,1.5)
    stroke.finish(plane)
    assert not plane.commit()
    plane.begin()
    stroke = PixelSmudge(1,50)
    stroke.draw(plane,63.5,1.5)
    stroke.draw(plane,120.5,1.5)
    stroke.finish(plane)
    assert plane.sample(64,1) == 0x800080FF
    assert plane.sample(65,1) == 0x80008080
    assert plane.sample(66,1) == 0x80008040
    assert not plane.sample(90,1)
    assert plane.sample(64,1,False) == 0x0000FFFF
    assert plane.commit() and plane.undo() and plane.sample(65,1) == 0x00FF0000
    assert plane.redo() and plane.sample(65,1) == 0x80008080
    assert plane.undo()
    plane.begin(alpha_locked=True)
    stroke = PixelSmudge(1,100)
    stroke.draw(plane,63.5,1.5)
    stroke.draw(plane,66.5,1.5)
    assert plane.sample(64,1) == 0xFF0000FF and plane.sample(65,1) == 0x00FF0000
    plane.cancel()
    assert plane.can_redo() and plane.sample(64,1) == 0x0000FFFF


def check_clipping() raises:
    var plane = PixelPlane(130,4,6*TILE_BYTES)
    plane.begin()
    plane.put(62,1,0xFF0000FF)
    plane.put(63,1,0x0000FF80)
    plane.put(65,1,0x00FF00FF)
    assert plane.commit()
    plane.begin(selection=PixelMarquee(62,0,66,3,False,False))
    var tip = PixelSmudge(1,100)
    tip.draw(plane,62.5,1.5,0.5)
    tip.draw(plane,67.5,1.5,0.5)
    assert plane.sample(63,1) == 0xAA0055C0
    assert plane.sample(64,1) == 0xFF000080
    assert plane.sample(65,1) == 0x807F00FF
    assert not plane.sample(66,1)
    plane.cancel()
    # A clipped-out cell is picked up afresh at the far edge of the gap.
    plane.begin(selection=PixelMarquee(63,0,65,3,False,True))
    tip = PixelSmudge(1,100)
    tip.draw(plane,62.5,1.5)
    tip.draw(plane,67.5,1.5)
    assert plane.sample(63,1) == 0x0000FF80 and plane.sample(66,1) == 0x00FF00FF
    plane.cancel()
    plane.begin(alpha_locked=True)
    tip = PixelSmudge(1,100)
    tip.draw(plane,62.5,1.5)
    tip.draw(plane,64.5,1.5)
    assert plane.sample(63,1) == 0xFF000080 and plane.sample(64,1) == 0
    plane.cancel()
    # Transparent pickup can erase, retaining the destination's hidden RGB.
    plane.begin()
    tip = PixelSmudge(1,100)
    tip.draw(plane,64.5,1.5)
    tip.draw(plane,65.5,1.5)
    assert plane.sample(65,1) == 0x00FF0000
    plane.cancel()


def check_no_erase() raises:
    var plane = PixelPlane(132,2,8*TILE_BYTES)
    plane.begin()
    plane.put(61,0,0x00FF4400)
    plane.put(62,0,0x11223377)
    plane.put(63,0,0xFF000080)
    plane.put(64,0,0x0000FFFF)
    assert plane.commit()
    # An empty pickup cannot clear or tint the next covered pixel.
    plane.begin()
    var tip = PixelSmudge(1,100,no_erase=True)
    tip.draw(plane,61,0)
    tip.draw(plane,64,0)
    assert not plane.commit()
    plane.begin()
    tip = PixelSmudge(1,100,no_erase=True)
    tip.draw(plane,63,0)
    tip.draw(plane,65,0)
    assert plane.sample(64,0) == 0xFF0000FF
    assert plane.sample(65,0) == 0xFF000080
    assert plane.commit() and plane.undo()
    assert plane.sample(64,0) == 0x0000FFFF and plane.sample(65,0) == 0
    assert plane.redo() and plane.sample(65,0) == 0xFF000080 and plane.undo()
    plane.begin(alpha_locked=True)
    tip = PixelSmudge(1,100,no_erase=True)
    tip.draw(plane,63,0)
    tip.draw(plane,65,0)
    assert plane.sample(64,0) == 0xFF0000FF and plane.sample(65,0) == 0
    plane.cancel()
    plane.begin()
    tip = PixelSmudge(1,100,no_erase=True)
    tip.draw(plane,63,0,0.5)
    tip.draw(plane,65,0,0.5)
    assert plane.sample(64,0) == 0x5600A9FF
    assert plane.sample(65,0) == 0xFF000040
    plane.cancel()


def check_flow() raises:
    var plane = PixelPlane(132,1,8*TILE_BYTES)
    plane.begin()
    plane.put(63,0,0xFF0000FF)
    plane.put(64,0,0x00FF00FF)
    assert plane.commit()
    # Max rate keeps the original red pickup. Mixing in blue on each dab
    # produces purple, without progressively turning the trail blue.
    plane.begin()
    var tip = PixelSmudge(1,100,flow=50,foreground=0x0000FF00)
    tip.draw(plane,63,0)
    tip.draw(plane,66,0)
    tip.finish(plane)
    for x in range(63,67):
        assert plane.sample(x,0) == 0x800080FF
    assert plane.commit() and plane.undo()
    assert plane.sample(63,0) == 0xFF0000FF and plane.sample(65,0) == 0
    # Zero rate mixes the paint with each underlying pixel instead.
    plane.begin()
    tip = PixelSmudge(1,0,flow=50,foreground=0x0000FFFF)
    tip.draw(plane,63,0)
    tip.draw(plane,65,0)
    assert plane.sample(64,0) == 0x008080FF
    assert plane.sample(65,0) == 0x0000FF80
    plane.cancel()
    # A tap deposits once, even when finish repeats the last position.
    plane.begin()
    tip = PixelSmudge(1,0,flow=100,foreground=0x145690FF)
    tip.draw(plane,65,0,0.5)
    tip.finish(plane)
    assert plane.sample(65,0) == 0x14569080
    plane.cancel()
    plane.begin(alpha_locked=True)
    tip = PixelSmudge(1,0,flow=100,foreground=0x145690FF)
    tip.draw(plane,64,0)
    tip.draw(plane,65,0)
    assert plane.sample(64,0) == 0x145690FF and plane.sample(65,0) == 0
    plane.cancel()
    plane.begin(selection=PixelMarquee(64,0,66,1,False,False))
    tip = PixelSmudge(1,100,flow=50,foreground=0x0000FFFF,no_erase=True)
    tip.draw(plane,66,0)
    tip.draw(plane,62,0)
    assert plane.sample(66,0) == 0 and plane.sample(65,0) == 0x0000FF80
    assert plane.sample(64,0) == 0x0000FFFF and plane.sample(63,0) == 0xFF0000FF
    plane.cancel()
    for flow in [-1,101]:
        var rejected = False
        try:
            _ = PixelSmudge(1,50,flow=flow)
        except:
            rejected = True
        assert rejected


def check_spacing(flow: Int) raises:
    var a = PixelPlane(153,31,8*TILE_BYTES)
    a.begin()
    for y in range(31):
        for x in range(153):
            a.put(x,y,UInt32(x*27103+y*10577))
    assert a.commit()
    var b = a.duplicate(8*TILE_BYTES)
    a.begin()
    b.begin()
    var one = PixelSmudge(24,75,40,flow=flow,foreground=0xCC8877FF)
    var many = PixelSmudge(24,75,40,flow=flow,foreground=0xCC8877FF)
    one.draw(a,4,15,0.25)
    one.draw(a,132,15,0.75)
    for j in range(65):
        many.draw(b,Float64(4+j*2),15,0.25+Float64(j)/128)
    one.finish(a)
    many.finish(b)
    for y in range(31):
        for x in range(153):
            assert a.sample(x,y) == b.sample(x,y)
    assert a.commit() and b.commit() and a.undo() and b.undo()
    a.begin()
    var tip = PixelSmudge(256,100)
    tip.draw(a,0,0)
    var refused = False
    try:
        tip.draw(a,8192,0)
    except:
        refused = True
    assert refused and a.can_redo() and not a.pending_count()
    var small = PixelPlane(65,1,2*TILE_BYTES)
    small.begin()
    small.put(62,0,0x102030FF)
    assert small.commit()
    small.begin()
    tip = PixelSmudge(1,100)
    tip.draw(small,62,0)
    refused = False
    try:
        tip.draw(small,64,0)
    except:
        refused = True
    assert refused and not small.sample(63,0) and not small.pending_count()


def main() raises:
    check_carry()
    check_clipping()
    check_no_erase()
    check_flow()
    check_spacing(0)
    check_spacing(39)
    print("Smudge pickup, alpha, seams, pressure, clipping, spacing, rollback and undo passed")
