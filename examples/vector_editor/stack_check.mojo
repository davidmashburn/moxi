"""Independent adjacent-swap oracle, cache coherence and history branches."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.studio import Studio, Mark, LayerStyle
from moxi_vector.stacking import Depth, STACK_LIMIT, STACK_HISTORY_WORDS
from moxi_vector.ink import InkVertex
from recovery import Recovery
import stack_wire


def dot(mut book: Studio, i: Int, layer: Int = 0):
    var points = List[InkVertex]()
    points.append(InkVertex(Float64(i*20),100,4))
    book.append_mark(Mark(points^,UInt32(i),layer))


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


def verify(book: Studio, expected: List[Int]):
    for i in range(len(expected)):
        assert Int(book.marks[i].color) == expected[i]
        assert book.layers[0].slots[i] == i
        assert book.layers[0].visibility.cached_bounds(i).x0 == book.bounds(i).x0
        assert book.layers[0].visibility.block_overlaps(i//32,book.bounds(i))


def exhaustive(n: Int, hidden: Int) raises:
    var original = List[Int]()
    var book = Studio()
    var hits = List[Int]()
    var visible = List[Int]()
    for i in range(n):
        dot(book,i)
        original.append(i)
        if (hidden>>i)&1:
            book.marks[i].hidden = True
            hits.append(i)
        else:
            visible.append(i)
    book.finish_erase(hits)
    for mask in range(1,1<<n):
        if mask & hidden:
            continue
        var slots = List[Int]()
        for i in range(n):
            if (mask>>i)&1:
                slots.append(i)
        for mode in range(4):
            var depth = Depth(mode)
            var expected = original.copy()
            var toward_back = depth == Depth.LOWER or depth == Depth.BACK
            var repeat = depth == Depth.FRONT or depth == Depth.BACK
            for _ in range(n if repeat else 1):
                for j in range(1,len(visible)):
                    var i = visible[j] if toward_back else visible[len(visible)-1-j]
                    var other = visible[j-1] if toward_back else visible[len(visible)-j]
                    if (mask>>expected[i])&1 and not ((mask>>expected[other])&1):
                        var current = expected[i]
                        expected[i] = expected[other]
                        expected[other] = current
            var previous = book.revision
            var output = slots.copy()
            var changed = book.restack(output,depth)
            assert changed == (expected != original)
            assert book.revision == previous+UInt64(1 if changed else 0)
            verify(book,expected)
            for i in range(len(output)):
                assert expected[output[i]] == slots[i]
            if changed:
                book.undo()
                verify(book,original)
                book.redo()
                verify(book,expected)
                book.undo()
                assert book.stack_cost == 0


def main() raises:
    exhaustive(8,0)
    for hidden in range(64):
        exhaustive(6,hidden)
    var book = Studio()
    dot(book,0)
    assert book.change_layer(1,LayerStyle(True,False,100))
    dot(book,1,1)
    book.current_layer = 0
    dot(book,2)
    var path = BezierPath()
    path.append_line(10,50)
    path.append_line(35,50)
    book.append_curve(path^,3,4,0)
    dot(book,4)
    var slots: List[Int] = [3]
    assert book.move_marks(slots,150,35)
    var hits: List[Int] = [2]
    book.marks[2].hidden = True
    book.finish_erase(hits)
    var record = stack_wire.encode(slots,Depth.LOWER)
    var storage = Int(book.marks[0].points.unsafe_ptr())
    var old_bounds = book.bounds(3)
    book.layers[0].visibility.truncate(2)
    var generation = book.layers[0].visibility.generation()
    assert book.restack(slots,Depth.LOWER)
    assert slots[0] == 0 and book.marks[0].curve == 0 and book.offset(0).x == 150
    assert book.marks[1].color == 1 and book.marks[2].hidden
    assert Int(book.marks[3].points.unsafe_ptr()) == storage
    assert book.layers[0].visibility.cached_bounds(0).overlaps(old_bounds)
    assert book.layers[0].visibility.generation() > generation
    assert book.restack(slots,Depth.FRONT) and slots[0] == 4
    assert book.move_marks(slots,8,6)
    assert book.offset(4).x == 158
    for _ in range(3):
        book.undo()
    assert book.offset(3).x == 150 and book.marks[3].curve == 0
    for _ in range(3):
        book.redo()
    assert book.offset(4).x == 158
    for _ in range(3):
        book.undo()
    book.current_layer = 1
    var bad = record.copy()
    bad[1] = 4
    reject(book,bad^)
    bad = record.copy()
    _ = bad.pop()
    reject(book,bad^)
    var wrong: List[Int] = [0,1]
    reject(book,stack_wire.encode(wrong,Depth.FRONT))
    wrong[1] = 2
    reject(book,stack_wire.encode(wrong,Depth.FRONT))
    wrong[1] = 0
    reject(book,stack_wire.encode(wrong,Depth.FRONT))
    book.stack_cost = STACK_HISTORY_WORDS
    reject(book,record.copy())
    book.stack_cost = 0
    book.layers[0].style.locked = True
    reject(book,record.copy())
    book.layers[0].style.locked = False
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,record.copy())
    assert not book.can_redo() and book.current_layer == 0 and book.marks[0].curve == 0
    for _ in range(5):
        book.undo()
    assert len(book.marks) == 3 and not book.marks[2].hidden and book.curve_knots_used == 0
    dot(book,9)
    assert len(book.curves) == 0 and not book.can_redo() and not len(book.stacks)

    var large = Studio()
    for i in range(STACK_LIMIT):
        dot(large,i)
    var one: List[Int] = [0]
    var start = perf_counter_ns()
    assert large.restack(one,Depth.FRONT)
    var elapsed = perf_counter_ns()-start
    assert one[0] == STACK_LIMIT-1
    assert large.stack_cost == STACK_LIMIT+16
    for i in range(STACK_LIMIT):
        assert Int(large.marks[i].color) == (i+1)%STACK_LIMIT
        assert large.layers[0].visibility.cached_bounds(i).x0 == large.bounds(i).x0
        assert large.layers[0].visibility.block_overlaps(i//32,large.bounds(i))
    large.undo()
    dot(large,STACK_LIMIT)
    one[0] = 0
    reject(large,stack_wire.encode(one,Depth.FRONT))
    assert large.restack(one,Depth.RAISE) and one[0] == 1
    large.undo()
    for i in range(STACK_LIMIT+1,STACK_LIMIT+8):
        dot(large,i)
    var end = STACK_LIMIT+7
    var erased: List[Int] = [1,3,end-2]
    for i in erased:
        large.marks[i].hidden = True
    large.finish_erase(erased)
    var sparse: List[Int] = [0,2,end-3,end]
    var raised: List[Int] = [2,4,end-1,end]
    var home = sparse.copy()
    var replay = stack_wire.encode(home,Depth.RAISE)
    reject(large,stack_wire.encode(home,Depth.FRONT))
    reject(large,stack_wire.encode(home,Depth.BACK))
    assert large.restack(sparse,Depth.RAISE) and sparse == raised
    assert large.stack_cost == 5+16
    for i in range(len(sparse)):
        assert Int(large.marks[sparse[i]].color) == home[i]
    for i in erased:
        assert large.marks[i].hidden and Int(large.marks[i].color) == i
    large.undo()
    assert large.stack_cost == 0
    large.redo()
    assert large.restack(sparse,Depth.LOWER)
    # The trailing selection now joins its predecessor in one visible run.
    var lowered: List[Int] = [0,2,end-3,end-1]
    assert sparse == lowered
    for i in range(len(sparse)):
        assert Int(large.marks[sparse[i]].color) == home[i]
    large.undo()
    large.undo()
    cold.apply(large,replay^)
    for i in range(len(raised)):
        var pos = raised[i]
        assert Int(large.marks[pos].color) == home[i]
        assert large.layers[0].visibility.cached_bounds(pos) == large.bounds(pos)
        assert large.layers[0].visibility.block_overlaps(pos//32,large.bounds(pos))
    large.undo()
    large.undo()
    # Selected rows and inspected hidden rows still share one work limit.
    var gap = List[Int]()
    for i in range(1,STACK_LIMIT-1):
        gap.append(i)
        large.marks[i].hidden = True
    large.finish_erase(gap)
    one[0] = 0
    assert large.restack(one,Depth.RAISE) and one[0] == STACK_LIMIT-1
    large.undo()
    var extra: List[Int] = [STACK_LIMIT-1]
    large.marks[STACK_LIMIT-1].hidden = True
    large.finish_erase(extra)
    one[0] = 0
    reject(large,stack_wire.encode(one,Depth.RAISE))
    assert large.marks[0].color == 0 and large.stack_cost == 0
    print("stack passed 3680 cases, sparse recovery and limits, 65536 positions ns",elapsed)
