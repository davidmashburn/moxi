"""Check sampled colors against integer area overlaps at eighth-pixel resolution."""
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_stamp import SampledTip, StampFrame
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def reference(pattern: PixelPattern, left: Int, top: Int, w: Int, h: Int) -> UInt32:
    var a = 0
    var r = 0
    var g = 0
    var b = 0
    for y in range(2):
        var dy = max(0,min(top+h,8*y+8)-max(top,8*y))
        for x in range(3):
            var dx = max(0,min(left+w,8*x+8)-max(left,8*x))
            var px = pattern.sample(x,y)
            var mass = dx*dy*Int(px & 255)
            a += mass
            r += mass*Int(px >> 24)
            g += mass*Int((px >> 16) & 255)
            b += mass*Int((px >> 8) & 255)
    var alpha = UInt32((a+w*h//2)//(w*h))
    if not alpha:
        return 0
    return (UInt32((r+a//2)//a)<<24 | UInt32((g+a//2)//a)<<16
            | UInt32((b+a//2)//a)<<8 | alpha)


def main() raises:
    var plane = PixelPlane(256,256,40*TILE_BYTES)
    plane.begin()
    plane.put(63,63,0xFF0000FF)
    plane.put(64,63,0x00FF0000)
    plane.put(65,63,0x0000FF80)
    plane.put(63,64,0x3030E001)
    plane.put(64,64,0xE0AA9007)
    plane.put(65,64,0x30DD3099)
    assert plane.commit()
    var pattern = PixelPattern(plane,PixelMarquee(63,63,66,65,False,False))
    var mono = SampledTip(pattern,False)
    var tip = SampledTip(pattern,False,colored=True)
    assert tip.colored() and not mono.colored()
    assert not SampledTip(pattern,True,colored=True).colored()
    assert not SampledTip(PixelPattern(),False,colored=True).colored()
    assert mono.rgba(0,0,1,1) == 0 and tip.rgba(0,0,2,1) == 0xFF000080
    assert tip.rgba(1,1,1,1) == 0 and tip.rgba(-1,-1,0,0) == 0
    for left in range(-8,30):
        for top in range(-8,20):
            for w in [1,3,8,13,24,33]:
                var h = w//2+1
                var x = Float64(left)/8
                var y = Float64(top)/8
                var right = Float64(left+w)/8
                var bottom = Float64(top+h)/8
                var expected = reference(pattern,left,top,w,h)
                var actual = tip.rgba(x,y,right,bottom)
                assert actual == expected, (left,top,w,actual,expected)
                assert actual & 255 == UInt32(mono.weight(x,y,right,bottom))
    var turn = StampFrame(tip,PixelNib(0,1),1.5,False)
    var flip = StampFrame(tip,PixelNib(0,1),1.5,True)
    assert turn.rgba(0.5,-1) == 0xFF0000FF and flip.rgba(0.5,-1) == 0x3030E001
    assert turn.rgba(0.5,1) == 0x0000FF80
    var rotated = StampFrame(tip,PixelNib(0.6,0.8),1.5,False)
    # Rotating local (-1,-0.5) places the red cell at (-0.2,-1.1).
    assert rotated.rgba(-0.2,-1.1) == 0xFF0000FF
    assert rotated.rgba(0,0) == reference(pattern,8,4,8,8)
    assert tip.rgba(-1e308,-1e308,1e308,1e308) == 0
    var shrink = StampFrame(tip,PixelNib(),0.5,False)
    assert shrink.rgba(0,0) == reference(pattern,0,0,24,16)
    plane.begin()
    for row in range(256):
        for col in range(256):
            plane.put(col,row,0xFFFFFFFF)
    assert plane.commit()
    var white = PixelPattern(plane,PixelMarquee(0,0,256,256,False,False))
    var full = SampledTip(white,False,colored=True)
    assert full.rgba(0,0,256,256) == 0xFFFFFFFF
    assert full.rgba(255.5,255.5,256.5,256.5) == 0xFFFFFF40
    assert tip.rgba(0,0,1,1) == 0xFF0000FF
    print("Passed sampled RGB, hidden colors, fractional edges, rotation, shrink and maximum integral")
