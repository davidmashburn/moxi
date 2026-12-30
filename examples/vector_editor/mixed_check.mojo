"""Mixed pixel and vector layers use one chronological history."""
from moxi.pixel_tiles import TILE_BYTES
from moxi_vector.studio import Studio, LayerStyle, Mark, plain_svg
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.drawing_svg import DrawingSvgEncoder
from moxi.compositing import BlendMode
import base


def dot(mut book: Studio, layer: Int):
    book.append_mark(Mark([InkVertex(2,3,1)],0xFF008080,layer))


def tint(mut book: Studio, layer: Int, color: UInt32) raises:
    book.begin_pixels(layer)
    book.planes[book.layers[layer].plane].put(8,9,color)
    assert book.commit_pixels()


def check_history() raises:
    var book = Studio()
    var normal = LayerStyle(True,False,100)
    dot(book,0)
    book.add_pixel_layer(127,127)
    assert book.current_layer == 1 and book.is_pixel(1) and book.pixel_editable(1)
    assert not book.start(InkSample(1,1,1))
    dot(book,1)
    assert book.cursor == 2 and len(book.marks) == 1
    tint(book,1,0x10203040)
    assert book.change_layer(2,normal)
    dot(book,2)
    book.add_pixel_layer(100,100)
    tint(book,3,0x12345600)
    assert book.move_layer(3,0) and book.order.at(0) == 3
    assert book.change_layer(1,LayerStyle(False,True,42,BlendMode.MULTIPLY))
    assert not book.pixel_editable(1)
    var rejected = False
    try:
        book.begin_pixels(1)
    except:
        rejected = True
    assert rejected and book.cursor == 9
    for _ in range(2):
        assert len(book.marks) == 2 and book.visible_count() == 2
        assert book.planes[0].sample(8,9) == 0x10203040
        assert book.planes[1].sample(8,9) == 0x12345600
        assert book.layers[1].style.mode == BlendMode.MULTIPLY
        book.undo()
        assert book.pixel_editable(1) and book.layers[1].style == normal
        book.undo()
        assert book.order.at(0) == 0 and book.order.at(3) == 3
        book.undo()
        assert not book.planes[1].sample(8,9) and book.planes[0].sample(8,9) == 0x10203040
        book.undo()
        assert len(book.layers) == 3 and book.pixel_count == 1
        book.undo()
        assert len(book.marks) == 1
        book.undo()
        assert len(book.layers) == 2
        book.undo()
        assert not book.planes[0].sample(8,9)
        book.undo()
        assert not book.has_pixels() and book.pixel_bytes() == 2*TILE_BYTES
        book.undo()
        assert not book.cursor and not len(book.marks)
        for i in range(9):
            book.redo()
            assert book.cursor == i+1
        assert not book.can_redo() and book.order.at(0) == 3
    for _ in range(6):
        book.undo()
    assert book.cursor == 3 and len(book.layers) == 2 and book.can_redo()
    book.begin_pixels(1)
    book.planes[0].put(8,9,0x10203040)
    assert not book.commit_pixels() and book.can_redo()
    tint(book,1,0x90807060)
    assert not book.can_redo() and len(book.planes) == 1
    assert book.pixel_bytes() == 2*TILE_BYTES
    book.undo()
    dot(book,0)
    assert not book.can_redo() and not book.planes[0].can_redo()
    assert book.pixel_bytes() == TILE_BYTES
    for _ in range(3):
        book.undo()
    assert not book.has_pixels()
    assert book.change_layer(1,normal)
    assert not len(book.planes) and book.pixel_bytes() == 0


def check_budget() raises:
    var book = Studio()
    book.pixel_budget = 2*TILE_BYTES
    book.add_pixel_layer(128,128)
    tint(book,1,255)
    book.add_pixel_layer(128,128)
    book.begin_pixels(2)
    book.planes[1].put(0,0,0xFFFFFFFF)
    var refused = False
    try:
        book.planes[1].put(100,100,0x12345678)
    except:
        refused = True
    assert refused and not book.commit_pixels() and book.pixel_bytes() == TILE_BYTES
    assert book.cursor == 3 and not book.planes[1].tile_count()
    tint(book,2,0x12345678)
    assert book.pixel_bytes() == 2*TILE_BYTES
    book.begin_pixels(1)
    book.undo()
    assert book.cursor == 4
    book.cancel_pixels()
    book.undo()
    assert book.can_redo() and book.pixel_bytes() == 2*TILE_BYTES
    book.begin_pixels(1)
    refused = False
    try:
        book.planes[0].put(0,0,0x12345678)
    except:
        refused = True
    book.cancel_pixels()
    assert refused and book.can_redo()
    book.redo()
    assert book.planes[1].sample(8,9) == 0x12345678


def check_save() raises:
    var book = Studio()
    dot(book,0)
    book.add_pixel_layer(32,32)
    for mode in range(3):
        var blocked = False
        try:
            if mode == 0:
                _ = plain_svg(book,32,32)
            elif mode == 1:
                _ = DrawingSvgEncoder(book,32,32)
            else:
                _ = base.manifest(book)
        except:
            blocked = True
        assert blocked
    book.undo()
    assert plain_svg(book,32,32).byte_length() > 0
    _ = DrawingSvgEncoder(book,32,32)
    _ = base.manifest(book)


def main() raises:
    check_history()
    check_budget()
    check_save()
    print("Mixed history, layer order, document budget and vector-only save guards passed")
