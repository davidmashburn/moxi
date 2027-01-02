"""Check every channel value against sequential edits, including hidden RGB."""
from moxi.compositing import BlendMode
from moxi.pixel_composite import PixelComposite
from moxi.pixel_adjustment import (BRIGHTNESS, CONTRAST, NEGATIVE, EXPOSURE, TEMPERATURE,
                                    MAX_EXPOSURE, BLACK_LIMIT, CLEAR, PixelAdjustment)
from std.sys import size_of
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_effects import (LayerEffects, LEVELS, CURVES, EFFECT_BYTES, CONTROL_BYTES,
                                _ToneControls, _Stored, _Compiled, _Stage, STAGE_BYTES, MAP_BYTES, SOURCE_MAP_BYTES, _ChannelMap,
                                HUE, SATURATION, GRAYSCALE, THRESHOLD, MIXER,
                                MIXER_CONTROL_BYTES, TRANSFER_BYTES, _MixerControls)
from moxi.pixel_mixer import MixRow, PixelMixer
from moxi.srgb import LinearSRGB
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
                                     curves=effect.curves(),black=effect.black,mixer=effect.mixer(),
                                     temperature=effect.temperature)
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


def check_opacity(stack: PixelEffects) raises:
    # Blend each full-strength operation independently, rounding before
    # the next one. This also checks where channel maps meet RGB stages.
    var original = stack.copy()
    var colors = List[UInt32]()
    var data = List[UInt8]()
    for i in range(257):
        var color = swatch(i) if i < 256 else UInt32(0xE10F3700)
        colors.append(color)
        for c in range(4):
            data.append(UInt8((color >> UInt32(24-8*c)) & 255))
    for i in range(len(stack)):
        var item = stack.get(i)
        var one = PixelEffects()
        one.append(item)
        var table = EffectTable(one)
        var percent = 1+(37*i+49)%99
        item.opacity = percent
        original.replace(i,item)
        for j in range(len(colors)):
            var before = colors[j]
            var after = table.apply(before)
            var result = before & 255
            for c in range(3):
                var shift = UInt32(24-8*c)
                var low = Int((before >> shift) & 255)
                var high = Int((after >> shift) & 255)
                result |= UInt32((low*(100-percent)+high*percent+50)//100) << shift
            colors[j] = result
    var compiled = LayerEffects(original)
    assert compiled != LayerEffects(stack) and compiled.recipe() == original
    assert compiled.needs_variable_recipe()
    compiled.project_rgba(data)
    for j in range(len(colors)):
        var before = swatch(j) if j < 256 else UInt32(0xE10F3700)
        assert compiled.apply(before) == colors[j]
        for c in range(4):
            assert data[4*j+c] == UInt8((colors[j] >> UInt32(24-8*c)) & 255)


def check_modes() raises:
    assert not PixelEffect(NEGATIVE,100,mode=BlendMode(-1)).valid()
    assert not PixelEffect(NEGATIVE,100,mode=BlendMode(BlendMode.COUNT)).valid()
    assert size_of[_ChannelMap]()+32+MAP_BYTES <= SOURCE_MAP_BYTES
    for code in range(BlendMode.COUNT):
        var mode = BlendMode(code)
        # Compile a channel curve both on its own and between RGB stages.
        var stack = PixelEffects()
        stack.append(PixelEffect(NEGATIVE,87,mode=mode,opacity=31))
        var compiled = LayerEffects(stack)
        if code <= BlendMode.EXCLUSION.value:
            assert compiled.payload_bytes() == EFFECT_BYTES
        else:
            assert compiled.payload_bytes() == EFFECT_BYTES+STAGE_BYTES+SOURCE_MAP_BYTES
        var levels = PixelLevels()
        levels.green = LevelRange(2,222,173,242,90)
        stack.append(PixelEffect(levels,mode=mode))
        stack.append(PixelEffect(HUE,19,mode=mode,opacity=65))
        stack.append(PixelEffect(PixelMixer(),mode=mode))
        stack.append(PixelEffect(SATURATION,0,mode=mode))
        stack.append(PixelEffect(BRIGHTNESS,12,mode=mode,enabled=False))
        stack.append(PixelEffect(THRESHOLD,87,mode=mode,opacity=0))
        stack.append(PixelEffect(CONTRAST,32,mode=mode))
        var fused = LayerEffects(stack)
        assert fused.recipe() == stack
        var data = List[UInt8]()
        var colors = List[UInt32]()
        for i in range(257):
            var input = swatch(i) if i < 256 else UInt32(0xACFEBB00)
            colors.append(input)
            for c in range(4):
                data.append(UInt8((input >> UInt32(24-8*c)) & 255))
        # Run each ordinary full-strength operation alone. Use the
        # independent layer compositor on opaque colors between steps.
        for i in range(len(stack)):
            var item = stack.get(i)
            if not item.enabled:
                continue
            var blend = PixelComposite(item.mode,item.opacity)
            item.mode = BlendMode.NORMAL
            item.opacity = 100
            var one = PixelEffects()
            one.append(item)
            var step = LayerEffects(one)
            for j in range(256):
                var before = colors[j]
                var after = step.apply(before)
                colors[j] = (blend.over(before | 255,after | 255) & 0xFFFFFF00) | (before & 255)
                if not i:
                    assert compiled.apply(before) == colors[j]
        fused.project_rgba(data)
        for j in range(len(colors)):
            var original = swatch(j) if j < 256 else UInt32(0xACFEBB00)
            assert fused.apply(original) == colors[j]
            for c in range(4):
                assert data[4*j+c] == UInt8((colors[j] >> UInt32(24-8*c)) & 255)


def check_reuse() raises:
    var source = PixelEffects()
    var curves = PixelCurves()
    assert curves.red.add(100,170) == 1
    var mixer = PixelMixer()
    mixer.red = MixRow(0,-100,200)
    source.append(PixelEffect(curves,enabled=False,opacity=17,mode=BlendMode.HUE))
    source.append(PixelEffect(NEGATIVE,80,opacity=50,mode=BlendMode.SCREEN))
    source.append(PixelEffect(mixer,mode=BlendMode.COLOR))
    var copied = source.single(0)
    var duplicated = source.inserting(1,copied)
    assert len(duplicated) == 4 and duplicated.get(0) == duplicated.get(1)
    assert duplicated.get(2) == source.get(1) and duplicated.get(3) == source.get(2)
    var full = duplicated.inserting(2,duplicated)
    assert len(full) == MAX_EFFECTS and LayerEffects(full).recipe() == full
    for i in range(len(duplicated)):
        assert full.get(i+2) == duplicated.get(i)
    assert PixelEffects().inserting(0,full) == full
    assert full.inserting(len(full),PixelEffects()) == full
    source.remove(0)
    duplicated.replace(0,PixelEffect(BRIGHTNESS,10))
    assert copied.get(0) == full.get(0) and copied.get(0) == duplicated.get(1)
    var frozen = full.copy()
    for i in range(4):
        var failed = False
        try:
            if i == 0:
                _ = full.inserting(MAX_EFFECTS,copied)
            elif i == 1:
                _ = copied.inserting(-1,source)
            elif i == 2:
                _ = copied.inserting(2,source)
            else:
                _ = copied.single(1)
        except:
            failed = True
        assert failed and full == frozen and len(copied) == 1


def check_projection() raises:
    # Compare screen batches and all tail lengths to single-pixel application.
    var recipe = PixelEffects()
    var bytes = List[UInt8]()
    for i in range(1027):
        bytes.append(UInt8((i*23)%256))
        bytes.append(UInt8((i*97+123)%256))
        bytes.append(UInt8(i%256))
        bytes.append(UInt8(0 if (i//4 >> (i%4)) & 1 else 1+i%255))
    for entry in [PixelEffect(NEGATIVE,100),PixelEffect(NEGATIVE,100),
                  PixelEffect(NEGATIVE,100),PixelEffect(NEGATIVE,1),
                  PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(6500,3200)),
                  PixelEffect(GRAYSCALE,40)]:
        recipe.append(entry)
        var layer = LayerEffects(recipe)
        var table = EffectTable(recipe)
        assert table._invert == (len(recipe) == 1 or len(recipe) == 3)
        for count in [0,1,2,3,4,1024,1025,1026,1027]:
            var data = bytes.copy()
            data.resize(count*4,fill=0)
            layer.project_rgba(data)
            for i in range(0,len(data),4):
                var pixel = UInt32(0)
                for c in range(4):
                    pixel = (pixel << 8) | UInt32(bytes[i+c])
                var expected = layer.apply(pixel)
                for c in range(4):
                    assert data[i+c] == UInt8((expected >> UInt32(24-8*c)) & 255)
        var broken = bytes.copy()
        _ = broken.pop()
        var failed = False
        try:
            layer.project_rgba(broken)
        except:
            failed = True
        assert failed
        broken.append(bytes[len(bytes)-1])
        assert broken == bytes


def main() raises:
    check_projection()
    check_reuse()
    check_modes()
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
    check_opacity(stack)
    assert not PixelEffect(NEGATIVE,100,opacity=-1).valid()
    assert not PixelEffect(NEGATIVE,100,opacity=101).valid()
    var invisible = PixelEffects()
    invisible.append(PixelEffect(NEGATIVE,100,opacity=0))
    invisible.append(PixelEffect(THRESHOLD,127,opacity=0))
    assert not LayerEffects(invisible).active()
    assert LayerEffects(invisible).recipe() == invisible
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
    check_opacity(frozen.recipe())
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
    assert size_of[_MixerControls]()+32 <= MIXER_CONTROL_BYTES
    assert size_of[LinearSRGB]()+32+2*256*8+4096 <= TRANSFER_BYTES
    assert not PixelEffect(MIXER,0).valid()
    var spec = PixelMixer()
    var mixers = PixelEffects()
    mixers.append(PixelEffect(spec))
    spec.red = MixRow(0,-100,200)
    spec.blue = MixRow(95,50,-2)
    spec.preserve = True
    mixers.append(PixelEffect(spec,enabled=False))
    assert not EffectTable(mixers).active()
    assert LayerEffects(mixers).payload_bytes() == EFFECT_BYTES+2*MIXER_CONTROL_BYTES
    check_stack(mixers)
    for i in range(2,MAX_EFFECTS):
        spec.green = MixRow(i,100-i,0)
        mixers.append(PixelEffect(spec))
    var compiled = LayerEffects(mixers)
    assert compiled.has_tones() and compiled.recipe() == mixers
    assert compiled.payload_bytes() == (EFFECT_BYTES+MAX_EFFECTS*MIXER_CONTROL_BYTES
                                        +6*STAGE_BYTES+TRANSFER_BYTES)
    check_stack(mixers)
    check_opacity(mixed)
    check_opacity(mixers)
    mixed.replace(0,PixelEffect(spec))
    mixed.replace(3,PixelEffect(PixelMixer()))
    check_stack(mixed)
    mixed.move(0,4)
    check_stack(mixed)
    var malformed = PixelEffect(spec)
    malformed.kind = NEGATIVE
    assert not malformed.valid()
    print("Passed editable layer effects, ordered table fusion and RGBA projection")
