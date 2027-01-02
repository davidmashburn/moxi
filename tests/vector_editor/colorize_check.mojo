"""Colorize lightness endpoints, frozen recipes, blending and alpha."""
from moxi.compositing import BlendMode
from moxi.pixel_colorize import PixelColorize
from moxi.pixel_adjustment import PixelAdjustment, default_amount
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi.pixel_composite import PixelComposite
from moxi.pixel_effects import (PixelEffect, PixelEffects, LayerEffects, COLORIZE, NEGATIVE,
                                EFFECT_BYTES, STAGE_BYTES, SOURCE_MAP_BYTES)
from moxi_vector.effect_recipe import write_recipe, read_recipe, RECIPE_BYTES


def ramp() raises:
    for i in range(256):
        var gray = UInt32(i)*0x01010100
        assert PixelColorize(214,0).rgb(i) == gray
        assert PixelColorize(0,100).rgb(i) == PixelColorize(360,100).rgb(i)
        assert PixelColorize(29,87,-100).rgb(i) == 0
        assert PixelColorize(29,87,100).rgb(i) == 0xFFFFFF00
        var hi = UInt32(min(255,2*i))
        var lo = UInt32(max(0,2*i-255))
        assert PixelColorize(0,100).rgb(i) == (hi << 24) | (lo*0x010100)
        assert PixelColorize(120,100).rgb(i) == (hi << 16) | (lo*0x01000100)
        assert PixelColorize(240,100).rgb(i) == (hi << 8) | (lo*0x01010000)
    assert PixelColorize().rgb(128) == 0x41C0C000
    assert PixelColorize(30,100,-50).rgb(128) == 0x80400000
    assert PixelColorize(210,100,50).rgb(127) == 0x7FBFFF00


def recipes() raises:
    for bad in [PixelColorize(-1),PixelColorize(361),PixelColorize(0,-1),
                PixelColorize(180,101),PixelColorize(0,0,-101),PixelColorize(360,100,101)]:
        assert not PixelEffect(COLORIZE,0,colorize=bad).valid()
    assert not PixelEffect(COLORIZE,1).valid() and not PixelEffect(COLORIZE,0,1).valid()
    assert not PixelEffect(NEGATIVE,100,colorize=PixelColorize(0)).valid()
    var stack = PixelEffects()
    stack.append(PixelEffect(COLORIZE,0,colorize=PixelColorize(360,100,100)))
    var frozen = LayerEffects(stack)
    assert frozen.needs_variable_recipe() and frozen.recipe() == stack
    assert frozen.payload_bytes() == EFFECT_BYTES+STAGE_BYTES+SOURCE_MAP_BYTES
    var data = List[UInt8]()
    write_recipe(data,frozen)
    assert len(data) == 6 and data[1] == 18 and data[2] == 104 and data[3] == 1
    assert data[4] == 100 and data[5] == 200 and read_recipe(data,0) == frozen
    for i in range(2,6):
        var corrupt = data.copy()
        corrupt[i] += 1
        var refused = False
        try:
            _ = read_recipe(corrupt,0)
        except:
            refused = True
        assert refused
    while len(data) < RECIPE_BYTES:
        data.append(0)
    var refused = False
    try:
        _ = read_recipe(data,0,True)
    except:
        refused = True
    assert refused


def blends() raises:
    var preset = PixelColorize(0,100)
    for code in range(BlendMode.COUNT):
        var mode = BlendMode(code)
        var stack = PixelEffects()
        stack.append(PixelEffect(NEGATIVE,100))
        stack.append(PixelEffect(COLORIZE,0,mode=mode,opacity=63,colorize=preset))
        stack.append(PixelEffect(NEGATIVE,100))
        stack.append(PixelEffect(COLORIZE,0,enabled=False,colorize=PixelColorize(0,0,-100)))
        var frozen = LayerEffects(stack)
        var data = List[UInt8]()
        write_recipe(data,frozen)
        assert read_recipe(data,0).recipe() == stack
        assert frozen.apply(0x382ABC00) == 0x382ABC00
        var blend = PixelComposite(mode,63)
        # Pure red becomes cyan (luma 201) before tint and final inversion.
        var mixed = blend.filter_rgb(0x00FFFF11,0xFF939311)
        assert frozen.apply(0xFF000011) == (mixed ^ 0xFFFFFF00)


def edits() raises:
    var plane = PixelPlane(66,1,12*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x20408080)
    plane.put(64,0,0xFF000001)
    plane.put(65,0,0x20408000)
    assert plane.commit()
    assert not default_amount(COLORIZE)
    var spec = PixelColorize(0,100)
    plane.begin(alpha_locked=True)
    var op = PixelAdjustment(plane,COLORIZE,0,colorize=spec)
    assert not op.advance(plane,1) and op.advance(plane,1)
    # Luma 62 and 54, including a nearly transparent pixel.
    assert plane.sample(0,0) == 0x7C000080 and plane.sample(64,0) == 0x6C000001
    assert plane.sample(65,0) == 0x20408000
    assert not len(op.finished_lookup(plane))
    assert plane.commit() and plane.undo()
    plane.begin(selection=PixelMarquee(0,0,0.5,1,False,False))
    var half = PixelAdjustment(plane,COLORIZE,0,colorize=spec)
    assert half.advance(plane,2)
    assert plane.sample(0,0) == 0x4E204080 and plane.sample(64,0) == 0xFF000001
    assert plane.commit() and plane.undo() and plane.sample(0,0) == 0x20408080
    for kind in [NEGATIVE,COLORIZE]:
        var refused = False
        try:
            var invalid = PixelAdjustment(plane,kind,0,colorize=PixelColorize(360 if kind == NEGATIVE else 361))
        except:
            refused = True
        assert refused


def main() raises:
    ramp()
    recipes()
    blends()
    edits()
    print("Passed Colorize ramps, memory charges, recipe validation and ordered blends")
