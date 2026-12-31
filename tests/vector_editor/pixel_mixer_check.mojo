"""Direct reference math, table boundaries and sparse channel-mixer history."""
from std.math import abs
from moxi.pixel_mixer import MixRow, PixelMixer, MixerTable
from moxi.pixel_adjustment import PixelAdjustment, MIXER, BRIGHTNESS, EXPOSURE, STOP
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_mask import LayerMask
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.srgb import LinearSRGB, linear_srgb, srgb_byte


def direct(row: MixRow, preserve: Bool, source: UInt32) -> UInt32:
    var scale = abs(row.red+row.green+row.blue)
    var red = linear_srgb(source >> 24)*Float64(row.red)
    var green = linear_srgb(source >> 16)*Float64(row.green)
    var blue = linear_srgb(source >> 8)*Float64(row.blue)
    return UInt32(srgb_byte((red+green+blue)/Float64(scale if preserve and scale else 100)))


def check(spec: PixelMixer) raises:
    var table = MixerTable(spec)
    for x in range(256):
        for y in range(256):
            var old = UInt32(x*0x1000000+y*65536+((73*x+131*y)%256)*256+127)
            var r = direct(spec.red,spec.preserve,old)
            var g = direct(spec.green,spec.preserve,old)
            var b = direct(spec.blue,spec.preserve,old)
            assert table.apply(old) == (r << 24 | g << 16 | b << 8 | 127)


def main() raises:
    var light = LinearSRGB()
    for i in range(256):
        assert light.encode(light.decode(i)) == i
    for i in range(100001):
        var linear = Float64(i)/100000
        assert light.encode(linear) == srgb_byte(linear)
    assert light.encode(-0.0001) == 0 and light.encode(1.005) == 255
    # The toe of the sRGB curve is linear. Even exact decimal ties like
    # 70% of byte 5 must round up to 4 after the weighted sum.
    for gain in range(101):
        var toe = PixelMixer()
        toe.red = MixRow(gain,100-gain,0)
        var table = MixerTable(toe)
        for a in range(11):
            for b in range(11):
                var expected = (a*gain+b*(100-gain)+50)//100
                assert Int(table.apply(UInt32(a*0x1000000+b*65536+255)) >> 24) == expected
    var spec = PixelMixer()
    spec.red = MixRow(200,-165,44)
    spec.green = MixRow(100,0,-100)
    spec.blue = MixRow(-40,9,8)
    check(spec)
    spec.preserve = True
    check(spec)
    spec = PixelMixer()
    spec.preserve = True
    spec.red.red = 36
    assert spec.identity()
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,6*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x2040807F)
    plane.put(1,0,0x20408000)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0x804020FF)
    assert plane.commit()
    var channel = PixelChannel(MAX_SIDE,MAX_SIDE,False)
    channel.add(0,0,1)
    var mask = LayerMask(ChannelRef(channel^))
    plane.install_mask(mask)
    plane.begin(alpha_locked=True)
    var identity = PixelAdjustment(plane,MIXER,0,mixer=spec)
    assert identity.advance(plane,1) and not plane.pending_count()
    plane.cancel()
    spec = PixelMixer()
    spec.red = MixRow(0,0,100)
    spec.blue = MixRow(100,0,0)
    plane.begin(alpha_locked=True)
    var swap_rb = PixelAdjustment(plane,MIXER,0,mixer=spec)
    assert not swap_rb.advance(plane,1)
    assert swap_rb.advance(plane,1) and plane.pending_count() == 2
    assert plane.sample(0,0) == 0x8040207F and plane.sample(1,0) == 0x20408000
    assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x204080FF
    assert plane.mask == mask
    plane.cancel()
    assert plane.sample(0,0) == 0x2040807F
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var partial = PixelAdjustment(plane,MIXER,0,mixer=spec)
    assert partial.advance(plane,2) and plane.pending_count() == 1
    assert plane.sample(0,0) == 0x5040507F
    assert plane.commit() and plane.undo() and plane.sample(0,0) == 0x2040807F
    assert plane.redo() and plane.sample(0,0) == 0x5040507F
    assert plane.mask == mask
    plane.begin()
    var exposure = PixelAdjustment(plane,EXPOSURE,STOP)
    assert exposure.advance(plane,2) and plane.mask == mask
    plane.cancel()
    for gain in [0,-201,201]:
        var kind = MIXER if gain else BRIGHTNESS
        spec.red.red = gain
        var refused = False
        try:
            _ = PixelAdjustment(plane,kind,0,mixer=spec)
        except:
            refused = True
        assert refused
    print("Channel Mixer passed 131072 colors, transfer, sparse masked preview, partial coverage and undo")
