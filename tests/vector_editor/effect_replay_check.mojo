"""Layer effect journal replay, compact lengths and copy-budget boundaries."""
from moxi.compositing import BlendMode
from moxi.pixel_curves import PixelCurves
from moxi.pixel_levels import PixelLevels, LevelRange
from moxi.pixel_effects import (PixelEffects, PixelEffect, LayerEffects, MAX_EFFECTS,
                                NEGATIVE, BRIGHTNESS, EXPOSURE, TEMPERATURE, SATURATION, THRESHOLD)
from moxi.pixel_mixer import MixRow, PixelMixer
from moxi.pixel_temperature import PixelTemperature
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import TILE_BYTES
from moxi_vector.studio import Studio
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire


def refused(mut book: Studio, mut cold: Recovery, var data: List[UInt8]):
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var charge = book.pixel_bytes()
    var before = book.planes[0].effects
    var failed = False
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and not cold.pixel_reader
    assert book.revision == revision and book.cursor == cursor and book.can_redo() == redo
    assert book.pixel_bytes() == charge and book.planes[0].effects == before


def main() raises:
    var cold = Recovery()
    var book = Studio()
    cold.apply(book,encode_archive(Studio(),64,16))
    cold.apply(book,pixel_wire.create(1,64,16))
    book.begin_pixels(1)
    book.planes[0].put(0,0,0xDE11337F)
    assert book.commit_pixels()
    var stack = PixelEffects()
    stack.append(PixelEffect(NEGATIVE,100))
    stack.append(PixelEffect(TEMPERATURE,0,temperature=PixelTemperature(3200,6400)))
    stack.append(PixelEffect(BRIGHTNESS,-40,enabled=False))
    for i in range(3,MAX_EFFECTS):
        stack.append(PixelEffect(EXPOSURE,-100+i,i))
    stack.replace(3,PixelEffect(SATURATION,-100))
    stack.replace(6,PixelEffect(THRESHOLD,255))
    var full = LayerEffects(stack)
    var data = pixel_wire.effect_change(1,full)
    assert len(data) == 44 and not pixel_wire.staged(data)
    var truncated = data.copy()
    while len(truncated):
        _ = truncated.pop()
        refused(book,cold,truncated.copy())
    var extra = data.copy()
    extra.append(0)
    refused(book,cold,extra^)
    for i in range(1,7):
        var invalid = data.copy()
        invalid[i] = 255
        refused(book,cold,invalid^)
    var limit = book.pixel_budget
    book.pixel_budget = book.pixel_bytes()+full.payload_bytes()-1
    refused(book,cold,data.copy())
    book.pixel_budget += 1
    cold.apply(book,data.copy())
    assert book.pixel_bytes() == book.pixel_budget
    book.pixel_budget = limit
    refused(book,cold,data^)
    assert book.planes[0].effects == full and book.planes[0].sample(0,0) == 0xDE11337F
    stack.move(0,2)
    stack.replace(1,PixelEffect(BRIGHTNESS,-40))
    var edited = LayerEffects(stack)
    cold.apply(book,pixel_wire.effect_change(1,edited))
    assert book.planes[0].effects == edited
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[0].effects == full
    cold.apply(book,[REDO_RECORD])
    assert book.planes[0].effects == edited
    var region = PixelMarquee(0,0,64,16,False,False)
    var copy = pixel_wire.SelectionCopy(book,region)
    assert copy.advance(book,1)
    var record = copy.data.copy()
    book.pixel_budget = book.pixel_bytes()+TILE_BYTES+edited.payload_bytes()-1
    refused(book,cold,record.copy())
    var failed = False
    try:
        var too_large = pixel_wire.SelectionCopy(book,region)
        _ = too_large.advance(book,1)
    except:
        failed = True
    assert failed
    book.pixel_budget += 1
    cold.apply(book,record^)
    assert book.pixel_bytes() == book.pixel_budget and book.planes[1].effects == edited
    var clear = pixel_wire.effect_change(2,LayerEffects())
    assert len(clear) == 4
    cold.apply(book,clear^)
    assert not len(book.planes[1].effects) and book.planes[0].effects == edited
    cold.apply(book,[UNDO_RECORD])
    assert book.planes[1].effects == edited
    cold.apply(book,[REDO_RECORD])
    assert not len(book.planes[1].effects)
    var levels = PixelLevels()
    levels.red = LevelRange(2,222,173,242,90)
    var curves = PixelCurves()
    assert curves.blue.add(191,27) == 1
    stack.replace(7,PixelEffect(curves,enabled=False))
    stack.replace(2,PixelEffect(levels))
    var spec = PixelMixer()
    spec.green = MixRow(-200,200,1)
    spec.preserve = True
    stack.replace(1,PixelEffect(spec))
    stack.replace(4,PixelEffect(spec,enabled=False))
    for i in range(len(stack)):
        var entry = stack.get(i)
        entry.opacity = i*13
        entry.mode = BlendMode(BlendMode.COUNT-1-i)
        stack.replace(i,entry)
    var tones = LayerEffects(stack)
    var change = pixel_wire.effect_change(2,tones)
    # Full opacity has only one encoding, with no strength byte.
    for invalid in [100,101,255]:
        var bad = change.copy()
        bad[5] = UInt8(invalid)
        refused(book,cold,bad^)
    # The mode follows the optional strength. Normal has no mode byte.
    for invalid in [0,BlendMode.COUNT,255]:
        var bad = change.copy()
        bad[6] = UInt8(invalid)
        refused(book,cold,bad^)
    var torn = change.copy()
    while len(torn):
        _ = torn.pop()
        refused(book,cold,torn.copy())
    book.pixel_budget = book.pixel_bytes()+tones.payload_bytes()-1
    refused(book,cold,change.copy())
    book.pixel_budget += 1
    cold.apply(book,change.copy())
    assert book.pixel_bytes() == book.pixel_budget
    assert book.planes[1].effects.recipe() == stack
    cold.apply(book,[UNDO_RECORD])
    assert not len(book.planes[1].effects)
    cold.apply(book,[REDO_RECORD])
    assert book.planes[1].effects == tones
    assert pixel_wire.effect_change(2,book.planes[1].effects) == change
    print("Passed compact effects, order, visibility, truncation, copy budget and mixed undo")
