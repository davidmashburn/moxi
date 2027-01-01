"""Compare tile-row filtering to independent per-cell queries on the same data."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_nib import PixelNib
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_stamp import StampFrame
from moxi.pixel_texture import PixelTexture, ALPHA, DARKNESS
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def capture(w: Int, h: Int) raises -> PixelPattern:
    var plane = PixelPlane(w,h,40*TILE_BYTES)
    plane.begin()
    for y in range(h):
        for x in range(w):
            var a = UInt32((x*11+y*23+(x*y)%251)%256)
            plane.put(x,y,(UInt32((x*7)%256)<<24) | (UInt32((y*17)%256)<<8) | a)
    plane.install_initial()
    return PixelPattern(plane,PixelMarquee(0,0,Float64(w),Float64(h),False,False))


def compare(pattern: PixelPattern, kind: Int) raises:
    var plane = PixelPlane(133,67,24*TILE_BYTES)
    var texture = PixelTexture(kind,pattern=pattern)
    texture.set_stamp(True)
    for diameter in [1.0,3.5,11.0,63.0,94.5,151.0,256.0]:
        for i in range(4):
            var cx = [0.125,63.5,88.1,132.75][i]
            var cy = [32.75,1.625,33.3,66.75][i]
            for j in range(10):
                var nib = [PixelNib(),PixelNib(0,1,0.2),PixelNib(-1,0,0.63),PixelNib(0,-1),
                           PixelNib(0.6,0.8,0.81),PixelNib(-0.8,0.6,0.2),
                           PixelNib(-0.6,-0.8),PixelNib(0.6,-0.8),
                           PixelNib(1e-6,1),PixelNib(-1,-1e-7)][j]
                var flipped = (j+i)%2 == 0
                var strength = 193 if i%2 else 255
                var frame = StampFrame(texture.tip,nib,diameter/2,flipped)
                var brush = PixelBrush.start(diameter,0x123456FF,texture=texture)
                var work = 0
                plane.begin()
                _ = brush.dab(plane,cx,cy,1,nib,work,strength=UInt8(strength),flipped=flipped)
                for row in range(plane.height):
                    for col in range(plane.width):
                        var alpha = frame.coverage(Float64(col)+0.5-cx,Float64(row)+0.5-cy)
                        var expected = (Int(alpha)*strength+127)//255
                        assert Int(plane.sample(col,row) & 255) == expected, (
                            diameter,i,j,col,row,expected)
                plane.cancel()


def thin_diagonal() raises:
    var texture = PixelTexture(ALPHA,pattern=capture(256,1))
    texture.set_stamp(True)
    var frame = StampFrame(texture.tip,PixelNib(0.6,0.8),128,False)
    var count = 0
    for row in range(256):
        var first,end = frame._span(128,Float64(row)-127.5,0,256)
        count += max(0,end-first)
    # Its bounding rectangle contains over 31k cells, most of them empty.
    assert 256 <= count < 6*256, count


def main() raises:
    thin_diagonal()
    compare(capture(256,256),ALPHA)
    compare(capture(113,41),DARKNESS)
    compare(capture(1,256),ALPHA)
    compare(capture(256,1),DARKNESS)
    print("Passed stamp scanlines against scalar cells across seams, clipping, quarter turns and reflection")
