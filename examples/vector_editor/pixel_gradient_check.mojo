"""Pixel gradient sampling, sparse traversal and transactional painting."""
from moxi_vector.gradient_axis import GradientAxis
from moxi_vector.ink import InkSample
from moxi.srgb import linear_srgb, srgb_byte
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_channel import PixelChannel
from moxi.pixel_marquee import PixelMarquee, SUBTRACT, ADD
from moxi.pixel_gradient import LINEAR, RADIAL, BILINEAR, SQUARE, CONE, SWEEP
from moxi.pixel_gradient import STRAIGHT, CURVED, SINE, SPHERE_INCREASING, SPHERE_DECREASING, STEP
from moxi.pixel_gradient import ENCODED_RGB, LINEAR_RGB, HSV_CCW, HSV_CW
from moxi.pixel_gradient import GradientStop, MAX_INNER_STOPS
from moxi.pixel_gradient import GradientRamp, PixelGradient, EXTEND, REPEAT, REFLECT


def handles():
    var axis = GradientAxis(InkSample(0,0,0),InkSample(0,100,0))
    # At 2x the 10-unit offset grabs the end. A second contact cannot finish it.
    assert not axis.drag(InkSample(1,110,0),2,False,True,False,False)
    assert not axis.drag(InkSample(2,180,0),2,False,False,True,False)
    assert axis.drag(InkSample(1,160,0),2,False,False,True,False)
    assert axis.end.x == 150 and not axis.dragging()
    assert not axis.drag(InkSample(1,50,10),2,False,True,False,False)
    assert axis.drag(InkSample(1,60,30),2,False,False,True,False)
    assert axis.start.x == 10 and axis.end.x == 160 and axis.start.y == axis.end.y == 20
    # Pen takeover discards an unfinished redraw even for a shared id.
    assert not axis.drag(InkSample(1,50,32),2,False,True,False,False)
    assert not axis.drag(InkSample(1,60,33),2,False,False,False,False)
    assert axis.start.x == 50
    assert not axis.drag(InkSample(1,10,20),2,True,True,False,False)
    assert not axis.drag(InkSample(1,77,0),2,False,False,False,True)
    assert axis.drag(InkSample(1,30,20),2,True,False,True,False)
    assert axis.start.x == 30 and axis.end.x == 160
    for x in [30.0,160.0,1e13]:
        assert not axis.drag(InkSample(4,30,20),1,True,True,False,False)
        assert not axis.drag(InkSample(4,Float64(x),20),1,True,False,True,False)
        assert axis.start.x == 30 and not axis.dragging()
    for cancel in [True,False]:
        assert not axis.drag(InkSample(4,50,50),1,True,True,False,False)
        assert axis.drag(InkSample(4,60,60),1,True,False,True,cancel) == (not cancel)
        assert axis.start.x == Float64(30 if cancel else 50)
        assert axis.end.x == Float64(160 if cancel else 60)
    # Nearest handle wins even with overlapping touch targets.
    assert not axis.drag(InkSample(4,52,52),1,True,True,False,False)
    assert axis.drag(InkSample(4,42,52),1,True,False,True,False)
    assert axis.start.x == 40 and axis.end.x == 60


