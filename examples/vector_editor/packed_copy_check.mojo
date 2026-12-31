"""Atomic copy blocks, mixed journals, placements and legacy size limits."""
import base
import ink_wire
import recovery
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float
from moxi_vector.archive import encode_mark, append_mark_frame
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle, Placement, Translation
from moxi_vector.bezier import BezierPath
from std.memory import bitcast

comptime PAINT = UInt32(0x007fe23f)


def dot(x: Int, layer: Int = 0) -> Mark:
    var points: List[InkVertex] = [InkVertex(Float64(x),0,5)]
    return Mark(points^,PAINT,layer)


def reject(mut book: Studio, data: List[UInt8], remaining: Int = 2) raises:
    var marks = len(book.marks)
    var placements = len(book.placements)
    var cursor = book.cursor
    var rev = book.revision
    var bytes = book.visibility_bytes
    var failed = False
    try:
        _ = base.read_block(book,data,remaining)
    except:
        failed = True
    assert failed and len(book.marks) == marks and len(book.placements) == placements
    assert book.cursor == cursor and book.revision == rev and book.visibility_bytes == bytes
    assert len(book.layers[0].slots) == marks


def atomic() raises:
    var source = Studio()
    source.append_mark(dot(1))
    source.append_mark(dot(2))
    assert source.move_marks([0],2.25,-4.125)
    var writer = base.CopyCursor()
    writer.slot = 0
    var data = writer.next_block(source)
    var second = base.BLOCK_HEADER+1+16+ink_wire.HEADER+12
    assert data[3] == base.TRANSLATED and data[second] == base.AT_ORIGIN
    var book = Studio()
    book.append_mark(dot(0))
    for n in range(len(data)):
        var short = data.copy()
        while len(short) > n:
            _ = short.pop()
        reject(book,short)
    reject(book,data,1)
    for i in [3,second,second+1,second+2,second+3]:
        var bad = data.copy()
        bad[i] = 0xff
        reject(book,bad)
    for i in [4,12]:
        var bad = data.copy()
        var huge = ink_wire._bits(1.1e10)
        for j in range(8):
            bad[i+j] = UInt8((huge >> UInt64(8*j)) & 255)
        reject(book,bad)
    for n in [0,1,3,257]:
        var bad = data.copy()
        bad[1] = UInt8(n & 255)
        bad[2] = UInt8(n >> 8)
        reject(book,bad,257)
    var duplicate = data.copy()
    for byte in data:
        duplicate.append(byte)
    reject(book,duplicate)
    assert base.read_block(book,data,2) == 0
    assert book.offset(1) == Translation(2.25,-4.125)
    assert book.bounds(1) == source.bounds(0) and book.bounds(2) == source.bounds(1)


