"""A captured texture freezes coverage, never the destination ink color."""
from moxi_vector.pixel_symmetry import PixelSymmetry
from moxi_vector.symmetry import Mirror
from moxi import pixel_texture as tx
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_brush import PixelBrush


def sample() raises -> PixelPattern:
    var source = PixelPlane(128,128,8*TILE_BYTES)
    source.begin()
    source.put(63,63,0x000000FF)
    source.put(64,63,0xFFFFFFFF)
    source.put(65,63,0xABCDEF00)
    source.put(63,64,0x80808080)
    source.put(64,64,0xFF0000FF)
    source.put(65,64,0x00000020)
    assert source.commit()
    var stamp = PixelPattern(source,PixelMarquee(63,63,66,65,False,False))
    source.begin()
    source.put(63,63,0xFFFFFFFF)
    assert source.commit()
    return stamp


def mirrored_ramp(texture: tx.PixelTexture) raises:
    # Compare the reflected sweep against separately drawn, subdivided
    # ramps. Each side reads texture at its own destination coordinates.
    var plane = PixelPlane(260,40,32*TILE_BYTES)
    var other = PixelPlane(260,40,32*TILE_BYTES)
    var brush = PixelBrush.start(32,0x123456FF,hardness=60,texture=texture)
    var tips = PixelSymmetry(brush,Mirror.X,130,20)
    plane.begin()
    other.begin()
    tips.draw(plane,8.5,19.5,0.25)
    tips.draw(plane,104.5,19.5,1,end=True)
    for flipped in [False,True]:
        var split = brush
        for i in range(17):
            var x = 8.5+Float64(i)*6
            split.draw(other,260-x if flipped else x,19.5,0.25+3*Float64(i)/64)
    for y in range(plane.height):
        for x in range(plane.width):
            assert plane.sample(x,y) == other.sample(x,y)
    assert plane.commit() and plane.undo() and not plane.tile_count() and plane.redo()
    other.cancel()


def main() raises:
    var stamp = sample()
    var ink = tx.PixelTexture(tx.DARKNESS,pattern=stamp)
    var alpha = tx.PixelTexture(tx.ALPHA,pattern=stamp)
    mirrored_ramp(ink)
    mirrored_ramp(alpha)
    assert ink.valid() and alpha.valid()
    assert not tx.PixelTexture(tx.ALPHA).valid()
    assert not tx.PixelTexture(tx.DARKNESS).valid()
    assert not tx.PixelTexture(tx.DARKNESS+1,pattern=stamp).valid()
    assert ink.apply(0,0,255) == 255 and ink.apply(1,0,255) == 0
    assert ink.apply(2,0,255) == 0 and ink.apply(0,1,255) == 64
    assert ink.apply(1,1,255) == 201 and ink.apply(2,1,255) == 32
    assert alpha.apply(1,0,255) == 255 and alpha.apply(2,0,255) == 0
    assert alpha.apply(0,1,255) == 128 and alpha.apply(2,1,128) == 16
    assert ink.apply(MAX_SIDE-1,MAX_SIDE-1,255) == 64
    var scaled = tx.PixelTexture(tx.DARKNESS,50,3,stamp)
    assert scaled.apply(7,7,255) == 255 and scaled.apply(8,7,255) == 128
    assert scaled.apply(24,7,255) == 255
    assert scaled.apply(0,8,255) == 160
    scaled.depth = 0
    assert scaled.apply(9,0,243) == 243

    # Full-strength pencil on both sides of the seam and the partial tile.
    var plane = PixelPlane(131,4,16*TILE_BYTES)
    var brush = PixelBrush.start(16,0x235679FF,pencil=True,texture=ink)
    ink.pattern = PixelPattern()
    plane.begin()
    brush.draw(plane,0,2)
    brush.draw(plane,131,2)
    brush.draw(plane,0,2)
    assert plane.commit()
    var weights: List[Int] = [255,0,0,64,201,32]
    for y in range(4):
        for x in range(131):
            var a = weights[(y%2)*3+x%3]
            var expected = UInt32(0x23567900)|UInt32(a) if a else UInt32(0)
            assert plane.sample(x,y) == expected
    plane.begin()
    var eraser = PixelBrush.start(16,0,True,pencil=True,texture=alpha)
    eraser.draw(plane,64,2)
    assert plane.sample(63,0) == 0x23567900
    assert plane.sample(63,1) == 0x23567920
    plane.cancel()
    assert plane.sample(63,0) == 0x235679FF
    assert plane.sample(63,1) == 0x23567940
    print("Passed frozen texture alpha, darkness, scale, depth, repeated coverage, seams and eraser cancellation")
