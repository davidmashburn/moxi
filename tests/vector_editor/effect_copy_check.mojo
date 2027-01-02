"""Effects in a history-free drawing with masks, saved selections and empty planes."""
from moxi.compositing import BlendMode
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_mask import LayerMask
from moxi.pixel_mixer import MixRow, PixelMixer
from moxi.pixel_curves import PixelCurves, MAX_POINTS
from moxi.pixel_levels import CHANNELS
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, MAX_EFFECTS, NEGATIVE, EXPOSURE, HUE, GRAYSCALE
from moxi_vector.studio import Studio, PixelOrigin
from moxi_vector.pixel_table import WITH_EFFECTS, WITH_TONES, WITH_NAMES, PLANE_BYTES, ORIGIN_BYTES, header_size
from moxi_vector.effect_recipe import take_recipe, write_recipe, RECIPE_BYTES, MAX_RECIPE_BYTES
from moxi_vector.mask_runs import MASK_HEADER
from moxi_vector.archive import encode_archive
from recovery import Recovery
import base


def main() raises:
    var source = Studio()
    source.add_pixel_layer(2,1)
    source.begin_pixels(1)
    source.planes[0].put(0,0,0xDE11337F)
    assert source.commit_pixels()
    var mask = PixelChannel(2,1,False)
    mask.add_alpha(0,0,[100,230])
    source.set_mask(1,LayerMask(ChannelRef(mask^)))
    source.move_pixels(1,PixelOrigin(-3,2))
    var stack = PixelEffects()
    for i in range(MAX_EFFECTS):
        stack.append(PixelEffect(EXPOSURE,-100+i,-100+i,enabled=i%2 == 0))
    var effects = LayerEffects(stack)
    source.set_effects(1,effects,source.revision)
    source.add_pixel_layer(1,1)
    source.add_pixel_layer(1,1)
    stack.replace(0,PixelEffect(NEGATIVE,100))
    stack.replace(1,PixelEffect(HUE,-180))
    stack.replace(4,PixelEffect(GRAYSCALE,88))
    source.set_effects(3,LayerEffects(stack),source.revision)
    var saved = source.planes[0].mask.channel
    source.save_selection(6,saved,source.revision)
    var header = base.manifest(source)
    assert header[1] == WITH_EFFECTS
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(Studio(),64,16))
    book.pixel_budget = source.pixel_bytes()-1
    var failed = False
    try:
        cold.apply(book,header.copy())
    except:
        failed = True
    assert failed and not book.has_pixels() and not book.pixel_bytes()
    book.pixel_budget += 1
    cold.apply(book,header.copy())
    var writer = base.CopyCursor()
    while cold.prefix.pending():
        var block = writer.next_pixels(source)
        assert len(block) > 0
        cold.apply(book,block^)
    assert not len(writer.next_pixels(source))
    assert not book.cursor and book.pixel_bytes() == source.pixel_bytes()
    assert book.planes[0].effects == effects and not len(book.planes[1].effects)
    assert book.planes[2].effects == LayerEffects(stack) and not book.planes[2].tile_count()
    assert book.layers[1].origin == PixelOrigin(-3,2)
    assert book.planes[0].sample(0,0) == 0xDE11337F
    assert book.planes[0].mask.channel.coverage(1,0,0) == 230
    assert book.selections.recall(6).coverage(0,0) == 100
    assert base.manifest(book) == header
    # Mix full, empty and legacy stacks. Directory entries must stop exactly
    # before the saved selection, regardless of point count or visibility.
    var curves = PixelCurves()
    for i in range(CHANNELS):
        var curve = curves[i]
        for j in range(1,MAX_POINTS-1):
            assert curve.add(j,255-j) == j
            assert curve.toggle_corner(j)
        curves[i] = curve
    for i in range(MAX_EFFECTS):
        stack.replace(i,PixelEffect(curves,enabled=i%2 == 0,opacity=99-i,mode=BlendMode(i+1)))
    source.set_effects(1,LayerEffects(stack),source.revision)
    var rich = base.manifest(source)
    assert rich[1] == WITH_TONES
    var restored = Studio()
    var journal = Recovery()
    journal.apply(restored,encode_archive(Studio(),64,16))
    # The replaced exposure stack belongs to undo, absent from a clean copy.
    assert source.parked_bytes == effects.payload_bytes()
    restored.pixel_budget = source.pixel_bytes()-effects.payload_bytes()-1
    var denied = False
    try:
        journal.apply(restored,rich.copy())
    except:
        denied = True
    assert denied and not restored.has_pixels()
    restored.pixel_budget += 1
    journal.apply(restored,rich.copy())
    var cursor = base.CopyCursor()
    while journal.prefix.pending():
        journal.apply(restored,cursor.next_pixels(source))
    assert restored.pixel_bytes() == restored.pixel_budget
    assert restored.planes[0].effects.recipe() == stack and not len(restored.planes[1].effects)
    assert restored.planes[2].effects == source.planes[2].effects
    assert restored.selections.recall(6).coverage(0,0) == 100
    assert base.manifest(restored) == rich
    source.layers[1].pixel_name = "Shade & ink"
    source.layers[3].pixel_name = "風"
    var labeled = base.manifest(source)
    assert labeled[1] == WITH_NAMES
    var named = Studio()
    var reload = Recovery()
    reload.apply(named,encode_archive(Studio(),64,16))
    reload.apply(named,labeled.copy())
    var frames = base.CopyCursor()
    while reload.prefix.pending():
        reload.apply(named,frames.next_pixels(source))
    assert base.manifest(named) == labeled
    assert named.layers[1].pixel_name == "Shade & ink" and named.layers[2].pixel_name == ""
    assert named.layers[3].pixel_name == "風" and named.planes[0].effects.recipe() == stack
    assert named.selections.recall(6).coverage(0,0) == 100
    var at = 1+header_size(WITH_NAMES)+3*(PLANE_BYTES+ORIGIN_BYTES+MASK_HEADER)
    for byte in [0,10,255]:
        var bad = labeled.copy()
        bad[at+1] = UInt8(byte)
        var fresh = Studio()
        var reader = Recovery()
        reader.apply(fresh,encode_archive(Studio(),64,16))
        var rejected = False
        try:
            reader.apply(fresh,bad^)
        except:
            rejected = True
        assert rejected and not fresh.has_pixels()
    # A mixer alone needs a variable recipe, even when disabled.
    for enabled in [False,True]:
        var original = Studio()
        original.add_pixel_layer(1,1)
        var mix = PixelMixer()
        mix.red = MixRow(0,0,100)
        var items = PixelEffects()
        items.append(PixelEffect(mix,enabled=enabled))
        original.set_effects(1,LayerEffects(items),original.revision)
        var snapshot = base.manifest(original)
        assert snapshot[1] == WITH_TONES
        var opened = Studio()
        var restore = Recovery()
        restore.apply(opened,encode_archive(Studio(),64,16))
        opened.pixel_budget = original.pixel_bytes()-1
        var refused = False
        try:
            restore.apply(opened,snapshot.copy())
        except:
            refused = True
        assert refused and not opened.has_pixels()
        opened.pixel_budget += 1
        restore.apply(opened,snapshot.copy())
        assert opened.pixel_bytes() == opened.pixel_budget
        assert opened.planes[0].effects.recipe() == items and base.manifest(opened) == snapshot
    # A single faded, non-tonal effect must not use the old fixed slots.
    var partial = Studio()
    partial.add_pixel_layer(1,1)
    var fading = PixelEffects()
    fading.append(PixelEffect(NEGATIVE,100,enabled=False,opacity=0))
    partial.set_effects(1,LayerEffects(fading),partial.revision)
    var manifest = base.manifest(partial)
    assert manifest[1] == WITH_TONES
    var reopened = Studio()
    var decoder = Recovery()
    decoder.apply(reopened,encode_archive(Studio(),64,16))
    decoder.apply(reopened,manifest.copy())
    assert reopened.planes[0].effects.recipe() == fading
    assert base.manifest(reopened) == manifest
    # An otherwise valid compact recipe cannot occupy fixed slots.
    var bytes = List[UInt8]()
    write_recipe(bytes,reopened.planes[0].effects)
    while len(bytes) < RECIPE_BYTES:
        bytes.append(0)
    for value in [0,99,100]:
        bytes[2] = UInt8(value)
        var index = 0
        var invalid = False
        try:
            _ = take_recipe(bytes,index,padded=True)
        except:
            invalid = True
        assert invalid and index == 0
    # A mode on its own requires the variable format. Fixed slots may
    # never consume the next entry as a mode.
    fading.replace(0,PixelEffect(NEGATIVE,100,mode=BlendMode.MULTIPLY))
    var blended = LayerEffects(fading)
    assert blended.needs_variable_recipe()
    bytes.clear()
    write_recipe(bytes,blended)
    assert len(bytes) == 7
    at = 0
    assert take_recipe(bytes,at) == blended and at == len(bytes)
    while len(bytes) < RECIPE_BYTES:
        bytes.append(0)
    at = 0
    failed = False
    try:
        _ = take_recipe(bytes,at,padded=True)
    except:
        failed = True
    assert failed and at == 0
    # Exercise the size limit without spare capacity from another plane.
    partial.set_effects(1,LayerEffects(stack),partial.revision)
    var largest = base.manifest(partial)
    var payload = List[UInt8]()
    write_recipe(payload,partial.planes[0].effects)
    assert len(payload) == MAX_RECIPE_BYTES
    var max_book = Studio()
    var max_reader = Recovery()
    max_reader.apply(max_book,encode_archive(Studio(),64,16))
    max_reader.apply(max_book,largest.copy())
    assert base.manifest(max_book) == largest
    print("Passed effect snapshots, empty planes, saved selections, masks and exact budget")