def sampling() raises:
    var first = UInt32(0xFF800000)
    var last = UInt32(0x0080FFFF)
    var linear = GradientRamp(1.5,2.5,5.5,2.5,first,last)
    assert linear.sample(0,1) == first
    assert linear.sample(3,99) == 0x80808080
    assert linear.sample(7,4) == last
    var circle = GradientRamp(0.5,0.5,6.5,8.5,first,last,True)
    assert circle.sample(3,4) == linear.sample(3,2)
    assert circle.sample(10,0) == last
    assert circle.sample(0,-11) == last
    var square = GradientRamp(0.5,0.5,6.5,8.5,first,last,shape=SQUARE)
    assert square.sample(4,4) == square.sample(-4,0) == linear.sample(3,2)
    assert square.sample(-8,2) == last and square.sample(0,0) == first
    var bilateral = GradientRamp(0.5,0.5,6.5,8.5,first,last,shape=BILINEAR)
    assert bilateral.sample(3,4) == bilateral.sample(-3,-4) == linear.sample(3,2)
    assert bilateral.sample(-8,6) == first and bilateral.sample(-6,-8) == last
    var cone = GradientRamp(0.5,0.5,3.5,4.5,first,last,shape=CONE)
    var sweep = GradientRamp(0.5,0.5,3.5,4.5,first,last,shape=SWEEP)
    assert cone.sample(0,0) == sweep.sample(0,0) == linear.sample(3,2)
    assert cone.sample(6,8) == sweep.sample(6,8) == first
    assert cone.sample(-3,-4) == last
    assert cone.sample(-4,3) == cone.sample(4,-3) == linear.sample(3,2)
    assert sweep.sample(-4,3) == linear.sample(4,2)
    assert sweep.sample(4,-3) == linear.sample(2,2)
    assert sweep.sample(-3,-4) == linear.sample(3,2)
    # The seam follows the handle. Points immediately across it can
    # differ by nearly the full color range.
    assert sweep.sample(30004,39997) == first
    assert sweep.sample(29996,40003) == last
    for shape in [-1,SWEEP+1]:
        var invalid = False
        try:
            _ = GradientRamp(1,2,3,4,first,last,shape=shape)
        except:
            invalid = True
        assert invalid
    var saw = GradientRamp(1.5,0.5,5.5,0.5,first,last,False,REPEAT)
    var mirror = GradientRamp(1.5,0.5,5.5,0.5,first,last,False,REFLECT)
    assert saw.sample(5,0) == first and mirror.sample(5,0) == last
    assert saw.sample(0,0) == linear.sample(4,2)
    assert mirror.sample(0,0) == linear.sample(2,2)
    assert saw.sample(6,0) == linear.sample(2,2)
    assert mirror.sample(6,0) == linear.sample(4,2)
    for spread in [-1,EXTEND,REFLECT+1]:
        var failed = False
        try:
            _ = GradientRamp(0,0,Float64(spread),0,first,last,False,spread)
        except:
            failed = True
        assert failed


def midpoints() raises:
    for bad in [-1,0,100,101]:
        var failed = False
        try:
            _ = GradientRamp(0,0,1,0,0,0xFFFFFFFF,shape=LINEAR,midpoint=bad)
        except:
            failed = True
        assert failed
    for mid in [1,25,50,75,99]:
        var ramp = GradientRamp(0.5,0,200.5,0,0,0xFFFFFFFF,shape=LINEAR,midpoint=mid)
        assert ramp.sample(0,0) == 0 and ramp.sample(200,0) == 0xFFFFFFFF
        assert ramp.sample(mid,0) == 0x40404040
        assert ramp.sample(2*mid,0) == 0x80808080
        assert ramp.sample(100+mid,0) == 0xBFBFBFBF
    for spread in [REPEAT,REFLECT]:
        var ramp = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,spread=spread,midpoint=25)
        assert ramp.sample(-75 if spread == REPEAT else -25,0) == 0x80808080
        assert ramp.sample(125 if spread == REPEAT else 175,0) == 0x80808080


