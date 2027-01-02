"""Whole-layer effect statistics ignore masks and later edits, honoring source alpha."""
from moxi.pixel_effects import PixelEffect, PixelEffects, NEGATIVE
from moxi.pixel_levels import PixelLevels, RED, BLUE
from moxi.pixel_mixer import MixRow, PixelMixer
from moxi.pixel_tiles import MAX_SIDE
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi_vector.studio import Studio
from moxi_vector.effect_input import EffectInput


def main() raises:
    var book = Studio()
    book.add_pixel_layer(MAX_SIDE,MAX_SIDE)
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(NEGATIVE,100,enabled=False))
    stack.append(PixelEffect(PixelLevels()))
    stack.append(PixelEffect(NEGATIVE,100))
    var empty = EffectInput(book,stack,2)
    assert empty.histogram.ready and not empty.histogram.weight(RED,0)
    book.begin_pixels(1)
    book.planes[0].put(1,2,0x204080FF)
    book.planes[0].put(5,2,0xFFAABB00)
    book.planes[0].put(MAX_SIDE-1,MAX_SIDE-1,0xE0204080)
    assert book.commit_pixels()
    var mask = PixelChannel(MAX_SIDE,MAX_SIDE,False)

    book.set_mask(1,LayerMask(ChannelRef(mask^)))
    var raw = EffectInput(book,stack,0)
    assert not raw.advance(book,1)
    assert raw.advance(book,1)
    assert raw.histogram.weight(RED,32) == 255*255
    assert raw.histogram.weight(RED,224) == 128*255
    assert raw.histogram.weight(RED,255) == 0
    var read = EffectInput(book,stack,2)
    assert read.sample(book,1,2) == 0xDFBF7FFF
    assert read.sample(book,-1,2) == 0
    assert read.sample(book,5,2) == 0
    assert read.sample(book,MAX_SIDE-1,MAX_SIDE-1) == 0x1FDFBF80
    assert not read.advance(book,1)
    var spec = PixelLevels()
    assert not read.histogram.ready and not read.histogram.balance(spec)
    assert read.advance(book,1)
    assert read.histogram.weight(RED,223) == 255*255
    assert read.histogram.weight(RED,31) == 128*255
    assert read.histogram.weight(BLUE,127) == 255*255
    assert read.histogram.balance(spec)
    assert spec.red.black == 31 and spec.red.white == 223
    assert spec.blue.black == 127 and spec.blue.white == 191
    var before = EffectInput(book,stack,0)
    assert before.advance(book,2)
    assert before.histogram.weight(RED,32) == 255*255
    var spec_mix = PixelMixer()
    spec_mix.red = MixRow(0,0,100)
    stack.replace(1,PixelEffect(spec_mix))
    var remixed = EffectInput(book,stack,2)
    assert remixed.sample(book,1,2) == 0x7FBF7FFF
    assert remixed.advance(book,2)
    assert remixed.histogram.weight(RED,127) == 255*255
    assert remixed.histogram.weight(RED,191) == 128*255
    var stale = EffectInput(book,stack,2)
    assert not stale.advance(book,1)
    book.undo()
    var refused = False
    try:
        _ = stale.advance(book,1)
    except:
        refused = True
    assert refused and not stale.histogram.ready
    refused = False
    try:
        _ = stale.sample(book,1,2)
    except:
        refused = True
    assert refused
    print("Passed sparse layer statistics, alpha, mask independence, effect order and stale work")
