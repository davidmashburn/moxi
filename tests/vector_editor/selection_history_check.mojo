"""Saved selection journal records remain atomic across cancellation and replay."""
from moxi.pixel_channel import PixelChannel, ChannelRef, SIDE
from moxi_vector.studio import Studio, LayerStyle
from moxi_vector.saved_selections import SELECTION_SLOTS
from moxi_vector.archive import encode_archive
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire as wire


comptime TILES = 17
comptime WIDTH = (TILES-1)*SIDE+1
comptime SOFT_BYTES = TILES*SIDE*SIDE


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


def main() raises:
    var book = Studio()
    var cold = Recovery()
    cold.apply(book,encode_archive(book,WIDTH,1))
    book.add_pixel_layer(1,1)
    var pixels = PixelChannel(WIDTH,1,False)
    var row = List[UInt32](length=SIDE,fill=0)
    for i in range(TILES):
        row[0] = UInt32(42+i)
        pixels.add_alpha(i*SIDE,0,row)
    var channel = ChannelRef(pixels^)
    var failed = False
    try:
        var tiny = wire.SelectionChange(book,0,channel,wire.SELECTION_PREFIX+wire.SLOT_BYTES)
        _ = tiny.advance(1)
    except:
        failed = True
    assert failed and not book.selections.count
    failed = False
    try:
        var partial = wire.SelectionChange(book,0,channel)
        assert not partial.advance(1)
        _ = partial^.publish(book)
    except:
        failed = True
    assert failed and not book.selections.count
    var edit = wire.SelectionChange(book,0,channel)
    assert not edit.advance(TILES-1) and edit.advance(1)
    var record = edit^.publish(book)
    assert wire.staged(record) and book.selections.get(0) == channel
    var charged = book.pixel_bytes()
    assert charged == SOFT_BYTES
    failed = False
    try:
        _ = wire.SelectionChange(book,0,channel)
    except:
        failed = True
    assert failed
    cold.apply(book,[UNDO_RECORD])
    var missing = Studio()
    rejected(missing,record.copy())
    var extra = record.copy()
    extra.append(0)
    rejected(book,extra^)
    var short = record.copy()
    _ = short.pop()
    rejected(book,short^)
    for i in range(4):
        var bad = record.copy()
        if i == 0:
            bad[2] = UInt8(SELECTION_SLOTS)
        elif i == 1:
            bad[3] = wire.HIDE_MASK
        elif i == 2:
            bad[3] = wire.CLEAR_SELECTION
        else:
            bad[wire.SELECTION_PREFIX+9] = 0
        rejected(book,bad^)
    book.begin_pixels(1)
    rejected(book,record.copy())
    book.cancel_pixels()
    var budget = book.pixel_budget
    book.pixel_budget = charged+SOFT_BYTES-1
    rejected(book,record.copy())
    book.pixel_budget += 1
    var reader = wire.LayerReader(book,record.copy())
    for _ in range(2):
        assert not reader.advance(book)
        assert not book.selections.count and book.can_redo()
    assert reader.advance(book)
    reader.publish(book)
    assert not book.can_redo() and book.pixel_bytes() == charged
    assert book.selections.get(0).coverage(WIDTH-1,0,0) == 58
    book.pixel_budget = budget
    var clear = wire.SelectionChange(book,0,ChannelRef())
    var remove = clear^.publish(book)
    assert len(remove) == wire.SELECTION_PREFIX and not book.selections.count
    rejected(book,remove.copy())
    cold.apply(book,[UNDO_RECORD])
    cold.apply(book,[REDO_RECORD])
    assert book.change_layer(1,LayerStyle(True,True,100))
    cold.apply(book,record.copy())
    assert book.selections.get(0).coverage(0,0,0) == 42
    var stale = wire.LayerReader(book,remove.copy())
    var late = wire.SelectionChange(book,0,ChannelRef())
    assert stale.advance(book)
    book.undo()
    failed = False
    try:
        stale.publish(book)
    except:
        failed = True
    assert failed and book.can_redo()
    failed = False
    try:
        _ = late^.publish(book)
    except:
        failed = True
    assert failed and book.can_redo()
    book.redo()
    cold.apply(book,remove^)
    for full in range(2):
        var slot = SELECTION_SLOTS-1
        var uniform = ChannelRef(PixelChannel(WIDTH,1,Bool(full)))
        var save = wire.SelectionChange(book,slot,uniform)
        var flat = save^.publish(book)
        assert len(flat) == wire.SELECTION_PREFIX+wire.SLOT_BYTES
        book.undo()
        cold.apply(book,flat^)
        assert Int(book.selections.get(slot).coverage(WIDTH-1,0,0)) == full*255
    assert book.selections.count == 1
    print("Saved selections passed bounded replay, cancellation, budgets, malformed input and history")