def distant_repeats() raises:
    # Ten billion full periods before the first sample. Check the exact
    # midpoint and the representable positions either side of it.
    var far = Float64(-999999999999.5)
    for spread in [REPEAT,REFLECT]:
        for shape in [LINEAR,BILINEAR,SQUARE,RADIAL]:
            for mid in range(1,100):
                for shift in [-0.0001220703125,0.0,0.0001220703125]:
                    var start = far+shift
                    var ramp = GradientRamp(start,0.5,start+100,0.5,0,1,shape=shape,
                                            spread=spread,midpoint=mid,transition=STEP)
                    if mid > 1:
                        assert ramp.sample(mid-1,0) == 0
                    assert ramp.sample(mid,0) == UInt32(shift <= 0)
                    if mid < 99:
                        assert ramp.sample(mid+1,0) == 1
        # The radial distance and handle are proportional. Rounding
        # their square roots separately can move the start of a repeat.
        var seam = GradientRamp(far,-99999999999.5,far+100,-99999999989.5,0,1,
                                shape=RADIAL,spread=spread,transition=STEP)
        assert seam.sample(0,0) == 0
        var reverse = GradientRamp(999999999800.5,0.5,999999999900.5,0.5,0,1,shape=LINEAR,
                                   spread=spread,midpoint=99,transition=STEP)
        assert reverse.sample(98,0) == 0 and reverse.sample(99,0) == 1
        var vertical = GradientRamp(0.5,far,0.5,far+100,0,1,shape=LINEAR,
                                    spread=spread,midpoint=99,transition=STEP)
        assert vertical.sample(0,98) == 0 and vertical.sample(0,99) == 1
        var diagonal = GradientRamp(-599999999999.5,-799999999999.5,
                                    -599999999939.5,-799999999919.5,0,1,shape=LINEAR,
                                    spread=spread,midpoint=99,transition=STEP)
        assert diagonal.sample(32,99) == 0 and diagonal.sample(33,99) == 1
        # Here the dot products no longer fit in 53 bits. Reducing
        # them separately flips a seam and a midpoint respectively.
        var edge = GradientRamp(-900000008999.5,-900100009000.5,
                                -899999999999.5,-900099999999.5,0,1,
                                shape=LINEAR,spread=spread,transition=STEP)
        assert edge.sample(0,0) == UInt32(spread == REFLECT)
        var half = GradientRamp(-900000004499.5,-900100004500.0,
                                -899999995499.5,-900099995499.0,0,1,
                                shape=LINEAR,spread=spread,transition=STEP)
        assert half.sample(0,0) == 1
        var descending = GradientRamp(far+100,0.5,far,0.5,0,1,shape=LINEAR,
                                      spread=spread,midpoint=99,transition=STEP)
        assert descending.sample(1,0) == 1 and descending.sample(2,0) == 0


def transitions() raises:
    for bad in [-1,STEP+1]:
        var failed = False
        try:
            _ = GradientRamp(0,0,1,0,0,1,shape=LINEAR,transition=bad)
        except:
            failed = True
        assert failed
    # Even at the supported coordinate limits the step must distinguish
    # adjacent pixel centers straddling x=1.
    var wide = GradientRamp(-999999999997.0,0,999999999999.0,0,0,1,shape=LINEAR,transition=STEP)
    assert wide.sample(0,0) == 0 and wide.sample(1,0) == 1
    for spread in [REPEAT,REFLECT]:
        var step = GradientRamp(0.5,0,100.5,0,0,1,shape=LINEAR,midpoint=9,transition=STEP,spread=spread)
        for x in [-29991,9,30009]:
            assert step.sample(x-1,0) == 0 and step.sample(x,0) == 1
    # With the transition handle at 1/4, Curved is a square root.
    var curve = GradientRamp(0.5,0,160.5,0,0,0xFFFFFFFF,shape=LINEAR,midpoint=25,transition=CURVED)
    assert curve.sample(10,0) == 0x40404040
    assert curve.sample(40,0) == 0x80808080
    assert curve.sample(90,0) == 0xBFBFBFBF
    var sine = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,transition=SINE)
    assert sine.sample(25,0) == 0x25252525 and sine.sample(75,0) == 0xDADADADA
    var fast = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,transition=SPHERE_INCREASING)
    var slow = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,transition=SPHERE_DECREASING)
    assert fast.sample(40,0) == 0xCCCCCCCC and slow.sample(60,0) == 0x33333333
    for mode in range(STRAIGHT,STEP+1):
        for mid in [1,9,25,50,99]:
            var ramp = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,midpoint=mid,
                                    transition=mode,spread=REFLECT,linear_light=True)
            assert ramp.sample(0,0) == 0 and ramp.sample(100,0) == 0xFFFFFFFF
            if mode == STEP:
                assert ramp.sample(mid-1,0) == 0 and ramp.sample(mid,0) == 0xFFFFFFFF
            if mode == CURVED or mode == SINE:
                assert ramp.sample(mid,0) == 0xBCBCBC80
            for x in range(1,101):
                var prev = ramp.sample(x-1,0)
                var value = ramp.sample(x,0)
                assert (prev & 255) <= (value & 255) and (prev >> 24) <= (value >> 24)
                assert abs(Int(value & 255)-Int(ramp.sample(200-x,0) & 255)) <= 1


