"""Measure complete brush impressions on a sparse layer, excluding commit."""
from std.time import perf_counter_ns
from moxi import pixel_texture as tx
from moxi.pixel_brush import PixelBrush
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def source() raises -> PixelPattern:
    var plane = PixelPlane(256,256,40*TILE_BYTES)
    plane.begin()
    for y in range(256):
        for x in range(256):
            var a = (x*23+y*11+(x*y)%251)%256
            plane.put(x,y,0x12345600 | UInt32(a))
    plane.install_initial()
    return PixelPattern(plane,PixelMarquee(0,0,256,256,False,False))


def main() raises:
    var texture = tx.PixelTexture(tx.ALPHA,pattern=source())
    texture.set_stamp(True)
    var plane = PixelPlane(512,512,160*TILE_BYTES)
    print("diameter angle trial duration_ns checksum")
    for trial in range(17):
        for diameter in [16,64,128,256]:
            for variant in range(3):
                var angle = (variant+trial)%3
                var nib = PixelNib() if angle == 0 else PixelNib(0,1) if angle == 1 else PixelNib(0.6,0.8)
                var brush = PixelBrush.start(Float64(diameter),0x18315BFF,texture=texture)
                var work = 0
                var x = 256+Float64(trial%4)/4
                var y = 256+Float64((trial//4)%4)/4
                plane.begin()
                var before = perf_counter_ns()
                _ = brush.dab(plane,x,y,1,nib,work)
                var elapsed = Int(perf_counter_ns()-before)
                var check = UInt64(0)
                for row in range(72,441):
                    for col in range(72,441):
                        check += UInt64(plane.sample(col,row) & 255)*UInt64(1+col+512*row)
                assert check > 0
                if trial:
                    print(diameter,angle,trial,elapsed,check)
                plane.cancel()
