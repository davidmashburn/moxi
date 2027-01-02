from std.math import exp
from std.collections import List
from moxi.pixel_adjustment import PixelAdjustment, BRIGHTNESS, CONTRAST, GRAYSCALE, NEGATIVE, CLEAR
from moxi.pixel_histogram import PixelHistogram, OPAQUE
import moxi.pixel_curves as curves
import moxi.pixel_levels as levels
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
        if not adjust.HUE <= kind <= adjust.THRESHOLD:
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


def reference(plane: PixelPlane, x: Int, y: Int, kind: Int, amount: Int, locked: Bool,
              gaussian: Bool = False, sharpen_radius: Int = 2) raises -> UInt32:
    # Direct square scan of committed samples, independent of the rolling window.
    var radius = amount if kind == adjust.BLUR else sharpen_radius
    var alpha = 0
    var sums = List[Int](length=3,fill=0)
    var count = 0
    for j in range(y-radius,y+radius+1):
        for i in range(x-radius,x+radius+1):
            var sample = plane.sample(min(plane.width-1,max(0,i)),min(plane.height-1,max(0,j)),False)
            var factor = 1
            if gaussian:
                var denom = Float64((radius+1)*(radius+1))
                factor = Int(0.5+512*exp(-4.5*Float64((x-i)*(x-i))/denom))
                factor *= Int(0.5+512*exp(-4.5*Float64((y-j)*(y-j))/denom))
            count += factor
            var a = Int(sample & 255)*factor
            alpha += a
            for c in range(3):
                sums[c] += a*Int((sample >> UInt32(8*c+8)) & 255)
    var original = plane.sample(x,y,False)
    var before = Int(original & 255)
    var after = (alpha+count//2)//count if kind == adjust.BLUR and not locked else before
    var weight = Int(plane.paint_coverage(x,y))
    var src = weight*after
    var dst = (255-weight)*before
    var result = UInt32((src+dst+127)//255)
    if not result:
        return original & 0xFFFFFF00
    for c in range(3):
        var shift = UInt32(8*c+8)
        var old = Int((original >> shift) & 255)
        var channel = (sums[c]+alpha//2)//alpha
        if kind == adjust.SHARPEN:
            channel = max(0,min(255,(100*old+amount*(old-channel)+50)//100))
        result |= UInt32((src*channel+dst*old+(src+dst)//2)//(src+dst)) << shift
    return result


def neighborhoods() raises:
    var plane = PixelPlane(131,69,32*TILE_BYTES)
    plane.begin()
    for y in range(45,64):
        for x in range(44,64):
            plane.put(x,y,UInt32(x*3)<<24 | UInt32(y*4)<<16 | UInt32((x+y)*2)<<8 | UInt32((x*y)%256))
    plane.put(0,0,0xDEADBE00)
    plane.put(1,0,0xABCDEF80)
    plane.put(64,64,0xFF00FF00)
    plane.put(130,68,0xFFA011FF)
    assert plane.commit()
    for kind in [adjust.BLUR,adjust.SHARPEN]:
        for locked in [True,False]:
            for amount in [0,adjust.default_amount(kind),adjust.maximum(kind)]:
                for selection in [PixelMarquee.all(),PixelMarquee(51,51,70,68,True,True,4)]:
                    plane.begin(alpha_locked=locked,selection=selection)
                    var edit = PixelAdjustment(plane,kind,amount)
                    var steps = 0
                    while not edit.advance(plane,1):
                        steps += 1
                        assert steps < 12
                    if not amount:
                        assert not plane.pending_count()
                    else:
                        for y in [0,1,44,52,60,63,64,65,68]:
                            for x in [0,1,44,52,59,63,64,65,79,80,115,127,128,130]:
                                assert plane.sample(x,y) == reference(plane,x,y,kind,amount,locked)
                    plane.cancel()
    # Strength and radius are independent. Include the one-pixel
    # step to a missing tile and a feathered selection across the seam.
    for r in range(1,17):
        for gaussian in [False,True]:
            for strength in [23,200]:
                plane.begin(alpha_locked=strength == 23,selection=PixelMarquee(51,51,70,68,True,True,4))
                var sharp = PixelAdjustment(plane,adjust.SHARPEN,strength,gaussian=gaussian,sharpen_radius=r)
                assert sharp.advance(plane,12)
                for y in [52,60,63,64,68]:
                    for x in [51,52,56,60,63,64,65,68]:
                        assert plane.sample(x,y) == reference(plane,x,y,adjust.SHARPEN,strength,
                                                              strength == 23,gaussian=gaussian,sharpen_radius=r)
                plane.cancel()
    for invalid in [-1,0,17,255]:
        var rejected = False
        try:
            _ = PixelAdjustment(plane,adjust.SHARPEN,0,sharpen_radius=invalid)
        except:
            rejected = True
        assert rejected
    var wrong_kind = False
    try:
        _ = PixelAdjustment(plane,adjust.BLUR,4,sharpen_radius=5)
    except:
        wrong_kind = True
    assert wrong_kind
    # Compare separable Gaussian passes with the direct two-dimensional
    # kernel, including clamped corners, sparse tiles and partial coverage.
    for r in range(1,17):
        for locked in [False,True]:
            for selection in [PixelMarquee.all(),PixelMarquee(51,51,70,68,True,True,4)]:
                plane.begin(alpha_locked=locked,selection=selection)
                var blur = PixelAdjustment(plane,adjust.BLUR,r,gaussian=True)
                var steps = 0
                while not blur.advance(plane,1):
                    steps += 1
                    assert steps < 12
                for y in [0,1,52,61,63,64,67,68]:
                    for x in [0,1,52,60,63,64,65,68,127,128,130]:
                        assert plane.sample(x,y) == reference(plane,x,y,adjust.BLUR,r,locked,True)
                plane.cancel()
    var refused = False
    try:
        _ = PixelAdjustment(plane,adjust.GRAYSCALE,100,gaussian=True)
    except:
        refused = True
    assert refused
    # Selection may lie entirely in a missing tile next to the source.
    plane.begin(selection=PixelMarquee(64,55,65,56,False,False))
    var bleed = PixelAdjustment(plane,adjust.BLUR,1)
    assert bleed.advance(plane,12) and plane.pending_count() == 1
    var edge = plane.sample(64,55)
    assert edge & 255 and plane.commit()
    assert plane.undo() and not plane.sample(64,55)
    assert plane.redo() and plane.sample(64,55) == edge

    var huge = PixelPlane(MAX_SIDE,MAX_SIDE,2*TILE_BYTES)
    huge.begin()
    huge.put(63,63,0xFFFFFFFF)
    assert huge.commit()
    huge.begin()
    var short = PixelAdjustment(huge,adjust.BLUR,1)
    var failed = False
    try:
        _ = short.advance(huge,8)
    except:
        failed = True
    assert failed and not huge.pending_count() and huge.payload_bytes() == TILE_BYTES
    assert huge.sample(63,63) == 0xFFFFFFFF and not huge.sample(64,64)


def ranges() raises:
    var plane = PixelPlane(65,1,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x204080FF)
    plane.put(1,0,0x20408000)
    plane.put(63,0,0x0040FF80)
    plane.put(64,0,0xFF8040FF)
    assert plane.commit()
    plane.begin()
    var spec = levels.PixelLevels()
    var identity = PixelAdjustment(plane,adjust.LEVELS,0,spec)
    assert identity.advance(plane,2) and not plane.commit()
    spec[levels.RED] = levels.LevelRange(32,192)
    spec[levels.GREEN] = levels.LevelRange(gamma=200)
    spec[levels.BLUE] = levels.LevelRange(low=255,high=0)
    plane.begin(alpha_locked=True)
    var edit = PixelAdjustment(plane,adjust.LEVELS,0,spec)
    assert not edit.advance(plane,1) and edit.advance(plane,1)
    assert plane.sample(0,0) == 0x00807FFF
    assert plane.sample(1,0) == 0x20408000
    assert plane.sample(63,0) == 0x00800080
    assert plane.sample(64,0) == 0xFFB5BFFF
    assert plane.commit() and plane.undo() and plane.redo() and plane.undo()
    # Apply the master after the individual channels, keeping fractional
    # intermediates through a steep contrast stretch.
    spec[levels.RGB] = levels.LevelRange(127,128,100,10,210)
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    edit = PixelAdjustment(plane,adjust.LEVELS,0,spec)
    assert edit.advance(plane,2)
    # sqrt(64*255) = 127.74975, mapping to 160 before 128/255 coverage.
    assert plane.sample(0,0) == 0x157045FF
    assert plane.sample(63,0) == 0x0040FF80
    plane.cancel()
    assert plane.can_redo()
    for invalid in [levels.LevelRange(-1),levels.LevelRange(2,2),levels.LevelRange(2,1),
                    levels.LevelRange(0,256),levels.LevelRange(gamma=9),levels.LevelRange(gamma=1001),
                    levels.LevelRange(low=-1),levels.LevelRange(high=256)]:
        spec[levels.GREEN] = invalid
        var rejected = False
        try:
            _ = PixelAdjustment(plane,adjust.LEVELS,0,spec)
        except:
            rejected = True
        assert rejected


def sample_curves():
    var spec = curves.PixelCurves()
    var sample = UInt32(0x20408001)
    assert spec.pick(levels.RED,sample) == 1 and spec.red.x(1) == 32
    assert spec.pick(levels.GREEN,sample) == 1 and spec.green.x(1) == 64
    assert spec.pick(levels.BLUE,sample) == 1 and spec.blue.x(1) == 128
    assert spec.pick(levels.RGB,sample) == 1 and spec.rgb.x(1) == 128
    assert spec.red.drag(1,32,200)
    assert spec.rgb.drag(1,128,64)
    spec.rgb.smooth = False
    assert spec.pick(levels.RGB,sample) == 2
    assert spec.rgb.x(2) == 200 and spec.rgb.y(2) == 172
    var saved = spec
    assert spec.pick(levels.RED,sample) == 1 and spec.red.y(1) == 200
    assert spec.pick(levels.RED,0x000000FF) == 0
    assert spec.pick(levels.GREEN,0xFFFFFFFF) == 2
    assert spec.pick(levels.BLUE,0xDEABCD00) == -1
    assert spec.pick(-1,sample) == -1 and spec.pick(levels.CHANNELS,sample) == -1
    assert spec == saved
    for i in range(1,curves.MAX_POINTS-2):
        assert spec.red.add(i,i) == i
    saved = spec
    assert spec.pick(levels.RED,0xCC0000FF) == -1
    assert spec.pick(levels.RED,sample) == curves.MAX_POINTS-2 and spec == saved
    var half = curves.PixelCurves()
    half.blue.smooth = False
    assert half.blue.add(128,63) == 1
    assert half.pick(levels.RGB,0x090440FF) == 1 and half.rgb.x(1) == 32


def tone_corners() raises:
    var curve = curves.ToneCurve()
    assert curve.add(64,32) == 1 and curve.add(128,192) == 2 and curve.add(192,192) == 3
    var smooth = curve
    for i in [-1,0,4,5]:
        assert not curve.toggle_corner(i) and not curve.corner(i)
    assert curve == smooth and curve.toggle_corner(1) and curve != smooth
    assert curve.map(32) == 16 and curve.map(96) == 132
    for x in range(128,256):
        assert curve.map(Float64(x)) == smooth.map(Float64(x))
    assert curve.toggle_corner(2) and curve.map(96) == 112
    assert curve.toggle_corner(1) and curve.map(32) == smooth.map(32)
    curve.smooth = False
    assert curve.map(32) == 16 and curve.corner(2)
    curve.smooth = True
    assert curve.add(5,250) == 1 and not curve.corner(2) and curve.corner(3)
    assert curve.drag(3,130,246) and curve.corner(3)
    assert curve.remove(1) and curve.corner(2)
    assert curve.remove(2) and not curve.corner(2)
    assert curve.add(128,192) == 2 and curve == smooth

    var dense = curves.ToneCurve()
    for i in range(1,curves.MAX_POINTS-1):
        assert dense.add(i,i%2*255) == i
        assert dense.toggle_corner(i)
    assert not dense.toggle_corner(curves.MAX_POINTS-1)
    for i in range(1,curves.MAX_POINTS-1):
        assert dense.corner(i) and dense.map(Float64(i)-0.5) == 127.5
    assert dense.remove(1) and dense.add(1,255) == 1
    assert not dense.corner(1) and dense.corner(15)
    for i in range(curves.MAX_POINTS-2,0,-1):
        assert dense.remove(i)
    assert dense == curves.ToneCurve()


def tone_curves() raises:
    var channel = curves.ToneCurve()
    for x in range(256):
        assert abs(channel.map(Float64(x))-Float64(x)) < 1e-9
    assert not channel.remove(0) and not channel.remove(1)
    assert channel.add(0,12) == -1 and channel.add(255,128) == -1
    assert channel.add(32,256) == -1 and channel.add(128,-1) == -1
    assert channel.add(128,192) == 1 and channel.add(128,64) == -1
    assert channel.add(64,32) == 1
    assert channel.add(192,192) == 3
    # Midpoints on 0..64 and 64..128 have endpoint slopes 0.5, 5/6, 0.
    assert abs(channel.map(32)-(16.0-8.0/3)) < 1e-9
    assert abs(channel.map(96)-(112.0+20.0/3)) < 1e-9
    assert channel.map(160) == 192
    assert channel.drag(1,160,290) and channel.x(1) == 127 and channel.y(1) == 255
    assert channel.drag(2,0,-16) and channel.x(2) == 128 and channel.y(2) == 0
    for i in range(len(channel)-1):
        var last = Float64(channel.y(i))
        for x in range(4*channel.x(i)+1,4*channel.x(i+1)+1):
            var v = channel.map(Float64(x)/4)
            assert Float64(0) <= v <= 255
            assert v >= last if channel.y(i+1) >= channel.y(i) else v <= last
            last = v
        assert last == Float64(channel.y(i+1))
    assert channel.remove(1) and channel.remove(1) and channel.remove(1)
    for i in range(1,curves.MAX_POINTS-1):
        assert channel.add(i,i) == i
    assert channel.add(225,120) == -1 and len(channel) == curves.MAX_POINTS
    assert channel.drag(0,25,255) and not channel.x(0)
    assert channel.drag(len(channel)-1,0,0) and channel.x(len(channel)-1) == 255

    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,8*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x80402080)
    plane.put(1,0,0x80402000)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0x808080FF)
    assert plane.commit()
    var spec = curves.PixelCurves()
    plane.begin()
    var edit = PixelAdjustment(plane,adjust.CURVES,0,curves=spec)
    assert edit.advance(plane,2) and not plane.commit()
    var red = curves.ToneCurve()
    assert red.drag(1,255,127)
    spec[levels.RED] = red
    var master = curves.ToneCurve()
    master.smooth = False
    assert master.add(63,0) == 1 and master.add(64,255) == 2
    spec[levels.RGB] = master
    # 128*127/255 = 63.749..., stretched before rounding to 191.
    plane.begin(alpha_locked=True)
    edit = PixelAdjustment(plane,adjust.CURVES,0,curves=spec)
    assert not edit.advance(plane,1) and edit.advance(plane,1)
    assert plane.sample(0,0) == 0xBFFF0080 and plane.sample(1,0) == 0x80402000
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0xBFFFFFFF
    assert plane.commit() and plane.undo() and plane.redo() and plane.undo()
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    edit = PixelAdjustment(plane,adjust.CURVES,0,curves=spec)
    assert edit.advance(plane,2)
    assert plane.sample(0,0) == 0xA0A01080
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x808080FF
    plane.cancel()
    assert plane.can_redo() and plane.sample(0,0) == 0x80402080


def distributions() raises:
    var hist = PixelHistogram()
    hist.start()
    for _ in range(70_000):
        hist.count(0x121212FF,255)
    hist.count(0xFFFFFFFF,1)
    hist.count(0x00000000,255)
    hist.ready = True
    var low, high, peak = hist.span(levels.RGB)
    assert low == 18 and high == 255 and peak == UInt64(70_000)*OPAQUE*3
    assert hist.weight(levels.BLUE,18) == UInt64(70_000)*OPAQUE
    assert hist.weight(levels.RGB,255) == 765

    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x08404880)
    plane.put(1,0,0xFF000000)
    plane.put(64,0,0xA84048FF)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0xEEFFBBFF)
    assert plane.commit()
    for effect in [adjust.LEVELS,adjust.CURVES]:
        var box = PixelMarquee(0.5,0,65,1,False,False)
        plane.begin(selection=box)
        var edit = PixelAdjustment(plane,effect,0)
        assert not edit.advance(plane,2)
        assert not edit.histogram.ready and not edit.histogram.weight(levels.RGB,64)
        plane.cancel()
        plane.begin(selection=box)
        var spec = levels.PixelLevels()
        spec[levels.RED] = levels.LevelRange(8,168)
        var c = curves.PixelCurves()
        var inverse = curves.ToneCurve()
        assert inverse.drag(0,0,255) and inverse.drag(1,255,0)
        c[levels.RED] = inverse
        edit.remap(plane,spec,c)
        assert not edit.advance(plane,1) and edit.advance(plane,2)
        assert edit.histogram.ready
        assert edit.histogram.weight(levels.RED,8) == 128*128
        assert edit.histogram.weight(levels.RED,168) == OPAQUE
        assert edit.histogram.weight(levels.GREEN,64) == OPAQUE+128*128
        assert edit.histogram.weight(levels.BLUE,72) == OPAQUE+128*128
        assert edit.histogram.weight(levels.RED,255) == 0
        assert edit.histogram.weight(levels.GREEN,0) == 0
        assert edit.histogram.weight(levels.RGB,238) == 0
        var a, b, top = edit.histogram.span(levels.RGB)
        assert a == 8 and b == 168 and top == OPAQUE+128*128
        assert plane.sample(64,0) == (0x004048FF | (UInt32(255 if effect == adjust.LEVELS else 87) << 24))
        plane.cancel()
        plane.begin(selection=box)
        edit.remap(plane)
        assert edit.histogram.ready and edit.advance(plane,0)
        assert edit.histogram.weight(levels.GREEN,64) == OPAQUE+128*128
        assert not plane.commit()
    plane.begin(selection=PixelMarquee(1,0,2,1,False,False))
    var empty = PixelAdjustment(plane,adjust.LEVELS,0)
    assert empty.advance(plane,3)
    var a, b, top = empty.histogram.span(levels.RGB)
    assert a == -1 and b == -1 and not top
    plane.cancel()


def main() raises:
    distributions()
    sample_curves()
    tone_corners()
    tone_curves()
    ranges()
    colors()
    adjustments()
    neighborhoods()
    sparse()
    print("Sparse color adjustments, histograms, curves, levels, blur, sharpen, edge coverage, alpha lock, rollback and history passed")
