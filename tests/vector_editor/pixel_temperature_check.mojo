"""Temperature correction across the supported white-point range."""
from moxi.pixel_adjustment import PixelAdjustment, TEMPERATURE, EXPOSURE
from moxi.pixel_temperature import PixelTemperature, MIN_K, MAX_K
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES


def main() raises:
    for k in range(MIN_K,MAX_K+1,50):
        var table = List[Int]()
        PixelTemperature(k,k).append_curves(table)
        assert len(table) == 768
        for i in range(768):
            assert table[i] == i%256
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x2040807F)
    plane.put(1,0,0x20408000)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0x808080FF)
    assert plane.commit()
    for i in range(5):
        var spec = PixelTemperature(6500,3200)
        var expected = UInt32(0x1844D87F)
        var gray = UInt32(0x6688D8FF)
        if i == 1:
            spec = PixelTemperature(3200,6500)
            expected = 0x2A3C4A7F
            gray = 0x9F794AFF
        elif i == 2:
            spec = PixelTemperature(MIN_K,MAX_K)
            expected = 0x3B33097F
            gray = 0xD46909FF
        elif i == 3:
            spec = PixelTemperature(MAX_K,MIN_K)
            expected = 0x0F4FFF7F
            gray = 0x4B9CFFFF
        elif i == 4:
            spec = PixelTemperature(5000,6500)
            expected = 0x233F6F7F
            gray = 0x897F6FFF
        plane.begin(alpha_locked=True)
        var edit = PixelAdjustment(plane,TEMPERATURE,0,temperature=spec)
        assert not edit.advance(plane,1)
        assert edit.advance(plane,1)
        assert plane.sample(0,0) == expected and plane.sample(1,0) == 0x20408000
        assert plane.sample(MAX_SIDE-1,MAX_SIDE-1) == gray
        assert not edit.histogram.ready
        plane.cancel()
        assert plane.sample(0,0) == 0x2040807F
    plane.begin()
    var same = PixelAdjustment(plane,TEMPERATURE,0,temperature=PixelTemperature(3200,3200))
    assert same.advance(plane,0) and not plane.pending_count()
    plane.cancel()
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var partial = PixelAdjustment(plane,TEMPERATURE,0,temperature=PixelTemperature(6500,3200))
    assert partial.advance(plane,2) and plane.pending_count() == 1
    assert plane.sample(0,0) == 0x1C42AC7F
    assert plane.commit() and plane.undo() and plane.sample(0,0) == 0x2040807F
    assert plane.redo() and plane.sample(0,0) == 0x1C42AC7F
    for k in [MIN_K-1,MAX_K+1,3200]:
        for original in [False,True]:
            var spec = PixelTemperature(k,6500) if original else PixelTemperature(6500,k)
            var refused = False
            try:
                _ = PixelAdjustment(plane,EXPOSURE if k == 3200 else TEMPERATURE,0,temperature=spec)
            except:
                refused = True
            assert refused
    print("Kelvin correction passed 201 identity ramps, known swatches, sparse history and invalid inputs")