def light() raises:
    var gray = GradientRamp(0.5,0,100.5,0,0,0xFFFFFFFF,shape=LINEAR,linear_light=True)
    assert gray.sample(50,0) == 0xBCBCBC80
    var first = UInt32(0x05338000)
    var last = UInt32(0xFF7601F3)
    var ramp = GradientRamp(0.5,0,100.5,0,first,last,shape=LINEAR,midpoint=25,linear_light=True)
    var regular = GradientRamp(0.5,0,100.5,0,first,last,shape=LINEAR,midpoint=25)
    for i in range(101):
        var t = Float64(i)/50 if i <= 25 else Float64(i+50)/150
        var expected = regular.sample(i,0) & 255
        for n in range(1,4):
            var shift = UInt32(n*8)
            var a = linear_srgb(first >> shift)
            var b = linear_srgb(last >> shift)
            expected |= UInt32(srgb_byte(a*(1-t)+b*t)) << shift
        assert ramp.sample(i,0) == expected
    var fade = GradientRamp(0.5,0,100.5,0,first,first | 255,shape=LINEAR,linear_light=True)
    assert not fade._light
    assert fade.sample(50,0) == first | 128


def hue() raises:
    for bad in [-1,HSV_CW+1,HSV_CCW]:
        var failed = False
        try:
            _ = GradientRamp(0,0,1,0,0,1,shape=LINEAR,mix=bad,linear_light=bad == HSV_CCW)
        except:
            failed = True
        assert failed
    var red = UInt32(0xFF0000FF)
    var blue = UInt32(0x0000FFFF)
    var wheel = [red,0xFFFF00FF,0x00FF00FF,0x00FFFFFF,blue,0xFF00FFFF,red]
    for mix in [HSV_CCW,HSV_CW]:
        var rainbow = GradientRamp(0.5,0,6.5,0,red,red,shape=LINEAR,mix=mix,spread=REFLECT)
        for x in range(7):
            var color = wheel[x if mix == HSV_CCW else 6-x]
            assert rainbow.sample(x,0) == color and rainbow.sample(12-x,0) == color
        var ramp = GradientRamp(0.5,0,100.5,0,red,blue,shape=LINEAR,mix=mix,midpoint=25)
        assert ramp.sample(-1,0) == red and ramp.sample(101,0) == blue
        assert ramp.sample(25,0) == wheel[2 if mix == HSV_CCW else 5]
        var step = GradientRamp(0.5,0,100.5,0,red,blue,shape=LINEAR,mix=mix,transition=STEP)
        assert step.sample(49,0) == red and step.sample(50,0) == blue
        var grays = GradientRamp(0.5,0,2.5,0,0,0xFFFFFFFF,shape=LINEAR,mix=mix)
        assert grays.sample(1,0) == 0x80808080
        var arc = GradientRamp(0.5,0,2.5,0,0xFF004000,0xFF4000FF,shape=LINEAR,mix=mix)
        assert arc.sample(1,0) == UInt32(0xFF000080 if mix == HSV_CCW else 0x00FFFF80)
    # Gray starts at hue zero. Saturation, value and alpha all change.
    var tint = GradientRamp(0.5,0,2.5,0,0x80808000,blue,shape=LINEAR,mix=HSV_CW)
    assert tint.sample(1,0) == 0xC060C080
    var legacy = GradientRamp(0.5,0,2.5,0,red,blue,shape=LINEAR,mix=LINEAR_RGB)
    assert legacy.sample(1,0) == 0xBC00BCFF


