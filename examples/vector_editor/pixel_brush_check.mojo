"""Exercise pressure, off-page clipping, gesture coverage and undo."""
import moxi.pixel_adjustment as adjust
import moxi.pixel_tone as tones_api
from std.math import sqrt
from moxi.pixel_marquee import PixelMarquee
import moxi.pixel_texture as tx
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_brush import PixelBrush
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE


def tones() raises:
    var plane = PixelPlane(193,2,16*TILE_BYTES)
    plane.begin()
    plane.put(62,0,0x404040FF)
    plane.put(63,0,0x80808080)
    plane.put(64,0,0xC0C0C040)
    plane.put(65,0,0x80808000)
    assert plane.commit()
    var mid = tones_api.PixelTone(tones_api.DODGE,tones_api.MIDTONES,100)
    var brush = PixelBrush.retouch(1,mid)
    plane.begin()
    brush.draw(plane,0.5,0.5)
    brush.draw(plane,192.5,0.5)
    brush.draw(plane,0.5,0.5)
    assert plane.sample(62,0) == 0xA0A0A0FF
    assert plane.sample(63,0) == 0xFFFFFF80
    assert plane.sample(64,0) == 0xDFDFDF40
    assert plane.sample(65,0) == 0x80808000
    assert plane.commit() and plane.undo() and plane.sample(63,0) == 0x80808080
    assert plane.redo() and plane.undo()
    var dark = tones_api.PixelTone(tones_api.BURN,tones_api.HIGHLIGHTS,100)
    brush = PixelBrush.retouch(128,dark)
    plane.begin(alpha_locked=True,selection=PixelMarquee(60,0,64.5,1,False,True))
    brush.draw(plane,64,0)
    # Half a pixel rounds to 128, then inversion leaves 127/255.
    assert plane.paint_coverage(64,0) == 127
    assert plane.sample(64,0) == 0x90909040
    assert plane.sample(63,0) == 0x80808080
    plane.cancel()
    assert plane.can_redo() and plane.sample(64,0) == 0xC0C0C040
    dark.band = tones_api.SHADOWS
    brush = PixelBrush.retouch(128,dark,pencil=True)
    plane.begin()
    brush.draw(plane,64,0)
    assert plane.sample(62,0) == 0x202020FF
    assert plane.sample(63,0) == 0x80808080
    assert plane.sample(64,0) == 0xC0C0C040
    plane.cancel()
    # No coverage allocation for empty tiles, zero exposure or a range miss.
    var constrained = PixelPlane(193,2,TILE_BYTES)
    constrained.begin()
    constrained.put(64,0,0xEEEEEE80)
    constrained.put(65,0,0x30303000)
    assert constrained.commit()
    constrained.begin()
    brush.draw(constrained,64,0)
    assert constrained.payload_bytes() == TILE_BYTES and not constrained.commit()
    mid.exposure = 0
    brush = PixelBrush.retouch(256,mid)
    constrained.begin()
    brush.draw(constrained,65,0)
    assert constrained.payload_bytes() == TILE_BYTES and not constrained.commit()
    # A visible change needs preview memory. Refusal must cancel the edit.
    mid.exposure = 100
    brush = PixelBrush.retouch(64,mid)
    constrained.begin()
    var refused = False
    try:
        brush.draw(constrained,65,0)
    except:
        refused = True
    assert refused and not constrained.commit()
    assert constrained.payload_bytes() == TILE_BYTES and constrained.sample(64,0) == 0xEEEEEE80
    for invalid in [tones_api.PixelTone(tones_api.SHARPEN+1),tones_api.PixelTone(tones_api.BURN,-1),
                    tones_api.PixelTone(tones_api.DODGE,tones_api.SHADOWS,101)]:
        brush = PixelBrush.retouch(32,invalid)
        plane.begin()
        var rejected = False
        try:
            brush.draw(plane,64,0)
        except:
            rejected = True
        assert rejected and not plane.commit() and plane.can_redo()


