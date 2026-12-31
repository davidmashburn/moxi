"""A traced fill and its layer undo together. Recovery needs no live selection."""
from moxi_vector.archive import encode_archive
from moxi_vector.pixel_outline import PixelOutline
from moxi_vector.studio import Studio, LayerStyle, MAX_DOCUMENT_KNOTS, MAX_LAYERS
from recovery import Recovery, UNDO_RECORD, REDO_RECORD
import pixel_wire
import selection_path_wire as wire


comptime COLOR = UInt32(0xA05020C0)


def refused(mut book: Studio, mut reader: Recovery, var data: List[UInt8]) raises:
    var rev = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var curves = len(book.curves)
    var knots = book.curve_knots_used
    var layers = len(book.layers)
    var target = book.pixel_target
    var failed = False
    try:
        reader.apply(book,data^)
    except:
        failed = True
    assert failed and book.cursor == cursor and book.revision == rev
    assert book.can_redo() == redo and len(book.layers) == layers and book.pixel_target == target
    assert not len(book.marks) and len(book.curves) == curves and book.curve_knots_used == knots


def check(book: Studio, record: List[UInt8]) raises:
    assert len(book.layers) == 3 and book.current_layer == 2
    assert book.order.at(0) == 1 and book.order.at(1) == 2 and book.order.at(2) == 0
    assert book.editable(2) and not book.layers[2].boundary.count()
    assert len(book.marks) == 1 and book.marks[0].filled and book.marks[0].color == COLOR
    assert book.can_touch(0) and book.curve_knots_used == 8
    ref path = book.curves[0]
    assert path.closed and path.even_odd and path.compound()
    assert path.next_index(3) == 0 and path.next_index(7) == 4
    assert wire.encode(1,path,COLOR,40,35) == record
    assert book.planes[0].sample(1,2) == 0x32415678


def main() raises:
    var book = Studio()
    var reader = Recovery()
    reader.apply(book,encode_archive(Studio(),40,35))
    reader.apply(book,pixel_wire.create(1,40,35))
    book.begin_pixels(1)
    book.planes[0].put(1,2,0x32415678)
    assert book.commit_pixels()
    assert book.move_layer(1,0)
    var outline = PixelOutline()
    outline.add(0,0,40,5)
    outline.add(0,5,7,27)
    outline.add(34,5,40,27)
    outline.add(0,27,40,35)
    var path = outline^.finish()
    var record = wire.encode(1,path,COLOR,40,35)
    assert len(record) == 56
    var cursor = book.cursor
    var bytes = book.pixel_bytes()
    reader.apply(book,record.copy())
    assert book.cursor == cursor+1 and book.pixel_bytes() == bytes
    check(book,record)
    reader.apply(book,[UNDO_RECORD])
    assert book.cursor == cursor and len(book.layers) == 2 and book.current_layer == 1
    assert not book.curve_knots_used and book.order.at(1) == 0 and book.order.at(2) == 2
    for i in range(9):
        var bad = record.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad.append(0)
        elif i == 2:
            bad[1] = 0
        elif i == 3:
            bad[2] = 0
        elif i == 4:
            bad[6] = 4
        elif i == 5:
            bad[8] = 41
        elif i == 6:
            bad[11] = 1
        elif i == 7:
            bad[13] |= 128
        else:
            bad[55] &= 127
        refused(book,reader,bad^)
    book.begin_pixels(1)
    refused(book,reader,record.copy())
    book.cancel_pixels()
    book.curve_knots_used = MAX_DOCUMENT_KNOTS-7
    refused(book,reader,record.copy())
    book.curve_knots_used = 0
    reader.apply(book,[REDO_RECORD])
    check(book,record)
    reader.apply(book,[UNDO_RECORD])
    var single = PixelOutline()
    single.add(3,3,39,35)
    var box = single^.finish()
    reader.apply(book,wire.encode(1,box,COLOR,40,35))
    assert not book.can_redo() and not book.curves[0].compound()
    reader.apply(book,[UNDO_RECORD])
    assert book.change_layer(1,LayerStyle(True,True,100))
    refused(book,reader,record.copy())
    assert book.change_layer(1,LayerStyle(True,False,100))
    for i in range(2,MAX_LAYERS):
        assert book.change_layer(i,LayerStyle(True,False,100))
    refused(book,reader,record^)
    print("Passed single and compound trace recovery, layer order, color, atomic refusal, undo and redo")
