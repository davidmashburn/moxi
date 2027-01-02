"""Inclusive ranges and channel selection in edits and editable recipes."""
from moxi.compositing import BlendMode
from moxi.pixel_adjustment import PixelAdjustment
from moxi.pixel_color import THRESHOLD, GRAYSCALE
from moxi.pixel_composite import PixelComposite
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, NEGATIVE
from moxi.pixel_levels import RED, GREEN, BLUE
from moxi.pixel_threshold import ThresholdOptions, VALUE, ALPHA, CHANNEL_COUNT
from moxi.pixel_tiles import PixelPlane, TILE_BYTES
from moxi_vector.effect_recipe import write_recipe, read_recipe, RECIPE_BYTES


def channels() raises:
    var samples = [62,32,64,128,128,77]
    var plane = PixelPlane(3,1,4*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x2040804D)
    plane.put(1,0,0x99C01180)
    plane.put(2,0,0x20408000)
    assert plane.commit()
    for channel in range(CHANNEL_COUNT):
        var value = samples[channel]
        var options = ThresholdOptions(value,channel)
        assert options.sample(0x2040804D) == value
        assert options.apply(value,0x2040804D) == 0xFFFFFF4D
        assert ThresholdOptions(value-1,channel).apply(0,0x2040804D) == 0x0000004D
        assert ThresholdOptions(255,channel).apply(value+1,0x2040804D) == 0x0000004D
        var stack = PixelEffects()
        stack.append(PixelEffect(THRESHOLD,value,threshold=options))
        var frozen = LayerEffects(stack)
        assert frozen.recipe() == stack and frozen.needs_variable_recipe()
        var wire = List[UInt8]()
        write_recipe(wire,frozen)
        assert len(wire) == 6 and wire[1] == 31 and Int(wire[2]) == value
        assert wire[3] == 0 and Int(wire[4]) == value and Int(wire[5]) == channel
        assert read_recipe(wire,0) == frozen
        plane.begin(alpha_locked=True)
        var edit = PixelAdjustment(plane,THRESHOLD,value,threshold=options)
        assert edit.advance(plane,1)
        assert plane.sample(0,0) == 0xFFFFFF4D and plane.sample(1,0) == 0x00000080
        assert plane.sample(2,0) == 0x20408000
        assert plane.commit() and plane.undo()
        for x in range(3):
            var expected = frozen.apply(plane.sample(x,0))
            assert expected == UInt32(0xFFFFFF4D if x == 0 else 0x00000080 if x == 1 else 0x20408000)
    assert ThresholdOptions(0,RED).apply(0,0x00112001) == 0xFFFFFF01
    assert ThresholdOptions(255,VALUE).apply(255,0x0011FF01) == 0xFFFFFF01
    assert ThresholdOptions(255,ALPHA).apply(255,0x001120FF) == 0xFFFFFFFF


def recipes() raises:
    var stack = PixelEffects()
    stack.append(PixelEffect(THRESHOLD,128))
    var legacy = LayerEffects(stack)
    assert not legacy.needs_variable_recipe()
    var data = List[UInt8]()
    write_recipe(data,legacy,True)
    assert len(data) == RECIPE_BYTES and data[1] == 7
    assert data[2] == 104 and data[3] == 4 and data[4] == 100 and data[5] == 0
    assert read_recipe(data,0,True) == legacy
    for i in range(5):
        var bad: List[UInt8] = [1,31,100,0,120,1]
        if i == 0:
            bad[4] = 99
        elif i == 1:
            bad[5] = 6
        elif i == 2:
            bad[3] = 1
        elif i == 3:
            bad[4] = 255
            bad[5] = 0
        else:
            while len(bad) < RECIPE_BYTES:
                bad.append(0)
        var refused = False
        try:
            _ = read_recipe(bad,0,i == 4)
        except:
            refused = True
        assert refused
    var plane = PixelPlane(1,1,TILE_BYTES)
    for bad in [ThresholdOptions(-1),ThresholdOptions(256),ThresholdOptions(19),
                ThresholdOptions(255,-1),ThresholdOptions(255,CHANNEL_COUNT)]:
        assert not PixelEffect(THRESHOLD,20,threshold=bad).valid()
        var refused = False
        try:
            _ = PixelAdjustment(plane,THRESHOLD,20,threshold=bad)
        except:
            refused = True
        assert refused
    assert not PixelEffect(GRAYSCALE,100,threshold=ThresholdOptions(255,BLUE)).valid()
    var combined = PixelEffects()
    combined.append(PixelEffect(NEGATIVE,100))
    combined.append(PixelEffect(THRESHOLD,190,threshold=ThresholdOptions(191,GREEN),
                                mode=BlendMode.MULTIPLY,opacity=61))
    combined.append(PixelEffect(THRESHOLD,0,threshold=ThresholdOptions(20,ALPHA),enabled=False))
    var mixed = LayerEffects(combined)
    assert mixed.recipe() == combined
    var record = List[UInt8]()
    write_recipe(record,mixed)
    var restored = read_recipe(record,0)
    assert restored == mixed
    var blend = PixelComposite(BlendMode.MULTIPLY,61)
    assert restored.apply(0x2040804D) == blend.filter_rgb(0xDFBF7F4D,0xFFFFFF4D)
    assert restored.apply(0x2043804D) == blend.filter_rgb(0xDFBC7F4D,0x0000004D)


def main() raises:
    channels()
    recipes()
    print("Threshold channels, exact endpoints, alpha, stacked filters, invalid and legacy recipes passed")