def mixed() raises:
    var source = Studio()
    assert source.change_layer(1,LayerStyle(True,False,57))
    source.append_mark(dot(1))
    source.append_mark(dot(2))
    source.append_mark(dot(3,1))
    source.append_mark(dot(4,1))
    var negative = bitcast[DType.float64](UInt64(1)<<63)
    source.marks[2].placement = 0
    source.placements.append(Placement(2,-1,Translation(negative,0)))
    var path = BezierPath()
    path.append_line(3,1)
    path.append_line(4,8)
    source.append_curve(path^,PAINT,4,0)
    # Older archive fills can be collinear and need to survive a copy.
    var points: List[InkVertex] = [InkVertex(0,0,1),InkVertex(1,1,3.125),InkVertex(2,2,2.1)]
    source.append_mark(Mark(points^,PAINT,0,True))
    source.marks[1].hidden = True
    source.finish_erase([1])
    assert source.change_layer(1,LayerStyle(False,True,57))
    source.current_layer = 0
    var dest = Studio()
    var journal = recovery.Recovery()
    journal.has_header = True
    journal.apply(dest,base.manifest(source))
    assert journal.base_remaining == 5
    var old: List[UInt8] = [base.BLOCK,1,0]
    _put(old,0,8)
    _put_float(old,0)
    _put_float(old,0)
    append_mark_frame(old,source.marks[0])
    journal.apply(dest,old^)
    var writer = base.CopyCursor()
    writer.slot = 1
    var group = writer.next_block(source)
    assert group[0] == base.PACKED_BLOCK and group[1] == 2 and writer.slot == 4
    journal.apply(dest,group.copy())
    var path_record = writer.next_block(source)
    assert path_record[0] == base.PEN and writer.slot == 5
    journal.apply(dest,path_record^)
    var fill = writer.next_block(source)
    journal.apply(dest,fill.copy())
    assert journal.base_remaining == 0 and len(dest.marks) == 5
    assert dest.cursor == 0 and not dest.can_redo() and dest.current_layer == 0
    assert dest.layers[1].style == LayerStyle(False,True,57)
    assert dest.marks[1].layer == 1 and dest.marks[1].points[0].x == 3
    assert dest.marks[2].layer == 1 and dest.marks[2].points[0].x == 4
    assert len(dest.placements) == 1 and ink_wire._bits(dest.offset(1).x) == UInt64(1)<<63
    assert dest.marks[3].curve == 0 and dest.marks[4].filled
    writer.slot = 1
    assert writer.next_block(dest) == group
    writer.slot = 4
    assert writer.next_block(dest) == fill
    journal.apply(dest,encode_mark(dot(99)))
    journal.apply(dest,[recovery.UNDO_RECORD])
    assert len(dest.marks) == 5 and dest.cursor == 0
    journal.apply(dest,[recovery.REDO_RECORD])
    assert len(dest.marks) == 6 and dest.cursor == 1


def limits() raises:
    var source = Studio()
    for i in range(base.BLOCK_MARKS+1):
        source.append_mark(dot(i))
    var writer = base.CopyCursor()
    writer.slot = 0
    var data = writer.next_block(source)
    assert writer.slot == base.BLOCK_MARKS and data[1] == 0 and data[2] == 1
    var dest = Studio()
    assert base.read_block(dest,data,base.BLOCK_MARKS+1) == 1
    var points = List[InkVertex](capacity=base.MAX_COPY_POINTS+1)
    for i in range(base.MAX_COPY_POINTS):
        points.append(InkVertex(2.1,3.1,1.1+Float64(i%2)))
    source.append_mark(Mark(points^,PAINT))
    source.append_mark(dot(50))
    var small = writer.next_block(source)
    assert small[1] == 1 and writer.slot == base.BLOCK_MARKS+1
    var huge = writer.next_block(source)
    assert huge[1] == 1 and base.BLOCK_TARGET < len(huge) <= base.MAX_RECORD_BYTES
    assert len(huge) == base.BLOCK_HEADER+1+ink_wire.HEADER+24*base.MAX_COPY_POINTS
    assert base.read_block(dest,huge,2) == 1
    assert len(dest.marks[base.BLOCK_MARKS].points) == base.MAX_COPY_POINTS
    assert writer.next_block(source)[1] == 1 and writer.slot == len(source.marks)
    writer.slot = base.BLOCK_MARKS
    assert writer.next_block(dest) == huge
    huge[1] = 2
    reject(dest,huge)
    huge[1] = 1
    for i in range(4):
        huge[base.BLOCK_HEADER+1+7+i] = UInt8(((base.MAX_COPY_POINTS+1) >> (8*i)) & 255)
    reject(dest,huge)
    source.marks[base.BLOCK_MARKS+1].points.append(InkVertex(0,0,1))
    writer.slot = base.BLOCK_MARKS+1
    var failed = False
    try:
        _ = writer.next_block(source)
    except:
        failed = True
    assert failed and writer.slot == base.BLOCK_MARKS+1
    var empty = Studio()
    empty.append_mark(dot(1))
    empty.marks[0].hidden = True
    empty.finish_erase([0])
    writer.slot = 0
    assert len(writer.next_block(empty)) == 0 and writer.slot == 1


def main() raises:
    atomic()
    mixed()
    limits()
    print("Packed copies, atomic rejection, layer state, mixed replay and legacy limits passed")
