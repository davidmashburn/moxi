"""Posterize in the pixel editor, compiled layer stack and recovery records."""
from std.math import floor
from moxi.pixel_adjustment import PixelAdjustment, POSTERIZE, default_amount, minimum, maximum
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, NEGATIVE
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.effect_recipe import write_recipe, read_recipe, RECIPE_BYTES


def every_level() raises:
    assert minimum(POSTERIZE) == 2 and maximum(POSTERIZE) == 256
    assert default_amount(POSTERIZE) == 4
    for levels in range(2,257):
        var stack = PixelEffects()
        stack.append(PixelEffect(POSTERIZE,levels))
        var frozen = LayerEffects(stack)
        var last = -1
        var count = 0
        for i in range(256):
            # Compare the compiled table with a direct calculation in real values.
            var step = Float64(255)/Float64(levels-1)
            var index = floor(Float64(i)/step+0.5)
            var expected = Int(floor(index*step+0.5+1e-10))
            if expected != last:
                count += 1
                last = expected
            var gray = UInt32(i)*0x01010100
            assert frozen.apply(gray | 17) == UInt32(expected)*0x01010100 | 17
            assert frozen.apply(gray) == gray
        assert count == levels
        assert frozen.active() == (levels != 256)


def pixels() raises:
    var plane = PixelPlane(66,1,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x407F8080)
    plane.put(64,0,0x807F4001)
    plane.put(65,0,0x807F4000)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    var full = PixelAdjustment(plane,POSTERIZE,2)
    assert not full.advance(plane,1) and not len(full.finished_lookup(plane))
    assert full.advance(plane,1)
    var lookup = full.finished_lookup(plane)
    assert len(lookup) == 256
    for i in range(256):
        assert Int(lookup[i]) == (0 if i < 128 else 255)
    assert plane.sample(0,0) == 0x0000FF80
    assert plane.sample(64,0) == 0xFF000001 and plane.sample(65,0) == 0x807F4000
    assert plane.commit() and plane.undo()
    plane.begin()
    var neutral = PixelAdjustment(plane,POSTERIZE,256)
    assert neutral.advance(plane,0) and not len(neutral.finished_lookup(plane))
    assert not plane.commit() and plane.can_redo()
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var half = PixelAdjustment(plane,POSTERIZE,2)
    assert half.advance(plane,2) and not len(half.finished_lookup(plane))
    assert plane.sample(0,0) == 0x203FC080 and plane.sample(64,0) == 0x807F4001
    assert plane.commit() and plane.undo() and plane.sample(0,0) == 0x407F8080


def recipes() raises:
    for bad in [PixelEffect(POSTERIZE,1),PixelEffect(POSTERIZE,257),PixelEffect(POSTERIZE,4,1)]:
        assert not bad.valid()
    var stack = PixelEffects()
    stack.append(PixelEffect(POSTERIZE,4))
    var frozen = LayerEffects(stack)
    var data = List[UInt8]()
    write_recipe(data,frozen)
    assert len(data) == 6 and read_recipe(data,0) == frozen
    assert frozen.needs_variable_recipe()
    var corrupt = data.copy()
    corrupt[2] -= 3
    var refused = False
    try:
        _ = read_recipe(corrupt,0)
    except:
        refused = True
    assert refused
    while len(data) < RECIPE_BYTES:
        data.append(0)
    refused = False
    try:
        _ = read_recipe(data,0,True)
    except:
        refused = True
    assert refused
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(POSTERIZE,2,opacity=50))
    stack.append(PixelEffect(POSTERIZE,256,enabled=False))
    var edited = LayerEffects(stack)
    assert edited.payload_bytes() == frozen.payload_bytes()
    data.clear()
    write_recipe(data,edited)
    assert read_recipe(data,0) == edited
    # 64,127,128 → 85,85,170 → 170,170,85 → halfway to 255,255,0.
    assert edited.apply(0x407F8080) == 0xD5D52B80


def main() raises:
    every_level()
    pixels()
    recipes()
    print("Passed all 65,280 Posterize mappings, sparse edits, selection, fusion and recipes")
