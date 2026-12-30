"""Underpainting, in-place rotation, prefix culling and cold replay."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, LayerStyle, Mark
from moxi_vector.stacking import STACK_LIMIT
from moxi_vector.symmetry import Mirror
from recovery import Recovery
import symmetry_wire


def add(mut s: Studio, k: Int, layer: Int = 0):
    s.append_mark(Mark([InkVertex(Float64(20*k),250,6)],UInt32(100+k),layer))


def batch(n: Int) -> Studio:
    var source = Studio()
    for i in range(n):
        add(source,i+200000)
    return source^


def verify(book: Studio, n: Int, k: Int):
    assert len(book.marks) == n+k
    ref layer = book.layers[0]
    for i in range(n+k):
        var identity = i+200000 if i < k else i-k
        assert Int(book.marks[i].color) == 100+identity
        assert layer.slots[i] == i and book.marks[i].points[0].x == Float64(identity*20)
        if i < layer.visibility.count():
            var bounds = book.bounds(i)
            assert layer.visibility.prefix_overlaps(bounds)
            assert layer.visibility.cached_bounds(i).overlaps(bounds)
            assert layer.visibility.block_overlaps(i//32,bounds)


def main() raises:
    for n in range(71):
        var book = Studio()
        for i in range(n):
            add(book,i)
        for k in range(1,5):
            book.append_group(batch(k),0,True)
            verify(book,n,k)
            book.undo()
            verify(book,n,0)
            book.redo()
            verify(book,n,k)
            book.undo()
            assert len(book.undone) == k and len(book.stacks) == 0
    var partial = Studio()
    for i in range(40):
        add(partial,i)
    partial.layers[0].visibility.truncate(31)
    partial.append_group(batch(4),0,True)
    verify(partial,40,4)
    partial.undo()
    verify(partial,40,0)
    var replay = Recovery()
    replay.has_header = True
    var s = Studio()
    add(s,0)
    assert s.change_layer(1,LayerStyle(True,False,42))
    add(s,1,1)
    add(s,2)
    add(s,3,1)
    var hidden: List[Int] = [1]
    s.marks[1].hidden = True
    s.finish_erase(hidden)
    var path = BezierPath()
    path.append_line(40,45)
    path.append_line(50,60)
    var author = Studio()
    author.append_curve(path^,0x11223388,5,0)
    var data = symmetry_wire.encode(author,Mirror.BOTH,1,500,450,True)
    replay.apply(s,data^)
    for _ in range(2):
        assert len(s.marks) == 8 and s.marks[6].hidden and s.marks[7].color == 103
        assert s.marks[0].color == 100 and s.marks[2].color == 102 and s.layers[1].erased == 1
        for i in range(4):
            assert Int(s.marks[s.layers[1].slots[i]].curve) == i
        s.undo()
        assert s.marks[1].hidden and len(s.marks) == 4 and s.curve_knots_used == 0
        s.redo()
    s.undo()
    replay.apply(s,symmetry_wire.encode(batch(1),Mirror.OFF,1,500,450,True))
    assert not s.can_redo() and len(s.curves) == 0 and s.marks[1].color == 200100
    assert s.marks[3].hidden and s.marks[4].color == 103
    var long = Studio()
    var points = List[InkVertex]()
    for i in range(600000):
        points.append(InkVertex(Float64(i),120,4))
    long.append_mark(Mark(points^,0x445566ff,0))
    var raw = symmetry_wire.encode(long,Mirror.OFF,1,500,450,True)
    assert len(raw) == 600000*24+16+symmetry_wire.HEADER
    replay.apply(s,raw^)
    assert len(s.marks[1].points) == 600000 and s.marks[3].color == 200100
    s.undo()
    assert s.marks[1].color == 200100
    s.redo()
    assert s.marks[1].points[599999].x == 599999
    var full = Studio()
    for i in range(STACK_LIMIT):
        add(full,i)
    var group = batch(4)
    var start = perf_counter_ns()
    full.append_group(group^,0,True)
    var elapsed = perf_counter_ns()-start
    verify(full,STACK_LIMIT,4)
    var revision = full.revision
    var rejected = False
    try:
        full.append_group(batch(1),0,True)
    except:
        rejected = True
    assert rejected and revision == full.revision
    full.undo()
    verify(full,STACK_LIMIT,0)
    print("Behind rotation, 284 sizes, clipped cache, interleaving, replay and undo passed")
    print("Insert four behind 65536 marks ns",elapsed)
