"""Clone across a stack of moved layers without copying layer state."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_lasso import PixelVertex
from moxi.pixel_perspective import ClonePlane
from moxi.pixel_marquee import PixelMarquee
from moxi_vector.studio import Studio, LayerStyle, PixelOrigin
from moxi_vector.clone_layers import CloneLayers
import pixel_wire


def stack(mut book: Studio) raises:
    book.add_pixel_layer(128,80)
    assert not CloneLayers(book).available
    book.begin_pixels(1)
    book.planes[0].put(63,7,0xAABBCCFF)
    book.planes[0].put(64,7,0xFEDCBAFF)
    assert book.commit_pixels()
    book.move_pixels(1,PixelOrigin(10,20))
    assert book.change_layer(1,LayerStyle(True,True,25))
    book.add_pixel_layer(32,32)
    assert book.change_layer(2,LayerStyle(False,False,100))
    book.add_pixel_layer(128,80)
    book.move_pixels(3,PixelOrigin(20,10))


def projected() raises:
    var book = Studio()
    stack(book)
    var layers = CloneLayers(book)
    layers.advance(book)
    # On the top edge of this grid a step spans half a source pixel.
    # Both anchors are local to the destination. The other layer sits
    # ten pixels left and ten down, with two colors across a tile seam.
    var surface = ClonePlane(PixelVertex(0,1.5),PixelVertex(100,1.5),
                             PixelVertex(75,17.5),PixelVertex(25,17.5))
    var brush = PixelBrush.clone(1,255,10,16)
    brush.projection = surface.shift(PixelVertex(53.5,17.5),PixelVertex(43.5,1.5))
    book.begin_pixels(3)
    layers.draw(book,brush,43.5,1.5,1)
    layers.draw(book,brush,45.5,1.5,1)
    assert brush.offset_x == 10 and brush.offset_y == 16
    assert book.planes[2].sample(43,1) == 0xAABBCCFF
    assert book.planes[2].sample(44,1) == 0xD4CCC3FF
    assert book.planes[2].sample(45,1) == 0xFEDCBAFF
    assert book.commit_pixels()
    book.undo()
    assert not book.planes[2].sample(44,1)
    assert book.planes[0].sample(63,7) == 0xAABBCCFF
    book.redo()
    assert book.planes[2].sample(44,1) == 0xD4CCC3FF


def main() raises:
    projected()
    var book = Studio()
    stack(book)
    var layers = CloneLayers(book)
    assert layers.available and not layers.other()
    layers.advance(book)
    assert layers.source == 1 and layers.other()
    assert layers.contains(book,73,27) and layers.contains(book,10,20)
    assert not layers.contains(book,9,20) and not layers.contains(book,138,20)

    # Registered uses the same page point, even when local coordinates differ.
    var brush = PixelBrush.clone(1,255,0,0)
    book.begin_pixels(3)
    layers.draw(book,brush,53.5,17.5,1)
    assert brush.offset_x == 0 and brush.offset_y == 0
    layers.draw(book,brush,54.5,17.5,1)
    assert book.planes[2].sample(53,17) == 0xAABBCCFF
    assert book.planes[2].sample(54,17) == 0xFEDCBAFF
    var patch = pixel_wire.encode(book)
    assert book.commit_pixels()
    book.undo()
    assert not book.planes[2].sample(53,17)
    book.redo()
    assert book.planes[2].sample(53,17) == 0xAABBCCFF
    var fresh = Studio()
    stack(fresh)
    pixel_wire.decode(fresh,patch^)
    assert fresh.planes[2].sample(54,17) == 0xFEDCBAFF
    assert fresh.planes[0].sample(63,7) == 0xAABBCCFF

    # Aligned offset and selection are both expressed in page coordinates.
    brush = PixelBrush.clone(1,255,10,0)
    book.begin_pixels(3,PixelMarquee(63,27,64,28,False,False))
    layers.draw(book,brush,43.5,17.5,1)
    layers.draw(book,brush,44.5,17.5,1)
    assert brush.offset_x == 10 and brush.offset_y == 0
    assert book.planes[2].sample(43,17) == 0xAABBCCFF
    assert not book.planes[2].sample(44,17)
    book.cancel_pixels()
    assert not book.planes[2].sample(43,17)
    # A rejected sample must not leak the temporary plane offset.
    book.begin_pixels(3)
    var failed = False
    try:
        layers.draw(book,brush,1e12,17.5,1)
    except:
        failed = True
    book.cancel_pixels()
    assert failed and brush.offset_x == 10 and brush.offset_y == 0
    assert book.planes[0].sample(63,7) == 0xAABBCCFF
    layers.advance(book)
    assert not layers.other()
    assert book.change_layer(2,LayerStyle(True,False,100))
    assert book.move_layer(1,2)
    book.current_layer = 3
    layers = CloneLayers(book)
    layers.advance(book)
    assert layers.source == 1
    layers.advance(book)
    assert layers.source == 2
    assert book.change_layer(2,LayerStyle(False,False,100))
    book.current_layer = 3
    assert not layers.contains(book,20,20)
    book.begin_pixels(3)
    var rejected = False
    try:
        layers.draw(book,brush,43.5,17.5,1)
    except:
        rejected = True
    book.cancel_pixels()
    assert rejected
    print("Passed page-registered and offset cloning between moved layers")