def interior() raises:
    var red = UInt32(0xFF0000FF)
    var blue = UInt32(0x0000FF3F)
    var clear = UInt32(0x00000000)
    var stops: List[GradientStop] = [GradientStop(20,red),GradientStop(60,blue)]
    for invalid in [0,20,19,100]:
        var failed = False
        try:
            _ = GradientRamp(0,0,1,0,0,0,shape=LINEAR,
                             stops=[GradientStop(20,red),GradientStop(invalid,blue)])
        except:
            failed = True
        assert failed
    var many = List[GradientStop]()
    for i in range(MAX_INNER_STOPS):
        many.append(GradientStop(i+1,red+UInt32(i)))
    var full = GradientRamp(0.5,0,100.5,0,clear,clear,shape=LINEAR,stops=many)
    many.append(GradientStop(90,blue))
    for i in range(MAX_INNER_STOPS):
        assert full.sample(i+1,0) == many[i].rgba
    var refused = False
    try:
        _ = GradientRamp(0,0,1,0,0,0,shape=LINEAR,stops=many)
    except:
        refused = True
    assert refused
    for space in [ENCODED_RGB,LINEAR_RGB,HSV_CCW,HSV_CW]:
        for mode in range(STRAIGHT,STEP+1):
            var ramp = GradientRamp(0.5,0,100.5,0,clear,clear,shape=LINEAR,mix=space,
                                    stops=stops,transition=mode,midpoint=25,spread=REFLECT)
            var segment = GradientRamp(20.5,0,60.5,0,red,blue,shape=LINEAR,
                                       mix=space,transition=mode,midpoint=25)
            for x in [20,30,60]:
                var value = segment.sample(x,0)
                assert ramp.sample(x,0) == value and ramp.sample(-x,0) == value
                assert ramp.sample(200-x,0) == value
    # Exact boundaries remain stops even for a one-percent interval
    # and a power curve with a near-vertical tangent.
    var narrow: List[GradientStop] = [GradientStop(28,red),GradientStop(29,blue)]
    var curve = GradientRamp(0.5,0,100.5,0,0,0,shape=LINEAR,stops=narrow,
                             transition=CURVED,midpoint=1,spread=REPEAT)
    assert curve.sample(1028,0) == red and curve.sample(-971,0) == blue
    var step = GradientRamp(0.5,0,10000.5,0,0,0,shape=LINEAR,stops=narrow,
                            transition=STEP,midpoint=37,spread=REPEAT)
    for base in [-1000000,0,1000000]:
        assert step.sample(base+2836,0) == red and step.sample(base+2837,0) == blue
    var gray = GradientRamp(0.5,0,100.5,0,clear,clear,shape=RADIAL,
                            stops=[GradientStop(50,0xFFFFFFFF)],mix=LINEAR_RGB)
    assert gray.sample(25,0) == 0xBCBCBC80
    # Neither transparent tail contributes. The visible interior must
    # still be scheduled and fit a small region budget on a huge layer.
    var plane = PixelPlane(MAX_SIDE,1,4*TILE_BYTES)
    plane.begin()
    var ramp = GradientRamp(524288.5,0,524352.5,0,clear,clear,shape=LINEAR,
                            stops=[GradientStop(50,red)])
    var job = PixelGradient(plane,ramp)
    assert job.advance(plane,128) and plane.pending_count() == 1
    assert plane.sample(524320,0) == red and plane.sample(524288,0) == clear
    assert plane.commit() and plane.undo() and plane.sample(524320,0) == clear
    assert plane.redo() and plane.sample(524320,0) == red


def compare(locked: Bool, shape: Int, spread: Int, midpoint: Int = 50, linear_light: Bool = False,
            transition: Int = STRAIGHT, mix: Int = ENCODED_RGB,
            u: Float64 = 62.5, v: Float64 = 73.5,
            stops: List[GradientStop] = List[GradientStop]()) raises:
    var a = PixelPlane(133,71,16*TILE_BYTES)
    var b = PixelPlane(133,71,16*TILE_BYTES)
    a.begin()
    b.begin()
    for y in range(a.height):
        for x in range(a.width):
            var old = UInt32(0x80664400) | UInt32((x*y)%256)
            a.put(x,y,old)
            b.put(x,y,old)
    assert a.commit() and b.commit()
    var mask = PixelMarquee(2.75,7.25,128.5,69.5,True,False,11)
    var cut = PixelMarquee(55.75,62.5,82,79,False,False)
    mask = mask.combined(cut,SUBTRACT)
    mask.inverted = shape == RADIAL or shape == SQUARE
    a.begin(alpha_locked=locked,selection=mask)
    b.begin(alpha_locked=locked,selection=mask)
    var ramp = GradientRamp(17.25,37,u,v,0xCC3344D9,0x1768FF00,
                            shape=shape,spread=spread,midpoint=midpoint,linear_light=linear_light,
                            transition=transition,mix=mix,stops=stops)
    var job = PixelGradient(a,ramp)
    while not job.advance(a,1):
        pass
    for y in range(a.height):
        for x in range(a.width):
            b.paint(x,y,ramp.sample(x,y))
            assert a.sample(x,y) == b.sample(x,y)
            assert a.sample(x,y,False) == b.sample(x,y,False)
    assert a.commit() and a.undo()
    assert a.sample(64,63) == b.sample(64,63,False)
    assert a.redo() and a.sample(64,63) == b.sample(64,63)


