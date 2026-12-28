"""Pressure trimming, layer order, compact replay and atomic refusal."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, LayerStyle, Mark, GEOMETRY_HISTORY_BYTES
from moxi_vector.stacking import Depth
from moxi_vector.trim import Span, project_ink
from moxi_vector.widths import WIDTH_LIMIT
from recovery import Recovery
import trim_wire


def fixture() -> Studio:
    var book = Studio()
    var samples = List[InkVertex]()
    for x in [0,10,10,20,30]:
        samples.append(InkVertex(Float64(x),120,Float64(x+2)))
    book.append_mark(Mark(samples^,0xFEA05088))
    return book^


def denied(mut book: Studio, var record: List[UInt8]) raises:
    var revision = book.revision
    var redo = book.can_redo()
    var failed = False
    var cold = Recovery()
    cold.has_header = True
    try:
        cold.apply(book,record^)
    except:
        failed = True
    assert failed and revision == book.revision and redo == book.can_redo()


def caches(book: Studio):
    for layer in range(len(book.layers)):
        ref row = book.layers[layer]
        for pos in range(len(row.slots)):
            var slot = row.slots[pos]
            assert book.marks[slot].layer == layer
            var box = book.bounds(slot)
            assert box.x0 == row.visibility.cached_bounds(pos).x0
            assert box.x1 == row.visibility.cached_bounds(pos).x1
            assert row.visibility.block_overlaps(pos//32,box)


def main() raises:
    var book = fixture()
    ref points = book.marks[0].points
    assert project_ink(points,5,131,2) == 0.5
    assert project_ink(points,5,132,2) < 0
    assert project_ink(points,10,120,1) == 1
    assert project_ink(points,22.5,120,1) == 3.25
    var span = Span(0.5,3.25,False)
    var record = trim_wire.encode(0,span)
    assert len(record) == 22
    var bad = record.copy()
    bad[5] = 2
    denied(book,bad^)
    bad = record.copy()
    _ = bad.pop()
    denied(book,bad^)
    denied(book,trim_wire.encode(1,span))
    denied(book,trim_wire.encode(0,Span(0,4,False)))
    denied(book,trim_wire.encode(0,Span(1,2,False)))
    denied(book,trim_wire.encode(0,Span(3,2,True)))
    denied(book,trim_wire.encode(0,Span(0,5,False)))
    book.layers[0].style.locked = True
    denied(book,record.copy())
    book.layers[0].style.locked = False
    book.geometry_bytes = GEOMETRY_HISTORY_BYTES
    denied(book,record.copy())
    book.geometry_bytes = 0
    var original = Int(book.marks[0].points.unsafe_ptr())
    book.trim_stroke(0,Span(0.5,3.25,True))
    assert len(book.marks) == 1 and len(book.marks[0].points) == 5
    assert book.marks[0].points[0].width == 7 and book.marks[0].points[4].width == 24.5
    book.undo()
    assert Int(book.marks[0].points.unsafe_ptr()) == original
    book.trim_stroke(0,Span(0,3,False))
    assert len(book.marks) == 1 and len(book.marks[0].points) == 2
    assert book.marks[0].points[0].x == 20
    book.undo()
    book.trim_stroke(0,Span(1,4,False))
    assert len(book.marks) == 1 and book.marks[0].points[1].x == 10
    book.undo()
    book.trim_stroke(0,span)
    assert len(book.marks) == 2 and book.marks[1].points[0].width == 24.5
    book.undo()
    assert book.change_layer(1,LayerStyle(True,False,100))
    for i in range(1,80):
        var dot: List[InkVertex] = [InkVertex(Float64(100*i),10,4)]
        book.append_mark(Mark(dot^,UInt32(i),i%2))
    book.current_layer = 0
    var slots: List[Int] = [0]
    assert book.move_marks(slots,40000,100)
    var erased: List[Int] = [4]
    book.marks[4].hidden = True
    book.finish_erase(erased)
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,record.copy())
    for _ in range(3):
        assert len(book.marks) == 81 and book.marks[6].hidden
        assert book.marks[2].color == 0xFEA05088 and book.marks[0].color == 0xFEA05088
        assert book.marks[2].points[0].x == 22.5 and book.marks[0].points[1].x == 5
        assert book.offset(0).x == 40000 and book.offset(2) == book.offset(0)
        for i in range(1,81):
            if i != 2:
                assert Int(book.marks[i].color) == (i if i%2 else i-2)
        caches(book)
        var tail: List[Int] = [2]
        assert book.move_marks(tail,5,15)
        assert book.offset(2).x == 40005 and book.offset(0).x == 40000
        assert book.restack(tail,Depth.FRONT)
        book.undo()
        book.undo()
        book.undo()
        assert Int(book.marks[0].points.unsafe_ptr()) == original
        assert len(book.marks) == 80 and book.marks[4].hidden
        assert book.stack_cost == 0 and book.geometry_bytes == 0
        caches(book)
        denied(book,trim_wire.encode(0,Span(0,0,True)))
        book.redo()
    book.undo()
    book.trim_stroke(0,Span(0.5,3.25,True))
    assert not book.can_redo() and not len(book.stacks) and not len(book.undone)
    book.undo()
    assert Int(book.marks[0].points.unsafe_ptr()) == original
    var full = Studio()
    var vertices = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT):
        vertices.append(InkVertex(Float64(i),10,3))
    full.append_mark(Mark(vertices^,0xFF220088))
    var start = perf_counter_ns()
    var lo = project_ink(full.marks[0].points,15000.25,10,1)
    var hi = project_ink(full.marks[0].points,15003.5,10,1)
    full.trim_stroke(0,Span(lo,hi,False))
    var elapsed = perf_counter_ns()-start
    assert len(full.marks[0].points) == 15002 and len(full.marks[1].points) == WIDTH_LIMIT-15003
    print("Pressure span, taps, width, paint order, replay, bounds, undo and refusal passed")
    print("32768 samples, two projections and split ns",elapsed,"history bytes",full.geometry_bytes)
