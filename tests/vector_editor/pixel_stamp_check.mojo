"""Compare filtered brush tips with explicit pixel overlaps."""
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_stamp import SampledTip, StampFrame
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def sample() raises -> PixelPattern:
    var plane = PixelPlane(128,128,8*TILE_BYTES)
    plane.begin()
    plane.put(63,63,0x000000FF)
    plane.put(64,63,0xFFFFFFFF)
    plane.put(63,64,0x80808080)
    plane.put(64,64,0xFF0000FF)
    plane.put(65,64,0x00000020)
    assert plane.commit()
    return PixelPattern(plane,PixelMarquee(63,63,66,65,False,False))


def compare(tip: SampledTip, weights: List[Int]) raises:
    for i in range(-8,32):
        for j in range(-8,24):
            var x = Float64(i)/8
            var y = Float64(j)/8
            for width in [0.25,0.875,1.0,2.5,4.0]:
                var height = width*0.75
                var total = Float64(0)
                for row in range(2):
                    for col in range(3):
                        var u = Float64(col)
                        var v = Float64(row)
                        var w = max(0.0,min(x+width,u+1)-max(x,u))
                        var h = max(0.0,min(y+height,v+1)-max(y,v))
                        total += w*h*Float64(weights[row*3+col])
                var reference = Int(total/(width*height)+0.5)
                assert Int(tip.weight(x,y,x+width,y+height)) == reference


def main() raises:
    var empty = SampledTip(PixelPattern(),False)
    assert not empty.active() and empty.weight(0,0,1,1) == 0
    var pattern = sample()
    var tip = SampledTip(pattern,False)
    var dark = SampledTip(pattern,True)
    assert not tip.darkness() and dark.darkness()
    compare(tip,[255,255,0,128,255,32])
    compare(dark,[255,0,0,64,201,32])
    assert tip.weight(0,0,0,0) == 0 and tip.weight(0,0,3,2) == 154
    var turn = StampFrame(tip,PixelNib(0,1),1.5,False)
    var reflected = StampFrame(tip,PixelNib(0,1),1.5,True)
    assert turn.coverage(0.5,-1) == 255 and reflected.coverage(0.5,-1) == 128
    assert turn.coverage(-0.5,1) == 32 and reflected.coverage(-0.5,1) == 0
    var big = StampFrame(tip,PixelNib(),6,False)
    assert big.coverage(-5,2) == 128 and big.coverage(6,1) == 16
    var small = StampFrame(tip,PixelNib(1,0,0.2),0.5,False)
    assert small.coverage(0,0) == 154 and small.coverage(0.5,0) == 48
    var plane = PixelPlane(256,256,40*TILE_BYTES)
    plane.begin()
    for y in range(256):
        for x in range(256):
            plane.put(x,y,0x000000FF)
    assert plane.commit()
    var solid = SampledTip(PixelPattern(plane,PixelMarquee(0,0,256,256,False,False)),True)
    assert StampFrame(solid,PixelNib(),0.5,False).coverage(0,0) == 255
    var corner = StampFrame(solid,PixelNib(0.6,0.8),128,False)
    assert corner.coverage(176.4,25.2) == 255 and corner.reach_x > 176.4
    assert corner.coverage(corner.reach_x,25.2) == 0
    print("Passed sampled brush coverage, fitted size, shrink, rotation, reflection and bounds")