def sparse() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    var end = MAX_SIDE-1
    var last = Float64(end)+0.5
    var data = PixelChannel(MAX_SIDE,MAX_SIDE,False)
    data.add(MAX_SIDE-64,end,UInt64(1)<<63)
    var mask = PixelMarquee.from_channel(data^,0,0)
    var first = PixelMarquee(0,0,1,1,False,False)
    var ramp = GradientRamp(0.5,0.5,last,last,0x112233FF,0x556677FF)
    plane.begin(selection=mask.combined(first,ADD))
    var job = PixelGradient(plane,ramp)
    assert job.advance(plane,128)
    assert plane.pending_count() == 2
    assert plane.sample(0,0) == ramp.first and plane.sample(end,end) == ramp.last
    assert not plane.sample(end,end-1) and not plane.sample(0,1)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    job = PixelGradient(plane,GradientRamp(0,0,1,1,0xAABBCCFF,0xAABBCCFF))
    assert job.advance(plane,2) and plane.pending_count() == 2
    assert plane.sample(0,0) == 0xAABBCCFF and not plane.sample(end,end-1)
    plane.cancel()
    assert plane.sample(0,0) == ramp.first
    plane.begin()
    job = PixelGradient(plane,GradientRamp(last,last,last-5,last,0x0000FFFF,0x0000FF00,True))
    assert job.advance(plane,64) and plane.pending_count() == 1
    assert plane.sample(end,end) == 0x0000FFFF and plane.sample(end-5,end) == 0
    plane.cancel()
    plane.begin()
    job = PixelGradient(plane,GradientRamp(last,last,last-3,last-5,0xAA5544FF,0,shape=SQUARE))
    assert job.advance(plane,64) and plane.pending_count() == 1
    assert plane.sample(end,end) == 0xAA5544FF and plane.sample(end-5,end) == 0
    plane.cancel()
    # Both ends of the first tile are clear. Only a narrow stripe is painted.
    var strip = PixelPlane(MAX_SIDE,3,TILE_BYTES)
    strip.begin()
    job = PixelGradient(strip,GradientRamp(32.5,0,31.5,0,0x118844FF,0,shape=BILINEAR))
    assert job.advance(strip,64) and strip.pending_count() == 1
    for x in range(64):
        assert strip.sample(x,2) == UInt32(0x118844FF if x == 32 else 0)
    strip.cancel()
    plane.begin(TILE_BYTES)
    job = PixelGradient(plane,ramp)
    var failed = False
    try:
        _ = job.advance(plane,64)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.can_undo()
    assert plane.sample(0,0) == ramp.first and plane.sample(end,end) == ramp.last
    assert plane.payload_bytes() == 2*TILE_BYTES


def main() raises:
    handles()
    sampling()
    midpoints()
    distant_repeats()
    transitions()
    interior()
    hue()
    light()
    for locked in [False,True]:
        for shape in [LINEAR,RADIAL,BILINEAR,SQUARE,CONE,SWEEP]:
            for spread in [EXTEND,REPEAT,REFLECT]:
                compare(locked,shape,spread)
                compare(locked,shape,spread,23)
                compare(locked,shape,spread,37,False,SINE,HSV_CCW if locked else HSV_CW)
                compare(locked,shape,spread,76,True)
        # Exercise lazy row/column reuse on partial tiles. The compound
        # mask exposes different columns on different rows. Axis-aligned
        # handles on the other four shapes must still sample both axes.
        var stops: List[GradientStop] = [GradientStop(33,0x00BB2200),GradientStop(75,0xEFCC00FF)]
        for shape in [LINEAR,BILINEAR,RADIAL,SQUARE,CONE,SWEEP]:
            compare(locked,shape,REFLECT,21,False,SINE,HSV_CCW,-12,37,stops)
            compare(locked,shape,REPEAT,66,False,STEP,LINEAR_RGB,17.25,3,stops)
        for mode in range(CURVED,STEP+1):
            compare(locked,RADIAL,REPEAT,31,True,mode)
            compare(locked,LINEAR,EXTEND,75,False,mode)
    sparse()
    print("Gradient stops, repeats, locks, compound feather, sparse culling, rollback and undo passed")
