"""Oriented marks through spacing, smoothing, symmetry and timed spray."""
from std.math import cos, sin
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.airbrush import Airbrush
from moxi_vector.pixel_angle import NibSettings, FIXED, PEN, FOLLOW, interpolate
from moxi_vector.pixel_symmetry import PixelSymmetry
from moxi_vector.symmetry import Mirror
from moxi_vector.tilt import TiltNib, PI, tilt_nib, PENCIL, HAS_TILT


def settings() raises:
    var active = NibSettings(PEN,20)
    assert active.active() and active.valid()
    assert not NibSettings(PEN,100).active() and not NibSettings().active()
    for bad in [NibSettings(FOLLOW+1),NibSettings(PEN,19),NibSettings(FIXED,50,-1),
                NibSettings(FIXED,20,181),NibSettings(PEN,101)]:
        var failed = False
        try:
            _ = PixelSymmetry(PixelBrush.start(10,255),Mirror.X,0,0,shape=bad)
        except:
            failed = True
        assert failed
    assert active.resolve(tilt_nib(0,0,PENCIL)).aspect == 1
    assert active.resolve(tilt_nib(PI/2,0,PENCIL | HAS_TILT)).aspect == 1
    assert active.resolve(TiltNib(2,0,1)).aspect == 1
    var mid = active.resolve(tilt_nib(PI*67.5/180,0,PENCIL | HAS_TILT))
    assert abs(mid.aspect-0.6) < 1e-8
    var left = active.resolve(TiltNib(-1,0,1))
    var right = active.resolve(TiltNib(1,0,1))
    var half = interpolate(left,right,0.5)
    assert half.valid() and half.aspect == 0.2 and half.x == -1


def mirrored() raises:
    var brush = PixelBrush.start(17,255,pencil=True)
    var plane = PixelPlane(96,96,12*TILE_BYTES)
    var tips = PixelSymmetry(brush,Mirror.X,48,48,shape=NibSettings(FIXED,25,45))
    plane.begin()
    tips.draw(plane,16,48)
    assert plane.sample(21,53) and not plane.sample(21,43)
    for j in range(39,58):
        for i in range(7,26):
            assert plane.sample(i,j) == plane.sample(95-i,j)
    plane.cancel()
    tips = PixelSymmetry(brush,Mirror.radial(4),48,48,shape=NibSettings(FIXED,20,0))
    plane.begin()
    tips.draw(plane,16,48)
    assert plane.sample(23,48) and not plane.sample(16,55)
    assert plane.sample(47,23) and not plane.sample(54,16)
    assert plane.commit() and plane.undo() and not plane.tile_count()


def stream(split: Bool) raises -> PixelPlane:
    var plane = PixelPlane(96,32,8*TILE_BYTES)
    var brush = PixelBrush.start(16,255,hardness=40)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,steady=4,shape=NibSettings(PEN,20))
    plane.begin()
    tips.draw(plane,16,16,0.5,pen=TiltNib(1,0,1))
    if split:
        for j in [2,3,6,7]:
            var t = Float64(j)/8
            var angle = PI*t/3
            tips.draw(plane,16+64*t,16,0.5+0.5*t,pen=TiltNib(cos(angle),sin(angle),1))
    tips.draw(plane,80,16,1,True,pen=TiltNib(0.5,0.8660254037844386,1))
    assert plane.commit()
    return plane^


def held() raises:
    var brush = PixelBrush.start(17,255,pencil=True)
    var plane = PixelPlane(64,64,4*TILE_BYTES)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(32,10),shape=NibSettings(PEN,20))
    plane.begin()
    tips.draw(plane,16,16,pen=TiltNib(1,0,1))
    tips.hold(plane,100_000_000)
    assert plane.sample(23,16) == 60 and not plane.sample(16,23)
    tips.draw(plane,16,16,now=100_000_000,pen=TiltNib(0,1,1))
    tips.hold(plane,200_000_000)
    assert plane.sample(23,16) == 60 and plane.sample(16,23) == 32
    plane.cancel()
    tips = PixelSymmetry(brush,Mirror.OFF,0,0,shape=NibSettings(PEN,20))
    plane.begin()
    tips.draw(plane,16,16)
    assert plane.sample(23,16) == 255 and plane.sample(16,23) == 255
    plane.cancel()
    tips = PixelSymmetry(brush,Mirror.OFF,0,0,steady=12,shape=NibSettings(PEN,20))
    plane.begin()
    tips.draw(plane,16,16,pen=TiltNib(1,0,1))
    tips.draw(plane,26,16,pen=TiltNib(1,0,1))
    tips.draw(plane,26,16,end=True)
    assert plane.sample(32,16) == 255 and not plane.sample(25,22)
    var failed = False
    try:
        tips.draw(plane,50000,16,pen=TiltNib(0,1,1))
    except:
        failed = True
    assert failed and not plane.payload_bytes()


def corner(split: Bool) raises -> PixelPlane:
    var plane = PixelPlane(128,96,12*TILE_BYTES)
    var brush = PixelBrush.start(17,255,pencil=True)
    var tips = PixelSymmetry(brush,Mirror.X,64,48,shape=NibSettings(FOLLOW,20,0),spacing=100)
    plane.begin()
    tips.draw(plane,16,12)
    var steps = 34 if split else 1
    for i in range(1,steps+1):
        tips.draw(plane,16,12+Float64(i*34)/Float64(steps))
    for i in range(1,steps+1):
        tips.draw(plane,16+Float64(i*34)/Float64(steps),46)
    tips.draw(plane,50,46,end=True)
    assert plane.sample(23,12) and not plane.sample(16,19)
    assert plane.sample(16,36) and not plane.sample(23,29)
    assert plane.sample(40,46) and not plane.sample(33,53)
    for y in range(96):
        for x in range(64):
            assert plane.sample(x,y) == plane.sample(127-x,y)
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    return plane^


def following() raises:
    var a = corner(False)
    var b = corner(True)
    for y in range(96):
        for x in range(128):
            assert a.sample(x,y) == b.sample(x,y)
    var plane = PixelPlane(96,96,12*TILE_BYTES)
    var brush = PixelBrush.start(17,255,pencil=True)
    var tips = PixelSymmetry(brush,Mirror.OFF,0,0,shape=NibSettings(FOLLOW,20,90),spacing=100)
    plane.begin()
    _ = tips.guide_point(plane,16,12,True)
    _ = tips.guide_point(plane,16,46,False)
    assert plane.sample(23,29) and not plane.sample(16,36)
    _ = tips.guide_point(plane,64,64,True)
    assert plane.sample(64,71) and not plane.sample(71,64)
    plane.cancel()
    assert not plane.tile_count()
    tips = PixelSymmetry(brush,Mirror.OFF,0,0,air=Airbrush(32,10),
                         shape=NibSettings(FOLLOW,20,0),spacing=100)
    plane.begin()
    tips.draw(plane,16,12)
    tips.draw(plane,16,46,now=50_000_000)
    tips.draw(plane,16,46,now=60_000_000)
    tips.hold(plane,100_000_000)
    assert plane.sample(16,53) == 60 and not plane.sample(23,46)
    plane.cancel()


def main() raises:
    settings()
    mirrored()
    following()
    held()
    var a = stream(False)
    var b = stream(True)
    for y in range(32):
        for x in range(96):
            assert a.sample(x,y) == b.sample(x,y)
    print("Fixed, following and pen tips, tilt fade, smoothing, spacing, spray, symmetry and rollback passed")
