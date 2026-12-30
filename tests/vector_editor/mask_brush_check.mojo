"""Compare live mask brushing, committed display, export, cancel and undo."""
from moxi.pixel_tiles import PixelPlane, PixelTileSink, TileBounds, TILE_BYTES
from moxi.pixel_mask import LayerMask
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_channel import ChannelRef, PixelChannel
from moxi.pixel_brush import PixelBrush
from moxi_vector.studio import Studio
import pixel_wire as wire


comptime W = 131
comptime H = 68


struct Screen(PixelTileSink):
    var data: List[UInt8]
    var count: Int

    def __init__(out self):
        self.data = List[UInt8](length=W*H,fill=0)
        self.count = 0

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        self.count += 1
        for y in range(bounds.y,bounds.bottom):
            for x in range(bounds.x,bounds.right):
                var i = ((y-bounds.y)*64+x-bounds.x)*4
                assert data[i] == 0x11 and data[i+1] == 0x22 and data[i+2] == 0x33
                self.data[y*W+x] = data[i+3]


def capture(plane: PixelPlane, preview: Bool = True) raises -> List[UInt8]:
    var screen = Screen()
    plane.visit_tiles(screen,0,0,W,H,preview)
    assert screen.count == 6
    return screen.data.copy()


def picture(mut book: Studio, reveal: Bool) raises:
    book.add_pixel_layer(W,H)
    book.begin_pixels(1)
    for y in range(H):
        for x in range(W):
            book.planes[0].put(x,y,0x11223300 | UInt32((x+y*3)%256))
    assert book.commit_pixels()
    book.set_mask(1,LayerMask(ChannelRef(PixelChannel(W,H,not reveal))))


def sweep(reveal: Bool, pencil: Bool) raises:
    var book = Studio()
    picture(book,reveal)
    var before = capture(book.planes[0])
    var base = book.pixel_bytes()
    var selection = PixelMarquee(60.5,1.5,130.5,67.5,False,False)
    book.planes[0].presented()
    book.begin_pixels(1,selection)
    book.planes[0].begin_mask(reveal)
    var brush = PixelBrush.start(49,0x00000080,False,pencil,40)
    brush.draw(book.planes[0],59.5,62.5,0.2)
    brush.draw(book.planes[0],129.5,64.5,1)
    var preview = capture(book.planes[0])
    assert preview != before
    if pencil:
        assert Int(preview[62*W+60]) == (62 if reveal else 184)
    assert preview[62*W+59] == before[62*W+59]
    assert capture(book.planes[0],False) == before
    var screen = Screen()
    screen.data = before.copy()
    assert book.planes[0].visit_updates(screen,0,0,W,H)
    assert screen.data == preview
    assert book.pixel_bytes() > base
    book.planes[0].presented()
    brush.draw(book.planes[0],129.5,64.5,1)
    assert capture(book.planes[0]) == preview
    var frozen = book.planes[0].seal_mask()
    assert book.planes[0].holds_stroke(frozen)
    var edit = wire.PaintChange(book,1,frozen,reveal)
    while not edit.advance(1):
        assert capture(book.planes[0]) == preview
        assert capture(book.planes[0],False) == before
    book.cancel_pixels()
    assert book.pixel_bytes() == base
    assert book.planes[0].visit_updates(screen,0,0,W,H)
    assert screen.data == before
    var record = edit^.publish(book)
    assert capture(book.planes[0]) == preview
    assert capture(book.planes[0],False) == preview
    book.undo()
    assert capture(book.planes[0]) == before
    wire.decode(book,record^)
    assert capture(book.planes[0]) == preview
    book.undo()
    var retained = book.pixel_bytes()
    book.begin_pixels(1)
    book.planes[0].begin_mask(reveal)
    brush.draw(book.planes[0],0.5,0.5)
    book.planes[0].presented()
    book.cancel_pixels()
    assert book.planes[0].needs_repaint() and capture(book.planes[0]) == before
    assert book.can_redo() and book.pixel_bytes() == retained


def one() raises:
    var book = Studio()
    picture(book,False)
    var before = capture(book.planes[0])
    var base = book.pixel_bytes()
    var brush = PixelBrush.start(1,255,False,True)
    book.begin_pixels(1)
    book.planes[0].begin_mask(False)
    brush.draw(book.planes[0],64.9,64.4)
    assert book.pixel_bytes() == base+512
    assert capture(book.planes[0])[W*64+64] == 0
    var soft = PixelBrush.start(1,128,False,True)
    soft.draw(book.planes[0],64.9,64.4)
    assert book.pixel_bytes() == base+512
    var expected = before.copy()
    expected[64*W+64] = 0
    assert capture(book.planes[0]) == expected
    book.cancel_pixels()
    assert capture(book.planes[0]) == before
    book.pixel_budget = base+512
    book.begin_pixels(1)
    book.planes[0].begin_mask(False)
    brush.draw(book.planes[0],64.9,64.4)
    var failed = False
    try:
        soft.draw(book.planes[0],65.9,64.4)
    except:
        failed = True
    assert failed and book.pixel_bytes() == base
    book.cancel_pixels()
    assert capture(book.planes[0]) == before
    book.pixel_budget = base
    book.begin_pixels(1)
    book.planes[0].begin_mask(True)
    brush.draw(book.planes[0],64.9,64.4)
    assert not book.planes[0].seal_mask().tiles()
    book.cancel_pixels()


def empty_layer() raises:
    var book = Studio()
    book.add_pixel_layer(1048576,1048576)
    book.set_mask(1,LayerMask(ChannelRef(PixelChannel(1048576,1048576,False))))
    book.begin_pixels(1)
    book.planes[0].begin_mask(True)
    var brush = PixelBrush.start(1,255,False,True)
    brush.draw(book.planes[0],1048575.5,1048575.5)
    var stroke = book.planes[0].seal_mask()
    assert stroke.tiles() == 1 and book.pixel_bytes() == 512
    var edit = wire.PaintChange(book,1,stroke,True)
    book.cancel_pixels()
    assert edit.advance(2)
    _ = edit^.publish(book)
    assert not book.planes[0].tile_count() and book.pixel_bytes() == 512
    assert book.planes[0].mask.channel.coverage(1048575,1048575,0) == 255


def main() raises:
    one()
    sweep(False,True)
    sweep(True,True)
    sweep(False,False)
    sweep(True,False)
    empty_layer()
    print("Live mask brush, pressure, softness, selection, cancel, budgets, replay and sparse corners passed")
