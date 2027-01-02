"""Compare symmetric tips on RGBA and mask planes in one transaction."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_texture import PixelTexture, GRAIN
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi_vector.symmetry import Mirror, MAX_SPOKES
from moxi_vector.pixel_symmetry import PixelSymmetry, SizePressure, OpacityPressure
from moxi_vector.airbrush import Airbrush
from moxi_vector.ink import InkBrush, InkSample, speed_scale, SOFT_PRESSURE, FIRM_PRESSURE, LINEAR_PRESSURE


def grid() raises:
    var plane = PixelPlane(130,132,32*TILE_BYTES)
    var pencil = PixelBrush.start(1,0x12345680,pencil=True)
    var tips = PixelSymmetry(pencil,Mirror.BOTH,65,66)
    plane.begin()
    tips.draw(plane,1,2)
    tips.draw(plane,64,2)
    for y in [2,129]:
        for x in range(130):
            if 1 <= x <= 128:
                assert plane.sample(x,y) == 0x12345680
            else:
                assert not plane.sample(x,y)
    assert not plane.sample(128,130)
    assert plane.commit() and plane.undo() and not plane.tile_count()
    assert plane.redo() and plane.sample(128,129) == 0x12345680
    # A fractional selection weights each destination independently.
    tips = PixelSymmetry(PixelBrush.start(1,0xFFFFFFFF,erase=True),Mirror.X,65,66)
    plane.begin(selection=PixelMarquee(0,2,128.5,3,False,False))
    tips.draw(plane,1.5,2.5)
    assert not (plane.sample(1,2) & 255)
    assert (plane.sample(128,2) & 255) == 64
    assert plane.commit() and plane.undo()
    # Offset pivot, diagonal axis and a source outside the layer.
    tips = PixelSymmetry(pencil,Mirror.Y,40,20,45)
    plane.begin()
    tips.draw(plane,33,4)
    assert plane.sample(24,13) == 0x12345680
    plane.cancel()
    tips = PixelSymmetry(pencil,Mirror.X,-5,0)
    plane.begin()
    tips.draw(plane,-12,4)
    assert plane.sample(1,4) == 0x12345680
    plane.cancel()
    assert plane.can_redo()


def pressure() raises:
    var plane = PixelPlane(129,129,32*TILE_BYTES)
    var soft = PixelBrush.start(23,0xC0402080,hardness=25)
    var tips = PixelSymmetry(soft,Mirror.radial(4,True),64.5,64.5)
    plane.begin()
    tips.draw(plane,64.5,64.5,0.25)
    tips.draw(plane,111.5,64.5,1)
    # (2.875+0.5)/9.25 coverage at the tip's initial quarter pressure.
    assert plane.sample(64,64) == 0xC040202F
    assert plane.sample(111,64) == 0xC0402080
    # One sweep per arm. Coincident reflections must not build opacity.
    var single = PixelPlane(129,129,32*TILE_BYTES)
    single.begin()
    soft.draw(single,64.5,64.5,0.25)
    soft.draw(single,111.5,64.5,1)
    for y in range(129):
        for x in range(129):
            var value = plane.sample(x,y)
            assert value == plane.sample(128-y,x)
            if x >= 80:
                assert value == single.sample(x,y)
    assert plane.commit() and plane.undo() and not plane.tile_count()
    single.cancel()


def mask() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(MAX_SIDE,MAX_SIDE,True))))
    var tips = PixelSymmetry(PixelBrush.start(1,128,pencil=True),Mirror.BOTH,Float64(MAX_SIDE)/2,Float64(MAX_SIDE)/2)
    plane.begin(selection=PixelMarquee(0,0,Float64(MAX_SIDE)-0.5,MAX_SIDE,False,False))
    plane.begin_mask(False)
    tips.draw(plane,0,0)
    tips.draw(plane,0,0)
    var frozen = plane.seal_mask()
    assert frozen.tiles() == 4 and not plane.tile_count()
    for y in [0,MAX_SIDE-1]:
        assert frozen.coverage(0,y,0) == 128
        assert frozen.coverage(MAX_SIDE-1,y,0) == 64
    plane.cancel()
    assert not plane.payload_bytes()


def refusals() raises:
    var brush = PixelBrush.start(1,0xFFFFFFFF)
    for mode in [Mirror.OFF,Mirror(-1),Mirror.radial(MAX_SPOKES+1),Mirror.radial(1,True)]:
        var failed = False
        try:
            _ = PixelSymmetry(brush,mode,0,0)
        except:
            failed = True
        assert failed
    # The original fits, the second tile does not. Preserve redo.
    var plane = PixelPlane(130,1,3*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xBADCAFFF)
    assert plane.commit() and plane.undo()
    var tips = PixelSymmetry(brush,Mirror.X,65,0)
    var failed = False
    plane.begin()
    try:
        tips.draw(plane,1.5,0.5)
    except:
        failed = True
    assert failed and not plane.commit() and plane.can_redo()
    assert not plane.tile_count() and plane.redo()
    # Each individual sweep fits the span limit. Together they exceed
    # it, even when the two images overlap on an empty eraser target.
    var large = PixelPlane(8192,128,2*TILE_BYTES)
    tips = PixelSymmetry(PixelBrush.start(96,0xFFFFFFFF,erase=True),Mirror.X,4096,64)
    large.begin()
    tips.draw(large,100,64)
    failed = False
    try:
        tips.draw(large,8092,64)
    except:
        failed = True
    assert failed and not large.commit() and not large.payload_bytes()


def spacing() raises:
    # Five-pixel pencil, ten-pixel pitch. The second segment starts
    # three pixels into the next interval. No extra dot at release.
    var plane = PixelPlane(144,96,32*TILE_BYTES)
    var ink = PixelBrush.start(5,0xABCDEF80,pencil=True)
    var tips = PixelSymmetry(ink,Mirror.X,72,0,spacing=200)
    plane.begin()
    tips.draw(plane,50,10)
    tips.draw(plane,63,10)
    tips.draw(plane,63,10)
    tips.draw(plane,63,32)
    for y in range(96):
        for x in range(72):
            var dot = (min((x-50)**2,(x-60)**2)+(y-10)**2 <= 6
                       or (x-63)**2+min((y-17)**2,(y-27)**2) <= 6)
            assert plane.sample(x,y) == (UInt32(0xABCDEF80) if dot else UInt32(0))
            assert plane.sample(x,y) == plane.sample(143-x,y)
    assert plane.commit() and plane.undo() and plane.redo()
    # Spacing also applies to an eraser and its mirrored copy.
    tips = PixelSymmetry(PixelBrush.start(5,0xFF,True,True),Mirror.X,72,0,spacing=200)
    plane.begin()
    tips.draw(plane,50,10)
    tips.draw(plane,60,10)
    # Erasure preserves the hidden RGB in both copies.
    assert plane.commit() and plane.sample(60,10) == 0xABCDEF00 and plane.sample(83,10) == 0xABCDEF00
    assert plane.sample(63,17) == 0xABCDEF80 and plane.undo()


def subdivision() raises:
    var ink = PixelBrush.start(10,0xABCDEF80,hardness=40)
    var sparse = PixelPlane(150,150,32*TILE_BYTES)
    var dense = PixelPlane(150,150,32*TILE_BYTES)
    var a = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=150)
    var b = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=150)
    sparse.begin()
    dense.begin()
    a.draw(sparse,20.5,20.5,0.25)
    a.draw(sparse,92.5,116.5,1)
    for i in range(25):
        b.draw(dense,20.5+3*Float64(i),20.5+4*Float64(i),0.25+Float64(i)/32)
    for y in range(150):
        for x in range(150):
            assert sparse.sample(x,y) == dense.sample(x,y)
    assert UInt32(0) < (sparse.sample(20,20) & 255) < (sparse.sample(92,116) & 255)
    assert not sparse.sample(24,26) and sparse.sample(29,32)
    sparse.cancel()
    dense.cancel()
    # 100 steps of 1.1 land exactly at x=111.5, including the endpoint.
    a = PixelSymmetry(PixelBrush.start(1,0xFF,pencil=True),Mirror.OFF,0,0,spacing=110)
    sparse.begin()
    a.draw(sparse,1.5,1.5)
    a.draw(sparse,111.5,1.5)
    assert sparse.sample(111,1) and not sparse.sample(112,1)
    sparse.cancel()


def spaced_mask() raises:
    var plane = PixelPlane(130,1,4*TILE_BYTES)
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(130,1,True))))
    var ink = PixelBrush.start(1,128,pencil=True)
    var tips = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=200)
    plane.begin()
    plane.begin_mask(False)
    tips.draw(plane,0,0)
    tips.draw(plane,129,0)
    var frozen = plane.seal_mask()
    assert frozen.tiles() == 3 and not plane.tile_count()
    for i in range(130):
        assert frozen.coverage(i,0,0) == (UInt8(128) if not (i%2) else UInt8(0))
    plane.cancel()
    for pitch in [-1,201]:
        var refused = False
        try:
            _ = PixelSymmetry(ink,Mirror.Y,0,0,spacing=pitch)
        except:
            refused = True
        assert refused
    # Even off-canvas dabs have a per-event cap. A refusal cancels
    # earlier in-bounds marks without publishing partial work.
    tips = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=1)
    plane.begin()
    tips.draw(plane,0,0)
    var failed = False
    try:
        tips.draw(plane,0,-4097)
    except:
        failed = True
    assert failed and not plane.commit() and not plane.tile_count()


def steady() raises:
    var plane = PixelPlane(128,64,12*TILE_BYTES)
    var ink = PixelBrush.start(1,0x11BBCCFF,pencil=True)
    # Same screen motion and lag under three zoom levels. Reject a
    # small lateral wobble, then finish at the exact release position.
    for scale in [0.5,1.0,2.0]:
        var tips = PixelSymmetry(ink,Mirror.X,64,0,steady=8,scale=scale)
        var lag = Int(8/scale)
        plane.begin()
        tips.draw(plane,4,8)
        tips.draw(plane,4,11)
        tips.draw(plane,4+2*Float64(lag),8)
        for x in range(64):
            assert Bool(plane.sample(x,8)) == (4 <= x <= 4+lag)
            assert plane.sample(x,8) == plane.sample(127-x,8)
            assert not plane.sample(x,9)
        tips.draw(plane,4+2*Float64(lag),8,end=True)
        assert plane.sample(4+2*lag,8) != 0 and plane.sample(123-2*lag,8) != 0
        assert plane.commit() and plane.undo()
    # Pressure changes without movement still enlarge the stationary tip.
    var tap = PixelSymmetry(PixelBrush.start(12,255),Mirror.OFF,0,0,steady=32)
    plane.begin()
    tap.draw(plane,12.5,12.5,0.1)
    assert not plane.sample(16,12)
    tap.draw(plane,12.5,12.5,1)
    assert plane.sample(16,12) != 0
    plane.cancel()
    assert plane.can_redo() and not plane.tile_count()
    for amount in [-1,33]:
        var failed = False
        try:
            _ = PixelSymmetry(ink,Mirror.OFF,0,0,steady=amount)
        except:
            failed = True
        assert failed
    for zoom in [Float64(0),Float64("nan"),Float64("inf")]:
        var failed = False
        try:
            _ = PixelSymmetry(ink,Mirror.X,0,0,steady=8,scale=zoom)
        except:
            failed = True
        assert failed
    # A nonfinite sample inside the dead zone still aborts the stroke.
    plane.begin()
    var rejected = False
    try:
        tap.draw(plane,12.5,12.5,1)
        tap.draw(plane,13,13,Float64("nan"))
    except:
        rejected = True
    assert rejected and plane.can_redo() and not plane.commit()


def steady_ramp() raises:
    # Compare a straight pressure ramp with and without intermediate
    # events. Spacing is downstream of stabilization, including on lift.
    var ink = PixelBrush.start(10,0x12345680,hardness=55)
    var plane = PixelPlane(160,64,16*TILE_BYTES)
    var raw = PixelPlane(160,64,16*TILE_BYTES)
    for pitch in [0,120]:
        var a = PixelSymmetry(ink,Mirror.Y,0,32,spacing=pitch,steady=12)
        var b = PixelSymmetry(ink,Mirror.Y,0,32,spacing=pitch)
        plane.begin()
        raw.begin()
        for i in range(33):
            a.draw(plane,8.5+Float64(i)*4,16.5,0.25+0.75*Float64(i)/32)
        b.draw(raw,8.5,16.5,0.25)
        b.draw(raw,136.5,16.5,1,end=True)
        assert not plane.sample(136,16)
        a.draw(plane,136.5,16.5,1,end=True)
        for y in range(64):
            for x in range(160):
                assert plane.sample(x,y) == raw.sample(x,y)
        plane.cancel()
        raw.cancel()
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(160,64,True))))
    var tips = PixelSymmetry(PixelBrush.start(1,255,pencil=True),Mirror.OFF,0,0,spacing=200,steady=16)
    plane.begin()
    plane.begin_mask(False)
    tips.draw(plane,59,7)
    tips.draw(plane,59,18)
    tips.draw(plane,70,7,end=True)
    var stroke = plane.seal_mask()
    assert stroke.tiles() == 2 and not plane.tile_count()
    for x in range(59,71):
        assert stroke.coverage(x,7,0) == (UInt8(255) if x%2 else UInt8(0))
    plane.cancel()


def speed_response() raises:
    for invalid in [Float64(-1.01),Float64(1.01),Float64("nan"),Float64("inf")]:
        assert not SizePressure(speed=invalid).valid()
    for dt in [Float64(0),Float64(-1),Float64("inf"),Float64("nan")]:
        assert speed_scale(30,dt,-1) == 1
    assert speed_scale(150,0.25,1) == 0.5
    assert speed_scale(150,0.25,-0.5) == 0.75
    assert speed_scale(150,0.25,0) == 1
    # Same pressure curve, minimum fraction and screen velocity as ink.
    var a = InkSample(1,0,0,1,1)
    for speed in [Float64(-1),Float64(-0.25),Float64(0.5),Float64(1)]:
        var pen = InkBrush(16,4,speed=speed,scale=2,midpoint=SOFT_PRESSURE)
        var size = SizePressure(SOFT_PRESSURE,25,speed)
        assert size.valid() and size.active() and SizePressure(speed=speed).active()
        for dx in [Float64(0),Float64(15),Float64(75),Float64(750)]:
            var b = InkSample(2,dx,0,0.5,1.25)
            var factor = speed_scale(dx*2,0.25,speed)
            assert abs(size.size(0.5,factor)*16-pen.response(a,b,b)) < 1e-12
            assert size.size(0,factor) == 0.25


def moving_tips() raises:
    var ink = PixelBrush.start(16,255,pencil=True)
    var plane = PixelPlane(384,64,32*TILE_BYTES)
    var other = PixelPlane(384,64,32*TILE_BYTES)
    var thin = SizePressure(speed=1)
    # One long event or four shorter events at the same speed. Raw
    # pressure still controls opacity, even while speed halves diameter.
    var spaced = PixelSymmetry(ink,Mirror.X,192,0,spacing=200,size=thin,opacity=OpacityPressure(0))
    var split = PixelSymmetry(ink,Mirror.X,192,0,spacing=200,size=thin,opacity=OpacityPressure(0))
    plane.begin()
    other.begin()
    spaced.draw(plane,16,32,0,time=1)
    spaced.draw(plane,144,32,1,end=True,time=1+128.0/600)
    for i in range(5):
        var d = Float64(i)*32
        split.draw(other,16+d,32,d/128,end=i==4,time=1+d/600)
    for y in range(64):
        for x in range(384):
            assert plane.sample(x,y) == other.sample(x,y)
            assert plane.sample(x,y) == plane.sample(383-x,y)
    assert plane.sample(81,32) == 128 and not plane.sample(82,32)
    assert plane.sample(147,32) == 255 and not plane.sample(148,32)
    plane.cancel()
    other.cancel()
    # At 1800 pt/s Fast Thin reaches 25%, Fast Bold 75%. The first
    # contact and an untimed segment use pressure alone. A stationary
    # lift must not leave a full-sized blob at the narrow end.
    for speed in [Float64(1),Float64(-1)]:
        var radius = 2 if speed > 0 else 6
        for zoom in [Float64(0.25),Float64(1),Float64(4)]:
            var pen = PixelSymmetry(ink,Mirror.OFF,0,0,scale=zoom,size=SizePressure(speed=speed))
            plane.begin()
            pen.draw(plane,16,32,time=1)
            pen.draw(plane,80,32,time=1)
            pen.draw(plane,144,32,time=1+64*zoom/1800)
            pen.draw(plane,144,32,end=True,time=2)
            assert plane.sample(16,39) == 255 and plane.sample(80,39) == 255
            assert plane.sample(144,31+radius) and not plane.sample(144,32+radius)
            plane.cancel()
    # The spray clock advances in frames. A small raw movement within
    # the steady radius must not change the repeated tip at x=80.
    var air = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=200,steady=8,size=thin,air=Airbrush(128,10))
    plane.begin()
    air.draw(plane,16,32,now=1,time=1)
    air.draw(plane,88,32,now=1,time=1.12)
    air.draw(plane,87,32,now=100_000_001,time=2)
    air.hold(plane,200_000_001)
    assert plane.sample(83,32) > 128 and not plane.sample(84,32)
    plane.cancel()
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(384,64,True))))
    var mask = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=200,size=SizePressure(minimum=50,speed=1))
    plane.begin()
    plane.begin_mask(False)
    mask.draw(plane,16,32,time=1)
    mask.draw(plane,80,32,time=1+64.0/600)
    mask.draw(plane,112,32,time=Float64("nan"))
    _ = mask.guide_point(plane,208,32,True)
    var stroke = plane.seal_mask()
    assert stroke.coverage(85,32,0) and not stroke.coverage(86,32,0)
    assert stroke.coverage(119,32,0) == 255 and stroke.coverage(215,32,0) == 255
    plane.cancel()


def size_response() raises:
    var ink = PixelBrush.start(16,0xFF,pencil=True)
    var plane = PixelPlane(192,64,16*TILE_BYTES)
    for config in [SizePressure(9),SizePressure(91),SizePressure(50,-1),SizePressure(50,101)]:
        var refused = False
        try:
            _ = PixelSymmetry(ink,Mirror.X,96,0,size=config)
        except:
            refused = True
        assert refused
    # Count the central row of a crisp, even-diameter dab. A 50%
    # minimum maps half pressure to 10, 12 or 14 of 16 pixels.
    for mid in [FIRM_PRESSURE,LINEAR_PRESSURE,SOFT_PRESSURE]:
        var size = SizePressure(mid,50)
        assert size.size(0) == 0.5 and size.size(1) == 1
        var tips = PixelSymmetry(ink,Mirror.X,96,0,size=size)
        plane.begin()
        tips.draw(plane,20,32,0.5)
        var width = 0
        for x in range(96):
            width += Int(plane.sample(x,32) != 0)
            assert plane.sample(x,32) == plane.sample(191-x,32)
        assert width == 8+8*mid//100
        plane.cancel()
    # Pressure is interpolated in the input domain, even with a curved
    # response. A long event and individual dabs must be identical.
    var soft = SizePressure(SOFT_PRESSURE)
    var sparse = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=200,size=soft)
    var dense = PixelSymmetry(ink,Mirror.OFF,0,0,spacing=200,size=soft)
    var other = PixelPlane(192,64,16*TILE_BYTES)
    plane.begin()
    other.begin()
    sparse.draw(plane,16,32,0)
    sparse.draw(plane,144,32,1,end=True)
    for i in range(5):
        dense.draw(other,16+32*Float64(i),32,Float64(i)/4,end=i==4)
    for y in range(64):
        for x in range(192):
            assert plane.sample(x,y) == other.sample(x,y)
    assert plane.sample(85,32) == 255 and not plane.sample(86,32)
    assert plane.commit()
    other.cancel()
    # The fixed-size eraser ignores even a zero-pressure release.
    var fixed = SizePressure(minimum=100)
    var erase = PixelSymmetry(PixelBrush.start(16,255,True,True),Mirror.OFF,0,0,size=fixed)
    plane.begin()
    erase.draw(plane,144,32,0,end=True)
    assert plane.commit() and not plane.sample(151,32) and plane.undo()
    assert plane.sample(151,32) == 255
    plane.install_mask(LayerMask(ChannelRef(PixelChannel(192,64,True))))
    var mask = PixelSymmetry(ink,Mirror.OFF,0,0,size=SizePressure(FIRM_PRESSURE))
    plane.begin()
    plane.begin_mask(False)
    mask.draw(plane,80,32,0.5)
    var stroke = plane.seal_mask()
    assert stroke.coverage(81,32,0) == 255 and not stroke.coverage(82,32,0)
    plane.cancel()


def textured_tips() raises:
    var plane = PixelPlane(130,16,32*TILE_BYTES)
    var grain = PixelTexture(GRAIN,80,1)
    var pencil = PixelBrush.start(1,0x123456FF,pencil=True,texture=grain)
    plane.begin()
    pencil.draw(plane,65,1)
    plane.cancel()
    for mode in [Mirror.OFF,Mirror.X]:
        var tips = PixelSymmetry(pencil,mode,65,8,spacing=200,steady=4)
        plane.begin()
        tips.draw(plane,1,9)
        tips.draw(plane,11,9,end=True)
        for x in range(130):
            var painted = (1 <= x <= 11 and x%2 == 1) or (mode == Mirror.X and 118 <= x <= 128 and x%2 == 0)
            var alpha = UInt32(grain.apply(x,9,255)) if painted else UInt32(0)
            assert (plane.sample(x,9) & 255) == alpha
        assert not plane.sample(65,1)
        plane.cancel()

    # A stabilized, textured pressure ramp finishes at the true lift.
    for steps in [1,4,32]:
        var pen = PixelSymmetry(pencil,Mirror.OFF,0,0,steady=4,opacity=OpacityPressure(0))
        plane.begin()
        for i in range(steps+1):
            var p = Float64(i)/Float64(steps)
            pen.draw(plane,4.5+32*p,9.5,p,end=i == steps)
        for i in range(33):
            var strength = UInt8((255*i+16)//32)
            assert (plane.sample(4+i,9) & 255) == UInt32(grain.apply(4+i,9,strength))
        plane.cancel()


def opacity_response() raises:
    var opacity = OpacityPressure(0)
    assert not OpacityPressure().active() and OpacityPressure().strength(0) == 255
    assert opacity.strength(0) == 0 and opacity.strength(0.5) == 128 and opacity.strength(1) == 255
    assert OpacityPressure(40).strength(0.5) == 179
    var ink = PixelBrush.start(1,255,pencil=True)
    for invalid in [-1,101]:
        var failed = False
        try:
            _ = PixelSymmetry(ink,Mirror.OFF,0,0,opacity=OpacityPressure(invalid))
        except:
            failed = True
        assert failed

    # All 121 evenly spaced marks get the same alpha, independent of
    # pressure packet boundaries, size curve and a mirror across x=128.
    for steps in [1,3,8,24,120]:
        var plane = PixelPlane(256,8,12*TILE_BYTES)
        var pen = PixelSymmetry(ink,Mirror.X,128,0,size=SizePressure(FIRM_PRESSURE,100),
                                opacity=opacity)
        plane.begin()
        for i in range(steps+1):
            var p = Float64(i)/Float64(steps)
            pen.draw(plane,3.5+120*p,3.5,p,end=i == steps)
        for i in range(121):
            var expected = UInt32((255*i+60)//120)
            assert plane.sample(3+i,3) == expected and plane.sample(252-i,3) == expected
        assert plane.commit() and plane.undo() and not plane.tile_count()
        assert plane.redo() and plane.sample(63,3) == 128

    var mask = PixelPlane(128,8,8*TILE_BYTES)
    mask.install_mask(LayerMask(ChannelRef(PixelChannel(128,8,True))))
    mask.begin(selection=PixelMarquee(63.5,0,100,8,False,False))
    mask.begin_mask(False)
    var tips = PixelSymmetry(ink,Mirror.OFF,0,0,opacity=opacity)
    tips.draw(mask,63.5,2.5,0.5)
    tips.draw(mask,64.5,2.5,0.5)
    var stroke = mask.seal_mask()
    assert stroke.coverage(63,2,0) == 64 and stroke.coverage(64,2,0) == 128
    mask.cancel()

    mask.begin()
    tips = PixelSymmetry(ink,Mirror.OFF,0,0,opacity=opacity)
    tips.draw(mask,63.5,2.5,0.5)
    assert mask.sample(63,2) == 128
    var cancelled = False
    try:
        tips.draw(mask,6000,2.5,0)
    except:
        cancelled = True
    assert cancelled and not mask.tile_count()

    # Held spray builds up from the last pressure. No-pressure marks
    # spend no coverage even when many clock ticks are due.
    var air = PixelSymmetry(ink,Mirror.OFF,0,0,air=Airbrush(128,10),opacity=opacity)
    mask.begin()
    air.draw(mask,63.5,2.5,0,now=1)
    air.hold(mask,400_000_001)
    assert not mask.tile_count()
    air.draw(mask,64.5,2.5,0.5,now=400_000_001)
    assert mask.sample(64,2) == 64
    air.hold(mask,500_000_001)
    assert mask.sample(64,2) == 112
    mask.cancel()


def main() raises:
    moving_tips()
    speed_response()
    opacity_response()
    textured_tips()
    size_response()
    steady()
    steady_ramp()
    spacing()
    subdivision()
    spaced_mask()
    grid()
    pressure()
    mask()
    refusals()
    print("Pixel symmetry passed speed, opacity, textures, pressure curves, minimum size, stabilization, zoom, dab spacing, grid ties, independent sweeps, pressure, masks, selection and rollback")
