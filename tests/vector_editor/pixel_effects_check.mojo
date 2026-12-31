"""Check every channel value against sequential edits, including hidden RGB."""
from moxi.pixel_adjustment import (BRIGHTNESS, CONTRAST, NEGATIVE, EXPOSURE, TEMPERATURE,
                                    MAX_EXPOSURE, BLACK_LIMIT, CLEAR, PixelAdjustment)
from std.sys import size_of
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_effects import (LayerEffects, LEVELS, CURVES, EFFECT_BYTES, CONTROL_BYTES,
                                _ToneControls, _Stored, _Compiled, _Stage, STAGE_BYTES, MAP_BYTES,
                                HUE, SATURATION, GRAYSCALE, THRESHOLD)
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
            var op = PixelAdjustment(plane,effect.kind,effect.amount,levels=effect.levels(),
                                     curves=effect.curves(),black=effect.black,temperature=effect.temperature)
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
    # The maximum stack and its fused table still fit the legacy allowance.
    assert MAX_EFFECTS*size_of[_Stored]()+size_of[_Compiled]()+768+32 <= EFFECT_BYTES
    assert size_of[_ToneControls]()+32 <= CONTROL_BYTES
    var levels = PixelLevels()
    levels.red = LevelRange(14,233,112,230,48)
    levels.rgb = LevelRange(6,246,76,2,255)
    var curves = PixelCurves()
    assert curves.green.add(127,200) == 1
    assert curves.rgb.add(129,90) == 1
    curves.rgb.smooth = False
    stack.replace(0,PixelEffect(levels))
    stack.replace(3,PixelEffect(curves))
    stack.replace(6,PixelEffect(curves,enabled=False))
    var frozen = LayerEffects(stack)
    assert frozen.has_tones() and frozen.payload_bytes() == EFFECT_BYTES+3*CONTROL_BYTES
    assert frozen.recipe() == stack and frozen == LayerEffects(stack)
    check_stack(frozen.recipe())
    stack.move(3,0)
    assert frozen != LayerEffects(stack)
    check_stack(stack)
    levels.red.gamma = 0
    assert not PixelEffect(levels).valid() and frozen.recipe().get(0).levels().red.gamma == 112
    assert not PixelEffect(LEVELS,0).valid() and not PixelEffect(CURVES,0).valid()
    var invalid = PixelEffect(curves)
    invalid.kind = TEMPERATURE
    assert not invalid.valid()
    assert size_of[_Stage]() <= STAGE_BYTES
    for bad in [PixelEffect(HUE,181),PixelEffect(HUE,-181),PixelEffect(SATURATION,101),
                PixelEffect(SATURATION,-101),PixelEffect(THRESHOLD,-1),PixelEffect(THRESHOLD,256),
                PixelEffect(GRAYSCALE,101),PixelEffect(GRAYSCALE,-1),PixelEffect(HUE,0,1)]:
        assert not bad.valid()
    var mixed = PixelEffects()
    mixed.append(PixelEffect(HUE,0))
    mixed.append(PixelEffect(SATURATION,0))
    mixed.append(PixelEffect(GRAYSCALE,0))
    mixed.append(PixelEffect(THRESHOLD,0,enabled=False))
    assert not EffectTable(mixed).active() and LayerEffects(mixed).payload_bytes() == EFFECT_BYTES
    mixed.replace(3,PixelEffect(THRESHOLD,0))
    assert EffectTable(mixed).apply(0x00000001) == 0xFFFFFF01
    assert LayerEffects(mixed).payload_bytes() == EFFECT_BYTES+STAGE_BYTES
    check_stack(mixed)
    mixed.replace(0,PixelEffect(HUE,-137))
    mixed.replace(1,PixelEffect(SATURATION,63))
    mixed.replace(2,PixelEffect(GRAYSCALE,37))
    mixed.replace(3,PixelEffect(THRESHOLD,118))
    check_stack(mixed)
    mixed.append(PixelEffect(EXPOSURE,35,5))
    mixed.append(PixelEffect(curves))
    mixed.append(PixelEffect(BRIGHTNESS,-19))
    mixed.append(PixelEffect(NEGATIVE,77))
    var charge = EFFECT_BYTES+4*STAGE_BYTES+CONTROL_BYTES
    assert LayerEffects(mixed).payload_bytes() == charge
    check_stack(mixed)
    # Five independent runs would require nine slots. Four fit in eight.
    for i in range(4):
        mixed.move(i+4,2*i)
    assert LayerEffects(mixed).payload_bytes() == charge+3*MAP_BYTES
    check_stack(mixed)
    mixed.move(7,0)
    check_stack(mixed)
    mixed.replace(4,PixelEffect(SATURATION,100,enabled=False))
    check_stack(mixed)
    var all_color = PixelEffects()
    for i in range(MAX_EFFECTS):
        all_color.append(PixelEffect(HUE,i+1))
    assert LayerEffects(all_color).payload_bytes() == EFFECT_BYTES+MAX_EFFECTS*STAGE_BYTES
    check_stack(all_color)
    var invalid_data = List[UInt8](length=7,fill=17)
    var failed = False
    try:
        EffectTable(all_color).project_rgba(invalid_data)
    except:
        failed = True
    assert failed and invalid_data == List[UInt8](length=7,fill=17)
    print("Passed editable layer effects, ordered table fusion and RGBA projection")