def focus() raises:
    # A tip that covers every pixel must match the corresponding adjustment.
    var plane = PixelPlane(130,68,32*TILE_BYTES)
    plane.begin()
    for y in range(55,64):
        for x in range(44,64):
            plane.put(x,y,UInt32(x*3)<<24 | UInt32(y*4)<<16 | UInt32((x*y)%256))
    plane.put(0,0,0xFF000080)
    plane.put(1,0,0x00FF0000)
    plane.put(129,67,0x847726FF)
    assert plane.commit()
    for kind in [tones_api.BLUR,tones_api.SHARPEN]:
        var blur = kind == tones_api.BLUR
        for locked in [True,False]:
            for selection in [PixelMarquee.all(),PixelMarquee(51,51,70,68,True,False,4)]:
                plane.begin(alpha_locked=locked,selection=selection)
                var edit = adjust.PixelAdjustment(plane,adjust.BLUR if blur else adjust.SHARPEN,
                                                  2 if blur else 100)
                assert edit.advance(plane,16)
                var expected = List[UInt32]()
                for y in range(plane.height):
                    for x in range(plane.width):
                        expected.append(plane.sample(x,y))
                plane.cancel()
                plane.begin(alpha_locked=locked,selection=selection)
                var brush = PixelBrush.retouch(256,tones_api.PixelTone(kind,exposure=100))
                brush.draw(plane,65,34)
                brush.draw(plane,65,34)
                for y in range(plane.height):
                    for x in range(plane.width):
                        assert plane.sample(x,y) == expected[y*plane.width+x]
                plane.cancel()
    # Bleed into a missing tile at a distant seam, even with a one-cell tip.
    var sparse = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    var seam = MAX_SIDE-64
    sparse.begin()
    sparse.put(seam-1,seam-1,0xFF4400FF)
    assert sparse.commit()
    for amount in [0,50,100]:
        var dot = PixelBrush.retouch(1,tones_api.PixelTone(tones_api.BLUR,exposure=amount))
        sparse.begin()
        dot.draw(sparse,Float64(seam)+0.5,Float64(seam)+0.5)
        assert sparse.sample(seam-1,seam-1) == 0xFF4400FF
        assert not sparse.sample(seam+1,seam)
        if not amount:
            assert not sparse.commit()
            continue
        assert sparse.sample(seam,seam) == UInt32(0xFF440000+amount//10)
        assert sparse.commit() and sparse.undo() and not sparse.sample(seam,seam)
        assert sparse.redo() and sparse.undo()
    sparse.begin(0)
    var refused = False
    var full = PixelBrush.retouch(256,tones_api.PixelTone(tones_api.BLUR,exposure=100))
    try:
        full.draw(sparse,Float64(seam),Float64(seam))
    except:
        refused = True
    assert refused and not sparse.pending_count() and sparse.can_redo()


def cloning() raises:
    var plane = PixelPlane(132,3,20*TILE_BYTES)
    plane.begin()
    for x in range(132):
        plane.put(x,0,UInt32(x) << 24 | UInt32(0x1234FF))
    plane.put(0,1,0xFF000080)
    plane.put(1,1,0x11223300)
    plane.put(65,2,0x0000FF40)
    assert plane.commit()
    # The destination covers most of the source. Every sample must use
    # the original strip, including after crossing two tile boundaries.
    var brush = PixelBrush.clone(1,255,-3,0)
    plane.begin()
    brush.draw(plane,0.5,0.5)
    brush.draw(plane,131.5,0.5)
    brush.draw(plane,0.5,0.5)
    for x in range(132):
        var from_x = x if x < 3 else x-3
        assert plane.sample(x,0) == plane.sample(from_x,0,False)
    assert plane.commit() and plane.undo()
    plane.begin(selection=PixelMarquee(65.5,2,67,3,False,False))
    brush = PixelBrush.clone(1,128,-65,-1)
    brush.draw(plane,65.5,2.5)
    brush.draw(plane,66.5,2.5)
    brush.draw(plane,65.5,2.5)
    assert plane.sample(65,2) == 0x5D00A258
    assert not plane.sample(66,2)
    plane.cancel()
    assert plane.can_redo() and plane.sample(65,2) == 0x0000FF40
    plane.begin(alpha_locked=True)
    brush = PixelBrush.clone(1,128,-65,-1)
    brush.draw(plane,65.5,2.5)
    assert plane.commit() and plane.sample(65,2) == 0x4000BF40
    assert plane.undo() and plane.sample(65,2) == 0x0000FF40
    plane.begin()
    brush = PixelBrush.clone(1,255,1,0)
    brush.draw(plane,0.5,1.5)
    assert not plane.pending_count() and not plane.commit() and plane.can_redo()


def tips() raises:
    var plane = PixelPlane(150,85,32*TILE_BYTES)
    plane.begin()
    var pencil = PixelBrush.start(1,0xAB120480,pencil=True)
    pencil.draw(plane,0.001,1.999)
    pencil.draw(plane,144.99,1.01)
    pencil.draw(plane,0.1,1.5)
    for x in range(145):
        assert plane.sample(x,1) == 0xAB120480
        assert not plane.sample(x,0) and not plane.sample(x,2)
    assert not plane.sample(145,1)
    assert plane.commit() and plane.undo()
    plane.begin(selection=PixelMarquee(63.5,63,65,65,False,False))
    pencil = PixelBrush.start(2,0xDDEEFFFF,pencil=True)
    pencil.draw(plane,63.9,64.03)
    for y in [63,64]:
        assert plane.sample(63,y) == 0xDDEEFF80
        assert plane.sample(64,y) == 0xDDEEFFFF
    plane.cancel()
    assert plane.can_redo()
    plane.begin()
    var soft = PixelBrush.start(11,0x123456FF,hardness=0)
    soft.draw(plane,63.5,64.5)
    assert plane.sample(63,64) == 0x123456FF
    assert plane.sample(66,64) == 0x12345680
    assert plane.sample(68,64) == 0x1234562B
    assert not plane.sample(69,64)
    assert plane.commit()
    plane.begin()
    var clone = PixelBrush.clone(11,255,-64,0,0)
    clone.draw(plane,127.5,64.5)
    assert plane.sample(127,64) == 0x123456FF
    assert plane.sample(130,64) == 0x12345640
    plane.cancel()
    plane.begin()
    var wide = PixelBrush.start(256,0xCC00FFFF,hardness=25)
    wide.draw(plane,75,42)
    assert plane.pending_count() == 6
    plane.cancel()
    for hardness in [-1,101]:
        plane.begin()
        var bad = PixelBrush.start(4,0xFFFFFFFF,hardness=hardness)
        var failed = False
        try:
            bad.draw(plane,0.5,0.5)
        except:
            failed = True
        assert failed and not plane.commit()


def sparse_rows() raises:
    # Disjoint bits at both ends, an empty middle tile, then a partial
    # tile. Scratch from a populated neighbor must never become a backdrop.
    var plane = PixelPlane(131,3,10*TILE_BYTES)
    var scalar = PixelPlane(131,3,10*TILE_BYTES)
    plane.begin()
    scalar.begin()
    for x in [0,1,31,63,128,130]:
        var old = UInt32(0x12AB3400) | UInt32(x+10)
        plane.put(x,1,old)
        scalar.put(x,1,old)
    assert plane.commit() and scalar.commit()
    var scratch = List[UInt32](length=64,fill=0xFFFFFFFF)
    for lock in [False,True]:
        plane.begin(alpha_locked=lock)
        scalar.begin(alpha_locked=lock)
        for base in [0,64,128]:
            var bits = UInt64(5) if base == 128 else UInt64(0x8000000080000001)
            plane.paint_row_once(base,1,bits,0x99BBEE80,scratch)
            for i in range(min(64,131-base)):
                if bits & (UInt64(1) << UInt64(i)):
                    scalar.paint(base+i,1,0x99BBEE80)
                assert plane.sample(base+i,1) == scalar.sample(base+i,1)
        plane.cancel()
        scalar.cancel()

        # Exercise the brush backdrop loader across the same tile seams.
        plane.begin(alpha_locked=lock)
        scalar.begin(alpha_locked=lock)
        var brush = PixelBrush.start(12,0x99BBEE80,pencil=True)
        brush.draw(plane,0,1)
        brush.draw(plane,131,1)
        for y in range(3):
            for x in range(131):
                scalar.paint(x,y,0x99BBEE80,once=True)
                assert plane.sample(x,y) == scalar.sample(x,y)
        assert plane.payload_bytes() == scalar.payload_bytes()
        plane.cancel()
        scalar.cancel()


def broad_rows() raises:
    # Compare repeated wider dabs to scalar paint, including the switch
    # from a narrow tip and the last partial tile row and column.
    var plane = PixelPlane(139,67,20*TILE_BYTES)
    var scalar = PixelPlane(139,67,20*TILE_BYTES)
    plane.begin()
    scalar.begin()
    for y in range(67):
        for x in range(139):
            var original = UInt32(0x17459100) | UInt32((3*x+y)%256)
            plane.put(x,y,original)
            scalar.put(x,y,original)
    assert plane.commit() and scalar.commit()
    var selection = PixelMarquee(3.25,2,138.5,68,True,False,4)
    for locked in [False,True]:
        for erase in [False,True]:
            plane.begin(alpha_locked=locked,selection=selection)
            scalar.begin(alpha_locked=locked,selection=selection)
            var brush = PixelBrush.start(256,0xB048107F,erase,hardness=0)
            for radius in [4,5,6,7,8,12,32,112,128,112]:
                brush.draw(plane,64.5,64.5,Float64(radius)/128)
                for y in range(67):
                    for x in range(139):
                        var dx = Float64(x-64)
                        var dy = Float64(y-64)
                        var edge = Float64(radius)+0.5-sqrt(dx*dx+dy*dy)
                        var weight = UInt8(max(0.0,edge)*255/128.5+0.5)
                        scalar.paint(x,y,0xB048107F,weight,erase,once=True)
                        assert plane.sample(x,y) == scalar.sample(x,y)
                assert plane.payload_bytes() == scalar.payload_bytes()
            plane.cancel()
            scalar.cancel()
    var limited = PixelPlane(65,2,2*TILE_BYTES)
    limited.begin()
    var pencil = PixelBrush.start(96,0xFFFFFFFF,pencil=True)
    try:
        pencil.draw(limited,32,1)
        assert False
    except:
        assert not limited.commit() and limited.payload_bytes() == 0


def textures() raises:
    var grain = tx.PixelTexture(tx.GRAIN)
    assert grain.apply(63,64,255) == 207 and grain.apply(64,64,255) == 174
    assert grain.apply(MAX_SIDE-1,MAX_SIDE-1,255) == 14
    assert tx.PixelTexture(tx.WEAVE).apply(3,1,255) == 255
    assert tx.PixelTexture(tx.WEAVE).apply(7,1,255) == 32
    assert tx.PixelTexture(tx.DOTS).apply(3,3,255) == 255
    assert tx.PixelTexture(tx.DOTS).apply(0,0,255) == 0
    assert tx.PixelTexture(tx.DOTS,50).apply(0,0,255) == 128
    assert tx.PixelTexture(tx.DOTS,0).apply(0,0,177) == 177
    for kind in [tx.GRAIN,tx.WEAVE,tx.DOTS]:
        var pattern = tx.PixelTexture(kind,85,1)
        var plane = PixelPlane(140,75,32*TILE_BYTES)
        var other = PixelPlane(140,75,32*TILE_BYTES)
        var tool = PixelBrush.start(40,0xA06834FF,hardness=55,texture=pattern)
        var split = tool
        plane.begin()
        other.begin()
        tool.draw(plane,4.5,63.5,0.5)
        tool.draw(plane,132.5,63.5)
        for i in range(17):
            split.draw(other,4.5+Float64(i)*8,63.5,0.5+Float64(i)/32)
        # Retracing the same path must not build opacity within a stroke.
        split.draw(other,4.5,63.5,0.5)
        for y in range(plane.height):
            for x in range(plane.width):
                assert plane.sample(x,y) == other.sample(x,y)
        for x in range(5,133):
            assert (plane.sample(x,63) & 255) == UInt32(pattern.apply(x,63,255))
        other.cancel()
        assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
        other.install_mask(LayerMask(ChannelRef(PixelChannel(140,75,True))))
        other.begin()
        other.begin_mask(False)
        var mask = PixelBrush.start(40,255,hardness=55,texture=pattern)
        mask.draw(other,4.5,63.5,0.5)
        mask.draw(other,132.5,63.5)
        var ink = other.seal_mask()
        for y in range(plane.height):
            for x in range(plane.width):
                assert UInt32(ink.coverage(x,y,0)) == (plane.sample(x,y) & 255)
        other.cancel()
        assert not other.tile_count()
    # The narrow pencil and eraser take a different path from batched rows.
    var small = PixelPlane(129,1,12*TILE_BYTES)
    small.begin()
    for x in range(small.width):
        small.put(x,0,0xFFFFFFFF)
    assert small.commit()
    var eraser = PixelBrush.start(1,255,True,True,texture=grain)
    small.begin()
    eraser.draw(small,0,0)
    eraser.draw(small,128,0)
    for x in range(small.width):
        assert (small.sample(x,0) & 255) == 255-UInt32(grain.apply(x,0,255))
    small.cancel()
    for invalid in [tx.PixelTexture(-1),tx.PixelTexture(tx.DOTS+1),tx.PixelTexture(tx.GRAIN,101),
                    tx.PixelTexture(tx.WEAVE,100,-1),tx.PixelTexture(tx.DOTS,100,tx.MAX_SHIFT+1)]:
        small.begin()
        small.put(0,0,0)
        var bad = PixelBrush.start(1,255,texture=invalid)
        var failed = False
        try:
            bad.draw(small,0,0)
        except:
            failed = True
        assert failed and small.sample(0,0) == 0xFFFFFFFF


def main() raises:
    textures()
    tones()
    focus()
    sparse_rows()
    broad_rows()
    tips()
    cloning()
    var a = PixelPlane(150,85,16*TILE_BYTES)
    var b = PixelPlane(150,85,16*TILE_BYTES)
    var brush = PixelBrush.start(20,0xAABBCC80)
    var subdivided = brush
    a.begin()
    b.begin()
    brush.draw(a,0.5,5.5,0.25)
    brush.draw(a,144.5,77.5,1)
    for i in range(73):
        subdivided.draw(b,0.5+2*Float64(i),5.5+Float64(i),0.25+Float64(i)/96)
    for i in range(73):
        subdivided.draw(b,144.5-2*Float64(i),77.5-Float64(i),1-Float64(i)/96)
    for y in range(85):
        for x in range(150):
            assert a.sample(x,y) == b.sample(x,y)
    assert a.sample(0,5) == 0xAABBCC80
    assert a.sample(0,10) == 0
    assert a.sample(144,70) == 0xAABBCC80
    assert a.sample(64,37,False) == 0
    assert a.sample(64,37) == 0xAABBCC80
    assert a.commit()
    assert a.payload_bytes() == a.tile_count()*TILE_BYTES
    b.cancel()
    # The fade is measured from the edge of the same tapered sweep.
    var smooth = PixelBrush.start(20,0xAABBCC80,hardness=25)
    var stepped = smooth
    var compare = PixelPlane(150,85,16*TILE_BYTES)
    compare.begin()
    b.begin()
    smooth.draw(compare,0.5,5.5,0.25)
    smooth.draw(compare,144.5,77.5,1)
    for i in range(73):
        stepped.draw(b,0.5+2*Float64(i),5.5+Float64(i),0.25+Float64(i)/96)
    for y in range(85):
        for x in range(150):
            assert compare.sample(x,y) == b.sample(x,y)
    compare.cancel()
    b.cancel()
    assert b.payload_bytes() == 0
    var eraser = PixelBrush.start(4,0,True)
    a.begin()
    eraser.draw(a,64.5,37.5)
    eraser.draw(a,64.5,37.5)
    assert a.sample(64,37) == 0xAABBCC00
    assert a.sample(64,39) == 0xAABBCC40
    assert a.commit()
    assert a.undo() and a.sample(64,37) == 0xAABBCC80
    assert a.redo() and a.sample(64,37) == 0xAABBCC00

    # Linear pressure crosses the subpixel radius floor at the midpoint.
    var low = PixelBrush.start(2,0xFFFFFFFF)
    var middle = low
    var c = PixelPlane(150,85,16*TILE_BYTES)
    b.begin()
    c.begin()
    low.draw(b,0.5,10.5,0)
    low.draw(b,100.5,10.5,1)
    middle.draw(c,0.5,10.5,0)
    middle.draw(c,50.5,10.5,0.5)
    middle.draw(c,100.5,10.5,1)
    for x in range(102):
        assert b.sample(x,11) == c.sample(x,11)
    b.cancel()
    c.cancel()

    var line = PixelBrush.start(1,0xABCDEFff)
    b.begin()
    line.draw(b,-1000,0.5)
    line.draw(b,1000,0.5)
    for i in range(150):
        assert b.sample(i,0) == 0xABCDEFff and b.sample(i,1) == 0
    b.cancel()

    var tiny = PixelPlane(65,1,2*TILE_BYTES)
    tiny.begin()
    line = PixelBrush.start(1,0xFF)
    line.draw(tiny,0.5,0.5)
    assert tiny.payload_bytes() == TILE_BYTES*5//4
    try:
        line.draw(tiny,64.5,0.5)
        assert False
    except:
        assert tiny.payload_bytes() == 0 and not tiny.commit()
    var blank = PixelPlane(64,64,0)
    blank.begin()
    eraser.draw(blank,3.5,3.5)
    assert not blank.commit() and blank.payload_bytes() == 0
    var exact = PixelPlane(64,64,5*TILE_BYTES//4)
    exact.begin()
    line = PixelBrush.start(4,0x101112FF)
    line.draw(exact,10.5,10.5,0.125)
    line.draw(exact,10.5,10.5,1)
    assert exact.sample(10,12) == 0x10111280
    line.draw(exact,10.5,63.5,1)
    assert exact.sample(10,40) == 0x101112FF
    assert exact.commit()
    var huge = PixelPlane(MAX_SIDE,MAX_SIDE,256*TILE_BYTES)
    huge.begin()
    try:
        line.draw(huge,MAX_SIDE,0.5)
        assert False
    except:
        assert not huge.commit() and huge.payload_bytes() == 0
    print("Textures, dodge, burn, blur, sharpen, pencil, hardness, pressure sweeps, coverage, clipping, cancellation and undo passed")
