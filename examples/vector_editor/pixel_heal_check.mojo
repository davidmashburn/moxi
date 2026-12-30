"""Lighting, edge support, selection and source stability for Heal."""
from moxi.pixel_heal import PixelHeal
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def lighting() raises:
    var plane = PixelPlane(200,32,12*TILE_BYTES)
    plane.begin()
    for y in range(32):
        for x in range(32):
            plane.put(48+x,y,(UInt32(100+x+2*y) << 24) | 0x005080FF)
            plane.put(115+x,y,0x405060FF)
    plane.put(64,16,0x00000080)
    plane.put(131,16,0x504050FF)
    plane.put(130,15,0xFF0020FF)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    var brush = PixelHeal(15,255,67,0)
    brush.draw(plane,64.5,16.5)
    brush.finish(plane)
    assert plane.sample(64,16) == 0xA4407080
    assert plane.sample(63,15) == 0xFF0040FF
    assert plane.sample(65,15) == 0x935080FF
    assert plane.sample(64,16,False) == 0x00000080
    assert plane.commit() and plane.undo() and plane.sample(64,16) == 0x00000080
    assert plane.redo() and plane.sample(64,16) == 0xA4407080


def edges() raises:
    var plane = PixelPlane(120,32,10*TILE_BYTES)
    plane.begin()
    for x in range(120):
        plane.put(x,15,UInt32(0x406080FF) if x < 60 else UInt32(0x8090A0FF))
    plane.put(1,15,0x58709080)
    plane.put(64,15,0x10101080)
    plane.put(65,15,0xAA442200)
    plane.put(3,15,0x00881100)
    plane.put(66,15,0x202020FF)
    assert plane.commit()
    # The one-pixel strip constrains a mean shift but no slope.
    plane.begin()
    var tip = PixelHeal(11,255,-63,0)
    tip.draw(plane,64.5,15.5)
    assert plane.sample(64,15) == 0x54586080
    assert plane.sample(65,15) == 0xAA442200
    assert plane.sample(66,15) == 0x202020FF
    assert plane.sample(64,14) == 0
    plane.cancel()
    plane.begin()
    tip = PixelHeal(9,255,0,-8)
    tip.draw(plane,64.5,15.5)
    assert not plane.commit()
    plane.begin()
    tip = PixelHeal(9,255,-120,0)
    tip.draw(plane,64.5,15.5)
    assert not plane.commit()


def transaction() raises:
    var plane = PixelPlane(192,64,10*TILE_BYTES)
    plane.begin()
    for y in range(64):
        for x in range(192):
            plane.put(x,y,0x808080FF)
    for x in range(54,80):
        plane.put(x,32,0x000000FF)
    assert plane.commit()
    var size = plane.payload_bytes()
    var region = PixelMarquee(60,0,70,64,False,False)
    plane.begin(selection=region)
    var tip = PixelHeal(41,128,64,0,70)
    tip.draw(plane,64.5,32.5)
    tip.draw(plane,68.5,32.5)
    tip.finish(plane)
    assert plane.sample(59,32) == 0x000000FF and plane.sample(70,32) == 0x000000FF
    assert plane.sample(62,32) == 0x404040FF and plane.sample(66,32) == 0x404040FF
    assert plane.pending_count() == 2
    plane.cancel()
    assert plane.payload_bytes() == size
    for budget in [0,TILE_BYTES+4096,5*TILE_BYTES]:
        plane.begin(budget)
        tip = PixelHeal(41,255,64,0)
        var failed = False
        try:
            tip.draw(plane,64.5,32.5)
            tip.draw(plane,1000000,32.5)
        except:
            failed = True
        assert failed and not plane.pending_count() and plane.payload_bytes() == size
        assert plane.sample(64,32) == 0x000000FF and plane.can_undo()


def overlap(split: Bool) raises -> PixelPlane:
    var plane = PixelPlane(128,64,10*TILE_BYTES)
    plane.begin()
    for y in range(64):
        for x in range(128):
            plane.put(x,y,0x808080FF)
    plane.put(44,32,0xC0C0C0FF)
    plane.put(64,32,0x202020FF)
    assert plane.commit()
    plane.begin()
    var tip = PixelHeal(9,255,-20,0)
    tip.draw(plane,64.5,32.5)
    if split:
        tip.draw(plane,70.5,32.5)
    tip.draw(plane,86.5,32.5)
    tip.finish(plane)
    assert plane.sample(64,32) == 0xC0C0C0FF
    assert plane.sample(84,32) == 0x202020FF
    assert plane.commit()
    return plane^


def pressure() raises:
    var plane = PixelPlane(128,96,10*TILE_BYTES)
    plane.begin()
    for y in range(96):
        for x in range(128):
            plane.put(x,y,0x808080FF)
    plane.put(12,30,0xA0A0A0FF)
    plane.put(24,30,0xA0A0A0FF)
    plane.put(18,32,0xA0A0A0FF)
    assert plane.commit()
    plane.begin()
    var tip = PixelHeal(80,255,-64,0)
    tip.draw(plane,76.5,30.5,0.0125)
    tip.draw(plane,88.5,30.5,0.0125)
    tip.finish(plane)
    assert plane.sample(76,30) == plane.sample(88,30) == 0xA0A0A0FF
    assert plane.sample(82,32) == 0x808080FF
    tip.draw(plane,88.5,30.5,0.35)
    tip.finish(plane)
    assert plane.sample(82,32) != 0x808080FF
    var failed = False
    try:
        tip.draw(plane,1e18,0)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.sample(88,30) == 0x808080FF


def pressure_ramp(split: Bool) raises -> PixelPlane:
    var plane = PixelPlane(152,64,10*TILE_BYTES)
    plane.begin()
    for y in range(24,41):
        for x in range(152):
            plane.put(x,y,0x606060FF)
    plane.put(9,31,0xE0E0E0FF)
    assert plane.commit()
    plane.begin()
    var tip = PixelHeal(2,255,-64,0)
    tip.draw(plane,72.5,32.5,0)
    if split:
        tip.draw(plane,73.5,32.5,0.5)
    tip.draw(plane,74.5,32.5,1)
    tip.finish(plane)
    assert plane.commit()
    return plane^


def main() raises:
    pressure()
    lighting()
    edges()
    transaction()
    var first = overlap(False)
    var split = overlap(True)
    for y in range(64):
        for x in range(128):
            assert first.sample(x,y) == split.sample(x,y)
    var ramp = pressure_ramp(False)
    var samples = pressure_ramp(True)
    for y in range(30,35):
        for x in range(70,77):
            assert ramp.sample(x,y) == samples.sample(x,y)
    print("Heal lighting, seams, edges, coverage, overlap, split, rollback and history passed")
