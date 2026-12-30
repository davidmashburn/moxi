"""Layer-mask brush history, sparse budgets and bounded journal replay."""
from moxi.pixel_channel import PixelChannel, ChannelRef, SIDE, LIMIT
from moxi.pixel_mask import LayerMask
from moxi.pixel_tiles import PixelTileSink, TileBounds
from moxi.pixel_transform import FLIP_X
from moxi_vector.studio import Studio, LayerStyle
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire as wire


comptime WIDTH = 1025
comptime SOFT = SIDE*SIDE
comptime HARD = SOFT//8


def stroke(amount: Int, width: Int = WIDTH, count: Int = 1) raises -> ChannelRef:
    var channel = PixelChannel(width,1,False)
    var row = List[UInt32](length=SIDE,fill=0)
    row[0] = UInt32(amount)
    for i in range(count):
        channel.add_alpha(i*SIDE,0,row)
    return ChannelRef(channel^)


def picture(mut book: Studio) raises:
    book.add_pixel_layer(WIDTH,1)
    book.begin_pixels(1)
    for x in range(0,WIDTH,SIDE):
        book.planes[0].put(x,0,0x11223380)
    assert book.commit_pixels()
    book.set_mask(1,LayerMask(ChannelRef(PixelChannel(WIDTH,1,True))))


def paint(mut book: Studio, channel: ChannelRef, reveal: Bool) raises -> List[UInt8]:
    var writer = wire.PaintChange(book,1,channel,reveal)
    var revision = book.revision
    while not writer.advance(1):
        assert revision == book.revision
    return writer^.publish(book)


@fieldwise_init
struct Display(PixelTileSink):
    var calls: Int
    var alpha: Int

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        self.calls += 1
        assert bounds.x == 0 and data[0] == 0x11 and Int(data[3]) == self.alpha


def check_update(mut book: Studio, alpha: Int) raises:
    var sink = Display(0,alpha)
    assert book.planes[0].visit_updates(sink,0,0,WIDTH,1)
    assert sink.calls == 1 and book.planes[0].sample(0,0) == 0x11223380
    book.planes[0].presented()
    assert not book.planes[0].needs_repaint()


def rejected(mut book: Studio, var record: List[UInt8]) raises:
    var cost = book.pixel_bytes()
    var revision = book.revision
    var redo = book.can_redo()
    var refused = False
    try:
        wire.decode(book,record^)
    except:
        refused = True
    assert refused and revision == book.revision
    assert cost == book.pixel_bytes() and redo == book.can_redo()


def history() raises:
    var book = Studio()
    picture(book)
    var empty = book.pixel_bytes()
    book.planes[0].presented()
    var soft = stroke(128)
    var hide = paint(book,soft,False)
    assert hide[3] == wire.HIDE_MASK and book.pixel_bytes() == empty+SOFT
    check_update(book,64)
    var frozen = book.planes[0].mask
    var reveal = paint(book,stroke(255),True)
    assert reveal[3] == wire.REVEAL_MASK and book.pixel_bytes() == empty+SOFT
    assert frozen.channel.coverage(0,0,0) == 127
    check_update(book,128)
    book.undo()
    check_update(book,64)
    book.undo()
    check_update(book,128)
    assert book.can_redo() and book.pixel_bytes() == empty+SOFT
    var revision = book.revision
    assert not len(paint(book,soft,True))
    assert book.can_redo() and book.revision == revision and not book.planes[0].needs_repaint()
    rejected(book,reveal.copy())
    book.redo()
    check_update(book,64)
    book.redo()
    check_update(book,128)
    book.undo()
    book.undo()
    _ = paint(book,stroke(255),False)
    assert not book.can_redo() and book.pixel_bytes() == empty+HARD
    check_update(book,0)
    book.set_mask(1,book.planes[0].mask.inverted())
    wire.decode(book,wire.transform(1,FLIP_X))
    assert book.planes[0].mask.channel.coverage(WIDTH-1,0,0) == 255
    wire.decode(book,wire.apply_mask(1))
    assert not book.planes[0].mask.present() and book.planes[0].sample(0,0) == 0x11223300
    var retained = book.pixel_bytes()
    for _ in range(4):
        book.undo()
        assert book.pixel_bytes() == retained
    assert book.planes[0].mask.channel.coverage(0,0,0) == 255
    assert book.planes[0].sample(0,0) == 0x11223380
    for _ in range(4):
        book.redo()
    assert retained == book.pixel_bytes() and book.planes[0].sample(WIDTH-1,0) == 0x11223380


