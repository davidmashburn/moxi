"""Check direct, stacked and restored grayscale conversions at byte boundaries."""
from moxi.compositing import BlendMode
from moxi.pixel_adjustment import PixelAdjustment
from moxi.pixel_color import GRAYSCALE, THRESHOLD, GrayMode
from moxi.pixel_composite import PixelComposite
from moxi.pixel_effects import (PixelEffect, PixelEffects, LayerEffects, NEGATIVE,
                                EFFECT_BYTES, STAGE_BYTES, TRANSFER_BYTES)
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.effect_recipe import write_recipe, read_recipe, RECIPE_BYTES


def conversions() raises:
    var red = [54,127,128,85,255]
    var green = [182,220,128,85,255]
    var blue = [18,76,128,85,255]
    var ochre = [177,186,121,139,234]
    var partial = [0xD5B14640,0xD8B44940,0xC09C3140,0xC7A33840,0xEAC65B40]
    var plane = PixelPlane(2,1,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0xEAB10740)
    plane.put(1,0,0xEAB10700)
    assert plane.commit()
    for i in range(GrayMode.COUNT):
        var method = GrayMode(i)
        assert method.sample(0xFF0000FF) == red[i]
        assert method.sample(0x00FF00FF) == green[i]
        assert method.sample(0x0000FFFF) == blue[i]
        assert method.sample(0xEAB10740) == ochre[i]
        var stack = PixelEffects()
        stack.append(PixelEffect(GRAYSCALE,37,gray_mode=method))
        var frozen = LayerEffects(stack)
        assert frozen.recipe() == stack
        assert frozen.needs_variable_recipe() == (i != 0)
        assert frozen.payload_bytes() == EFFECT_BYTES+STAGE_BYTES+(TRANSFER_BYTES if i == 1 else 0)
        assert Int(frozen.apply(0xEAB10740)) == partial[i]
        assert frozen.apply(0xEAB10700) == 0xEAB10700
        for n in range(256):
            var neutral = UInt32(n)*0x01010100 | 1
            assert frozen.apply(neutral) == neutral
        plane.begin(alpha_locked=True)
        var edit = PixelAdjustment(plane,GRAYSCALE,37,gray_mode=method)
        assert edit.advance(plane,1)
        assert Int(plane.sample(0,0)) == partial[i] and plane.sample(1,0) == 0xEAB10700
        assert plane.commit() and plane.undo()
        var data = List[UInt8]()
        write_recipe(data,frozen,i == 0)
        if i == 0:
            assert len(data) == RECIPE_BYTES and data[1] == 2
            assert data[2] == 13 and data[3] == 4 and data[4] == 100 and data[5] == 0
        else:
            assert len(data) == 6 and data[1] == 30
            assert data[2] == 37 and data[3] == 0 and Int(data[4]) == i and data[5] == 0
        assert read_recipe(data,0,i == 0) == frozen


def recipes() raises:
    var combined = PixelEffects()
    combined.append(PixelEffect(NEGATIVE,100))
    combined.append(PixelEffect(GRAYSCALE,100,gray_mode=GrayMode.LUMINANCE,
                                mode=BlendMode.MULTIPLY,opacity=61))
    combined.append(PixelEffect(GRAYSCALE,72,gray_mode=GrayMode.AVERAGE,enabled=False))
    var data = List[UInt8]()
    write_recipe(data,LayerEffects(combined))
    var restored = read_recipe(data,0)
    assert restored.recipe() == combined
    var blend = PixelComposite(BlendMode.MULTIPLY,61)
    assert restored.apply(0x154EF840) == blend.filter_rgb(0xEAB10740,0xBABABA40)
    var shared = PixelEffects()
    shared.append(PixelEffect(GRAYSCALE,10,gray_mode=GrayMode.LUMINANCE,enabled=False))
    assert LayerEffects(shared).payload_bytes() == EFFECT_BYTES
    for n in range(1,4):
        shared.append(PixelEffect(GRAYSCALE,10,gray_mode=GrayMode.LUMINANCE))
        assert LayerEffects(shared).payload_bytes() == EFFECT_BYTES+n*STAGE_BYTES+TRANSFER_BYTES
    var plane = PixelPlane(1,1,TILE_BYTES)
    for i in [-1,GrayMode.COUNT,65535]:
        assert not PixelEffect(GRAYSCALE,50,gray_mode=GrayMode(i)).valid()
        var refused = False
        try:
            _ = PixelAdjustment(plane,GRAYSCALE,50,gray_mode=GrayMode(i))
        except:
            refused = True
        assert refused
    assert not PixelEffect(THRESHOLD,50,gray_mode=GrayMode.VALUE).valid()
    for i in range(5):
        var bad: List[UInt8] = [1,30,100,0,1,0]
        if i == 0:
            bad[4] = 0
        elif i == 1:
            bad[4] = 5
        elif i == 2:
            bad[5] = 1
        elif i == 3:
            bad[2] = 101
        else:
            while len(bad) < RECIPE_BYTES:
                bad.append(0)
        var refused = False
        try:
            _ = read_recipe(bad,0,i == 4)
        except:
            refused = True
        assert refused


def main() raises:
    conversions()
    recipes()
    print("Grayscale conversions, alpha, blending, shared light table and legacy recipes passed")
