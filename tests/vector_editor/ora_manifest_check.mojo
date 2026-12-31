"""OpenRaster interchange preserves layer intent or declines the export."""
from moxi.compositing import BlendMode
from moxi.pixel_channel import PixelChannel, ChannelRef
from moxi.pixel_effects import PixelEffect, PixelEffects, LayerEffects, NEGATIVE
from moxi.pixel_mask import LayerMask
from moxi_vector.ink import InkSample
from moxi_vector.ora_manifest import stack_xml
from moxi_vector.ora_stack import read_stack, RasterStack, MAX_STACK_LAYERS
from moxi_vector.studio import Studio, LayerStyle, PixelOrigin


def reopen(book: Studio) raises -> RasterStack:
    var xml = stack_xml(book,97,81)
    var data = List[UInt8]()
    for b in xml.as_bytes():
        data.append(b)
    return read_stack(data^)


def reject(book: Studio, width: Float64 = 97, height: Float64 = 81) raises:
    try:
        _ = stack_xml(book,width,height)
    except:
        return
    raise Error("Unexpected ORA export")


def main() raises:
    var book = Studio()
    reject(book)
    book.add_pixel_layer(1,1)
    reject(book,1.5)
    reject(book,97,0)
    reject(book,32769)
    reject(book,4096,4097)
    _ = stack_xml(book,4096,4096)
    book.current_layer = 0
    reject(book)
    book.current_layer = 1
    book.layers[0].style.visible = False
    reject(book)
    book.layers[0].style.visible = True
    assert book.move_layer(0,1)
    book.current_layer = 1
    reject(book)
    book.undo()
    book.current_layer = 1
    var channel = ChannelRef(PixelChannel(1,1,True))
    book.set_mask(1,LayerMask(channel,False))
    reject(book)
    book.undo()
    book.save_selection(0,channel,book.revision)
    reject(book)
    book.undo()
    var effects = PixelEffects()
    effects.append(PixelEffect(NEGATIVE,100))
    book.set_effects(1,LayerEffects(effects),book.revision)
    reject(book)
    book.undo()
    _ = reopen(book)
    book.layers[1].style.alpha_locked = True
    reject(book)
    book.layers[1].style.alpha_locked = False
    book.layers[1].pixel_name = "bad\nname"
    reject(book)
    book.layers[1].pixel_name = String("風 & <fine> '",chr(34)," layer")
    book.layers[1].origin = PixelOrigin(-4,18)
    book.add_pixel_layer(61,50)
    book.add_pixel_layer(97,81)
    assert book.move_layer(1,2)
    book.layers[1].style = LayerStyle(False,True,1,BlendMode.SCREEN)
    for i in range(BlendMode.COUNT):
        book.layers[2].style = LayerStyle(True,False,60,BlendMode(i))
        if BlendMode(i) == BlendMode.EXCLUSION:
            reject(book)
            continue
        var stack = reopen(book)
        assert stack.width == 97 and stack.height == 81 and stack.selected == 1
        assert len(stack.layers) == 3 and stack.layers[0].source == "data/3.png"
        assert stack.layers[0].style == LayerStyle(True,False,100)
        assert stack.layers[1].source == "data/1.png"
        assert stack.layers[1].name == book.layers[1].pixel_name
        assert stack.layers[1].origin == PixelOrigin(-4,18)
        assert stack.layers[1].style == book.layers[1].style
        assert stack.layers[2].name == "" and stack.layers[2].source == "data/2.png"
        assert stack.layers[2].style == book.layers[2].style

    var mixed = Studio()
    mixed.add_pixel_layer(2,2)
    mixed.begin_pixels(1)
    reject(mixed)
    mixed.cancel_pixels()
    mixed.current_layer = 0
    assert mixed.start(InkSample(1,1,1))
    mixed.commit()
    mixed.current_layer = 1
    reject(mixed)
    mixed.undo()
    mixed.current_layer = 1
    _ = reopen(mixed)

    var full = Studio()
    full.add_pixel_layer(4096,4096)
    _ = reopen(full)
    full.add_pixel_layer(1,1)
    reject(full)
    full.undo()
    _ = reopen(full)
    assert full.can_redo()
    var many = Studio()
    var name = String()
    for _ in range(255):
        name += "&"
    for i in range(MAX_STACK_LAYERS):
        many.add_pixel_layer(1,1)
        many.layers[i+1].pixel_name = name
    var largest = reopen(many)
    assert len(largest.layers) == MAX_STACK_LAYERS and largest.layers[0].name == name
    print("ORA manifest passed")
