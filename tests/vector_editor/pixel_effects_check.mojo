"""Check every channel value against sequential edits, including hidden RGB."""
from moxi.pixel_adjustment import (BRIGHTNESS, CONTRAST, NEGATIVE, EXPOSURE, TEMPERATURE,
                                    MAX_EXPOSURE, BLACK_LIMIT, CLEAR, PixelAdjustment)
from moxi.pixel_temperature import PixelTemperature
from moxi.pixel_effects import MAX_EFFECTS, PixelEffects, PixelEffect, EffectTable
from moxi.pixel_tiles import PixelPlane, TILE_BYTES


def swatch(i: Int) -> UInt32:
    return UInt32((i << 24) | ((255-i) << 16) | (((77*i)%256) << 8) | (1+i%255))


def check_stack(stack: PixelEffects) raises:
    var plane = PixelPlane(257,1,80*TILE_BYTES)
    plane.begin()
    for i in range(256):
        plane.put(i,0,swatch(i))
    plane.put(256,0,0xFEDCBA00)
    assert plane.commit()
    for i in range(len(stack)):
        var effect = stack.get(i)
        if effect.enabled:
            plane.begin()
            var op = PixelAdjustment(plane,effect.kind,effect.amount,black=effect.black,temperature=effect.temperature)
            assert op.advance(plane,5)
            _ = plane.commit()
    var table = EffectTable(stack)
    var data = List[UInt8]()
    for i in range(257):
        var color = swatch(i) if i < 256 else UInt32(0xFEDCBA00)
        assert table.apply(color) == plane.sample(i,0)
        assert table.apply(color) & 255 == color & 255
        for c in range(4):
            data.append(UInt8((color >> UInt32(24-8*c)) & 255))
    table.project_rgba(data)
    for i in range(257):
        var pixel = UInt32(0)
        for c in range(4):
            pixel = (pixel << 8) | UInt32(data[4*i+c])
        assert pixel == plane.sample(i,0)


def main() raises:
    var stack = PixelEffects()
    assert not EffectTable(stack).active()
    stack.append(PixelEffect(NEGATIVE,100))
    assert EffectTable(stack).apply(0xFF00803F) == 0x00FF7F3F
    stack.append(PixelEffect(NEGATIVE,100))
    assert not EffectTable(stack).active()
    stack.replace(1,PixelEffect(BRIGHTNESS,50))
    assert EffectTable(stack).apply(0xFF00803F) == 0x80FFBF3F
    var before = stack.copy()
    stack.move(1,0)
    assert stack != before and before.get(1).amount == 50
    assert EffectTable(stack).apply(0xFF00803F) == 0x007F3F3F
    stack.move(0,1)
    assert stack == before
    stack.remove(0)
    assert len(stack) == 1 and stack.get(0).kind == BRIGHTNESS
    stack.replace(0,PixelEffect(BRIGHTNESS,80,enabled=False))
    assert not EffectTable(stack).active()
    stack.append(PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(6500,3200)))
    assert EffectTable(stack).apply(0x2040807F) == 0x1844D87F
    stack.append(PixelEffect(CONTRAST,-20))
    stack.append(PixelEffect(BRIGHTNESS,-15))
    stack.append(PixelEffect(EXPOSURE,125,-20))
    stack.append(PixelEffect(NEGATIVE,62))
    stack.append(PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(3800,7200)))
    stack.append(PixelEffect(EXPOSURE,-42,8))
    assert len(stack) == MAX_EFFECTS
    check_stack(stack)
    stack.move(0,len(stack)-1)
    stack.move(5,1)
    check_stack(stack)
    var saved = stack.copy()
    for i in range(5):
        var rejected = False
        try:
            if i == 0:
                stack.append(PixelEffect(BRIGHTNESS,100))
            elif i == 1:
                stack.remove(-1)
            elif i == 2:
                stack.move(0,MAX_EFFECTS)
            elif i == 3:
                stack.replace(MAX_EFFECTS,PixelEffect(EXPOSURE,0))
            else:
                stack.replace(0,PixelEffect(CLEAR,10))
        except:
            rejected = True
        assert rejected and stack == saved
    for spec in [PixelEffect(NEGATIVE,-1),PixelEffect(BRIGHTNESS,-101),PixelEffect(CONTRAST,101),
                 PixelEffect(BRIGHTNESS,1,1),PixelEffect(EXPOSURE,MAX_EXPOSURE+1),
                 PixelEffect(EXPOSURE,1,BLACK_LIMIT+1),PixelEffect(EXPOSURE,0,0,PixelTemperature(5000,6400)),
                 PixelEffect(TEMPERATURE,1),PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(0,5000))]:
        assert not spec.valid()
    print("Passed editable layer effects, ordered table fusion and RGBA projection")
