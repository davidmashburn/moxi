"""Layer transfers preserve ownership, paint order, history and compact counts."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.studio import Studio, Mark, LayerStyle, MAX_DRAWING_MARKS, MAX_LAYERS
from moxi_vector.stacking import Depth, STACK_LIMIT
from moxi_vector.ink import InkVertex
from recovery import Recovery
import base
import stack_wire


def dot(mut book: Studio, i: Int, layer: Int = 0):
    var points = List[InkVertex]()
    points.append(InkVertex(Float64(i),100,4))
    book.append_mark(Mark(points^,UInt32(i*256+255),layer))


def reject(mut book: Studio, var data: List[UInt8]) raises:
    var revision = book.revision
    var redo = book.can_redo()
    var layer = book.current_layer
    var failed = False
    var cold = Recovery()
    cold.has_header = True
    try:
        cold.apply(book,data^)
    except:
        failed = True
    assert failed and book.revision == revision and book.can_redo() == redo and book.current_layer == layer


def check(book: Studio, expected: Int) raises:
    assert len(book.marks)-book.hidden_count == expected
    var other = Studio()
    assert base.read_manifest(other,base.manifest(book)) == expected
    var live = 0
    var bytes = 0
    for layer in range(len(book.layers)):
        ref group = book.layers[layer]
        bytes += group.visibility.retained_bytes()
        var previous = -1
        var erased = 0
        for i in range(len(group.slots)):
            var slot = group.slots[i]
            assert slot > previous and book.marks[slot].layer == layer
            previous = slot
            if book.marks[slot].hidden:
                erased += 1
            else:
                live += 1
                if i < group.visibility.count():
                    assert group.visibility.cached_bounds(i).contains(book.bounds(slot))
        assert group.erased == erased
    assert live == expected and bytes == book.visibility_bytes


def main() raises:
    var book = Studio()
    var plain = LayerStyle(True,False,100)
    dot(book,1)
    assert book.change_layer(1,LayerStyle(True,False,45))
    dot(book,2,1)
    dot(book,3)
    var path = BezierPath()
    path.append_line(10,50)
    path.append_line(35,50)
    book.append_curve(path^,0x456789FF,4,0)
    dot(book,4)
    book.current_layer = 0
    var hits: List[Int] = [2]
    book.marks[2].hidden = True
    book.finish_erase(hits)
    var selection: List[Int] = [0,3]
    assert book.move_marks(selection,150,35)
    var vertex = Int(book.marks[0].points.unsafe_ptr())
    var first = book.bounds(0)
    var second = book.bounds(3)
    var journal = Recovery()
    journal.has_header = True
    var record = stack_wire.transfer(selection,1)
    var initial = book.curve_samples_used
    book.transfer(selection,1)
    assert selection[0] == 5 and selection[1] == 6 and book.current_layer == 1
    assert book.marks[0].hidden and book.marks[3].hidden and len(book.marks[0].points) == 0
    assert Int(book.marks[5].points.unsafe_ptr()) == vertex and book.marks[6].curve == 0
    assert book.bounds(5) == first and book.bounds(6) == second and book.curve_samples_used == initial
    check(book,4)
    assert book.restack(selection,Depth.BACK)
    check(book,4)
    book.undo()
    book.undo()
    assert book.current_layer == 0 and book.bounds(3) == second and book.bounds(0) == first
    check(book,4)
    reject(book,stack_wire.transfer([0,3],0))
    reject(book,stack_wire.transfer([1,3],2))
    reject(book,stack_wire.transfer([0,2],2))
    reject(book,stack_wire.transfer([3,0],1))
    reject(book,stack_wire.transfer([0,0],1))
    reject(book,stack_wire.transfer([0,5],1))
    reject(book,stack_wire.transfer([0,3],3))
    reject(book,stack_wire.transfer([],1))
    var corrupt = record.copy()
    _ = corrupt.pop()
    reject(book,corrupt^)
    book.current_layer = 1
    journal.apply(book,record.copy())
    assert not book.can_redo() and len(book.transfers) == 1
    assert book.move_layer(0,1)
    selection = [5,6]
    book.transfer(selection,2)
    assert book.current_layer == 2 and book.order.at(2) == 2 and book.layers[2].style == plain
    assert Int(book.marks[7].points.unsafe_ptr()) == vertex
    check(book,4)
    book.undo()
    assert len(book.layers) == 2 and book.current_layer == 1
    check(book,4)
    book.redo()
    book.release_visibility()
    book.undo()
    book.undo()
    book.undo()
    check(book,4)
    assert book.transfer_cursor == 0 and Int(book.marks[0].points.unsafe_ptr()) == vertex
    book.undo()
    book.undo()
    check(book,5)
    for _ in range(5):
        book.redo()
    check(book,4)
    assert book.current_layer == 2 and book.bounds(7) == first and book.bounds(8) == second
    for _ in range(3):
        book.undo()
    assert book.change_layer(1,LayerStyle(False,False,100))
    reject(book,record.copy())
    assert book.change_layer(1,LayerStyle(True,True,100))
    reject(book,record.copy())
    assert book.change_layer(1,plain)
    assert book.change_layer(0,LayerStyle(True,True,100))
    reject(book,record.copy())
    assert book.change_layer(0,plain)
    for i in range(2,MAX_LAYERS):
        assert book.change_layer(i,plain)
    reject(book,stack_wire.transfer([0],MAX_LAYERS))
    assert len(book.transfers) == 0
    print("Layer transfer ownership, placement, erase, copy manifest, replay and branching passed")
    if len(argv()) > 1 and argv()[1] == "--many":
        var many = Studio()
        for i in range(1000000):
            dot(many,i)
        var sparse: List[Int] = [0,999999]
        var start = perf_counter_ns()
        many.transfer(sparse,1)
        var elapsed = perf_counter_ns()-start
        many.undo()
        var batch = List[Int]()
        for i in range(MAX_DRAWING_MARKS-1000000):
            batch.append(i*20)
        start = perf_counter_ns()
        many.transfer(batch,1)
        var dense = perf_counter_ns()-start
        reject(many,stack_wire.transfer([1],1))
        assert many.visible_count() == 1000000
        many.undo()
        assert len(many.marks) == 1000000 and many.visible_count() == 1000000
        print("1M marks transfer two ns",elapsed,"and",len(batch),"ns",dense)
