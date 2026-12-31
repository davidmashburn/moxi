"""Exposure in linear light, exercised through the sparse tile transaction."""
from moxi.srgb import linear_srgb, srgb_byte
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_adjustment import PixelAdjustment, EXPOSURE, BRIGHTNESS, STOP


def ramp(mut plane: PixelPlane, stops: Int, black: Int, first: Int, second: Int) raises:
    # Weighted moments of a 0…255 ramp, independently generated with 60-digit
    # decimal sRGB transfer, exposure and nearest-integer output quantization.
    plane.begin(alpha_locked=True)
    var edit = PixelAdjustment(plane,EXPOSURE,stops,black=black)
    var batches = 1
    while not edit.advance(plane,1):
        batches += 1
    assert batches == (4 if stops or black else 1)
    var a = 0
    var b = 0
    var last = 0
    for i in range(256):
        var pixel = plane.sample(i,0)
        var output = Int(pixel >> 24)
        assert output >= last and Int(pixel & 255) == i%255+1
        assert pixel >> 8 == UInt32(output*0x010101)
        assert Int(plane.sample(i,0,False) >> 24) == i
        if stops == -STOP and not black and i <= 10:
            # Both values are on the linear toe. Odd inputs are exact ties.
            assert output == (i+1)//2
        last = output
        var weighted = (i+1)*output
        a += weighted
        b += weighted*weighted
    assert a == first and b == second
    assert plane.sample(0,1) == 0x20408000
    if not stops and not black:
        assert not plane.pending_count()
    plane.cancel()


def main() raises:
    var plane = PixelPlane(256,2,8*TILE_BYTES)
    plane.begin()
    for i in range(256):
        assert srgb_byte(linear_srgb(UInt32(i))) == i
        plane.put(i,0,UInt32(i*0x01010100+i%255+1))
    plane.put(0,1,0x20408000)
    assert plane.commit()
    ramp(plane,0,0,5592320,219896733184)
    ramp(plane,100,0,6898590,308317704410)
    ramp(plane,-100,0,4075273,117920431009)
    ramp(plane,34,12,6045750,257448748130)
    ramp(plane,-275,-35,2392065,39856846467)
    ramp(plane,1000,100,7344255,349714268775)
    ramp(plane,-1000,-100,60171,30307291)
    ramp(plane,0,100,4948036,202685571430)
    ramp(plane,0,-100,6028043,234234339567)
    for value in [-101,101,1]:
        var rejected = False
        try:
            _ = PixelAdjustment(plane,BRIGHTNESS if value == 1 else EXPOSURE,0,black=value)
        except:
            rejected = True
        assert rejected

    var big = PixelPlane(MAX_SIDE,MAX_SIDE,3*TILE_BYTES)
    big.begin()
    big.put(0,0,0x2040807F)
    big.put(MAX_SIDE-1,MAX_SIDE-1,0x2040807F)
    assert big.commit()
    big.begin()
    var halted = PixelAdjustment(big,EXPOSURE,STOP)
    assert not halted.advance(big,1) and big.pending_count() == 1
    var refused = False
    try:
        _ = halted.advance(big,1)
    except:
        refused = True
    assert refused and not big.pending_count()
    big.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var half = PixelAdjustment(big,EXPOSURE,STOP)
    assert half.advance(big,2) and big.pending_count() == 1
    assert big.sample(0,0) == 0x284D987F
    assert big.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x2040807F
    assert big.commit() and big.undo() and big.sample(0,0) == 0x2040807F
    assert big.redo() and big.sample(0,0) == 0x284D987F
    print("Exposure passed 9 full ramps, partial coverage, alpha lock, sparse rollback and undo")