def journal() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,WIDTH,1))
    picture(book)
    var channel = stroke(128,WIDTH,17)
    var edit = wire.PaintChange(book,1,channel,False)
    assert not edit.advance(33) and edit.advance(1)
    var record = edit^.publish(book)
    var charged = book.pixel_bytes()
    cold.apply(book,[UNDO_RECORD])
    var before = book.planes[0].mask
    for flags in range(4):
        if flags != 2:
            var bad = record.copy()
            bad[wire.MASK_PREFIX+1] = UInt8(flags)
            rejected(book,bad^)
    var extra = record.copy()
    extra.append(0)
    rejected(book,extra^)
    var short = record.copy()
    _ = short.pop()
    rejected(book,short^)
    var budget = book.pixel_budget
    book.pixel_budget = charged+2*17*SOFT-1
    rejected(book,record.copy())
    book.pixel_budget += 1
    var reader = wire.LayerReader(book,record.copy())
    for _ in range(5):
        assert not reader.advance(book)
        assert book.planes[0].mask == before and book.can_redo()
    assert reader.advance(book)
    reader.publish(book)
    assert not book.can_redo() and book.pixel_bytes() == charged
    assert book.planes[0].mask.channel.coverage(WIDTH-1,0,0) == 127
    book.pixel_budget = budget
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,record.copy())
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,[REDO_RECORD])
    assert book.planes[0].mask.channel.coverage(0,0,0) == 127
    var stale = wire.LayerReader(book,record.copy())
    while not stale.advance(book):
        pass
    book.undo()
    var failed = False
    try:
        stale.publish(book)
    except:
        failed = True
    assert failed and book.can_redo()
    var tiny = wire.PaintChange(book,1,channel,False,10)
    failed = False
    try:
        _ = tiny.advance(1)
    except:
        failed = True
    assert failed and book.can_redo()
    book.set_mask(1,LayerMask(before.channel,False))
    rejected(book,record.copy())
    book.undo()
    assert book.change_layer(1,LayerStyle(True,True,100))
    rejected(book,record.copy())
    book.undo()
    assert book.change_layer(1,LayerStyle(False,False,100))
    rejected(book,record.copy())
    book.undo()
    var style = book.layers[1].style
    style.alpha_locked = True
    assert book.change_layer(1,style)
    cold.apply(book,record.copy())
    assert book.planes[0].mask.channel.coverage(0,0,0) == 127
    assert book.planes[0].sample(0,0) == 0x11223380


def sparse() raises:
    var book = Studio()
    book.add_pixel_layer(LIMIT,1)
    book.set_mask(1,LayerMask(stroke(255,LIMIT,2048)))
    var base = book.pixel_bytes()
    var a = stroke(128,LIMIT)
    for i in range(64):
        var record = paint(book,a,Bool(i%2))
        assert 0 < len(record) < 128
    assert base == 2048*HARD and book.pixel_bytes() == base+64*SOFT
    for _ in range(64):
        book.undo()
    assert book.planes[0].mask.channel.coverage(0,0,0) == 255
    assert book.pixel_bytes() == base+64*SOFT
    book.set_mask(1,LayerMask())
    assert book.pixel_bytes() == base and not book.can_redo()


def main() raises:
    history()
    journal()
    sparse()
    print("Mask brush replay, incremental display, mixed undo, errors and sparse budgets passed")
