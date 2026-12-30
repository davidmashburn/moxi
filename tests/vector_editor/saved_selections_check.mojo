"""Page-anchored coverage, mixed history and sparse retention limits."""
from moxi.pixel_channel import PixelChannel, ChannelRef, SIDE, LIMIT
from moxi.pixel_marquee import PixelMarquee, ADD, SUBTRACT, INTERSECT
from moxi.pixel_morphology import SelectionFilter, SNAPSHOT
from moxi_vector.studio import Studio, PixelOrigin, LayerStyle
from moxi_vector.saved_selections import SELECTION_SLOTS


def reject(mut book: Studio, slot: Int, channel: ChannelRef, revision: UInt64) raises:
    var before = book.revision
    var used = book.pixel_bytes()
    var count = book.selections.count
    var redo = book.can_redo()
    try:
        book.save_selection(slot,channel,revision)
    except:
        assert book.revision == before and book.pixel_bytes() == used
        assert book.selections.count == count and book.can_redo() == redo
        return
    raise Error("Expected selection rejection")


def sparse() raises:
    var book = Studio()
    book.add_pixel_layer(1,1)
    var far = PixelChannel(LIMIT,LIMIT,False)
    var row = List[UInt32](length=SIDE,fill=0)
    row[SIDE-1] = 255
    far.add_alpha(LIMIT-SIDE,LIMIT-1,row)
    book.save_selection(SELECTION_SLOTS-1,ChannelRef(far^),book.revision)
    var region = book.selections.recall(SELECTION_SLOTS-1)
    assert region.coverage(0,0) == 0 and region.coverage(LIMIT-1,LIMIT-1) == 255
    assert book.pixel_bytes() == SIDE*SIDE//8
    book.undo()
    book.undo()
    assert not book.has_pixels() and not book.selections.count
    book.redo()
    book.redo()
    assert book.selections.recall(SELECTION_SLOTS-1) == region
    book.undo()
    book.undo()
    assert book.change_layer(0,LayerStyle(True,True,100))
    assert book.pixel_bytes() == 0 and not book.can_redo()
    # A live selection remains a valid snapshot after history is pruned.
    assert region.coverage(LIMIT-1,LIMIT-1) == 255


def main() raises:
    sparse()
    var region = PixelMarquee(23.0,12.0,105.0,84.0,True,False,7)
    var filter = SelectionFilter(region,121,91,SNAPSHOT,0)
    while not filter.advance(8):
        pass
    var frozen = filter^.finish().channel
    var cost = frozen.storage_units()*SIDE*SIDE//8
    assert cost > 0
    var book = Studio()
    reject(book,0,frozen,book.revision)
    book.add_pixel_layer(7,8)
    reject(book,-1,frozen,book.revision)
    reject(book,SELECTION_SLOTS,frozen,book.revision)
    reject(book,0,ChannelRef(),book.revision)
    reject(book,0,frozen,book.revision-1)
    book.begin_pixels(1)
    reject(book,0,frozen,book.revision)
    book.cancel_pixels()
    book.save_selection(0,frozen,book.revision)
    reject(book,0,frozen,book.revision)
    assert book.selections.count == 1 and book.pixel_bytes() == cost
    book.move_pixels(1,PixelOrigin(-61,42))
    var loaded = book.selections.recall(0)
    for y in range(91):
        for x in range(121):
            assert loaded.coverage(x,y) == region.coverage(x,y)
    var rect = PixelMarquee(1,1,65,90,False,False)
    assert rect.combined(loaded,ADD).coverage(75,50) == 255
    assert rect.combined(loaded,SUBTRACT).coverage(56,50) == 0
    assert rect.combined(loaded,INTERSECT).coverage(40,50) == 255
    var whole = ChannelRef(PixelChannel(121,91,True))
    book.save_selection(0,whole,book.revision)
    book.save_selection(1,frozen,book.revision)
    book.save_selection(0,ChannelRef(),book.revision)
    assert book.selections.count == 1 and book.pixel_bytes() == 2*cost
    book.undo()
    assert book.selections.count == 2 and book.selections.get(0) == whole
    book.undo()
    book.undo()
    book.undo()
    assert book.layers[1].origin == PixelOrigin(0,0) and book.selections.get(0) == frozen
    book.pixel_budget = book.pixel_bytes()+cost-1
    reject(book,2,frozen,book.revision)
    book.redo()
    assert book.layers[1].origin == PixelOrigin(-61,42)
    book.redo()
    assert book.selections.get(0) == whole
    assert book.change_layer(1,LayerStyle(True,True,100))
    assert book.pixel_bytes() == cost and not book.can_redo()
    book.save_selection(0,ChannelRef(),book.revision)
    assert not book.selections.count and book.pixel_bytes() == cost
    book.undo()
    assert book.selections.get(0) == whole
    assert not book.planes[0].tile_count()
    print("Passed saved selections, fractional coverage, page offsets, history and sparse budgets")
