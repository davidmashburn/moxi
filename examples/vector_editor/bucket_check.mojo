"""Planar line art, bounded paint choices, history and recovery."""
import replica
from bucket import Bucket
from moxi_vector.studio import Studio, Mark, Layer, LayerStyle
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.cells import Boundaries, Cells, SEGMENTS
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.cell_sweep import sweep_cells
from moxi_vector.cell_fit import BoundaryFit
from moxi_vector.faces import Faces
from bucket_panel import BucketPanel
from moxi_vector.bezier import BezierPath, BezierHitState, bezier_hit


def line(mut g: Boundaries, x: Float64, y: Float64, u: Float64, v: Float64) raises:
    g.add([InkVertex(x,y,1),InkVertex(u,v,2)])


def box(mut g: Boundaries, lo: Float64, hi: Float64) raises:
    g.add([InkVertex(lo,lo,1),InkVertex(lo,hi,1),InkVertex(hi,hi,1),InkVertex(hi,lo,1)],True)


def grid(n: Int, reverse: Bool) raises -> Boundaries:
    var g = Boundaries()
    var stop = Float64(n)*10+1
    for i in range(n+1):
        var s = Float64(i)*10
        if reverse:
            line(g,s,stop,s,-1)
            line(g,stop,s,-1,s)
        else:
            line(g,-1,s,stop,s)
            line(g,s,-1,s,stop)
    return g^


def sweep(c: Cells, x: Float64, y: Float64, u: Float64, v: Float64) raises -> UInt64:
    var fit = BoundaryFit(1)
    var p = InkVertex(x,y,0)
    var q = InkVertex(u,v,0)
    var mask = sweep_cells(c,fit,p,q)
    assert sweep_cells(c,fit,q,p) == mask
    return mask


def at(c: Cells, x: Float64, y: Float64) -> UInt64:
    var i = c.hit(x,y)
    assert i >= 0
    return Faces.bit(i)


def grid_crossings() raises:
    # Crossing the full width of an 8x8 grid. Compute the expected mask
    # independently by clipping a linear y range to each open column.
    var grid8 = Cells(grid(8,False))
    var ids = List[UInt64]()
    for i in range(8):
        for j in range(8):
            ids.append(at(grid8,Float64(i*10+5),Float64(j*10+5)))
    for a in range(-1,18):
        for b in range(-1,18):
            var mask: UInt64 = 0
            for i in range(8):
                # Keep ordinates in eighths of a five-unit step.
                var lo = (8-i)*a+i*b
                var hi = lo+b-a
                for j in range(8):
                    if max(lo,hi) > j*16 and min(lo,hi) < (j+1)*16:
                        mask |= ids[i*8+j]
            assert sweep(grid8,0,Float64(5*a),80,Float64(5*b)) == mask


def check_intervals() raises:
    for rev in range(2):
        var c = Cells(grid(2,rev == 1))
        assert sweep(c,-1,5,21,5) == (at(c,5,5)|at(c,15,5))
        assert sweep(c,5,5,15,15) == (at(c,5,5)|at(c,15,15))
        assert not sweep(c,-1,10,21,10)
        assert not sweep(c,-1,1,1,-1)
        assert not sweep(c,10,0,10,10)
        assert not sweep(c,3,3,3,3)
        assert sweep(c,10,10,20,20) == at(c,15,15)
    var g = Boundaries()
    box(g,0,100)
    line(g,0,17,100,54)
    var halves = Cells(g)
    assert not sweep(halves,0,17,100,54)
    assert sweep(halves,0,17,100,55) == at(halves,50,70)
    var thin = Boundaries()
    box(thin,0,100)
    line(thin,10,0,10,100)
    line(thin,10.001,0,10.001,100)
    var strips = Cells(thin)
    assert sweep(strips,-10000,1,10000,1) == 7
    var curve = BezierPath()
    curve.append_line(0,0)
    curve.append_cubic(30,0.1,70,0.1,100,0)
    var fit = BoundaryFit(1)
    fit.path(curve,0,0)
    fit.ink([InkVertex(100,0,0),InkVertex(100,100,0),InkVertex(0,100,0),InkVertex(0,0,0)],0,0)
    var c = Cells(fit.resolve())
    assert c.hit(50,0.08) == 0 and fit.uncertain(50,0.08)
    assert not sweep_cells(c,fit,InkVertex(48,0.08,0),InkVertex(52,0.08,0))
    assert sweep_cells(c,fit,InkVertex(20,1,0),InkVertex(80,1,0)) == 1


def check_gesture(book: Studio, slots: List[Int]) raises:
    var w = BucketPanel(book,slots,1)
    comptime RED = UInt32(0xD24E39FF)
    comptime BLUE = UInt32(0x3463D8FF)
    w.color = RED
    # Move three screen points down the first column, then right across
    # the last row. A chord from press to release cuts the wrong cells.
    var bend = BucketPanel(book,slots,0.1)
    bend.color = RED
    assert not bend.sample(InkSample(8,105,195),True,True,False,False)
    assert not bend.sample(InkSample(8,105,225),True,False,False,False)
    assert not len(bend.tool.batch.marks)
    assert bend.sample(InkSample(8,155,225),True,False,True,False)
    assert len(bend.tool.batch.marks) == 5
    for row in range(3):
        for col in range(3):
            var cell = bend.tool.graph.hit(105+Float64(col)*10,205+Float64(row)*10)
            assert bend.tool.colors[cell] == (RED if col == 0 or row == 2 else 0)
    # Four-point wobble still taps only the release cell.
    assert not w.sample(InkSample(3,109,205),False,True,False,False)
    assert w.sample(InkSample(3,113,205),False,False,True,False)
    var first = w.tool.graph.hit(115,205)
    assert w.tool.colors[first] == RED and len(w.tool.batch.marks) == 1
    w.color = BLUE
    assert not w.sample(InkSample(4,99,205),False,True,False,False)
    assert w.sample(InkSample(4,131,205),False,False,False,False)
    assert len(w.tool.batch.marks) == 3 and w.tool.colors[first] == BLUE
    assert not w.sample(InkSample(4,99,205),False,False,False,False)
    assert not w.sample(InkSample(7,115,215),False,True,False,False)
    assert not w.sample(InkSample(7,115,215),False,False,True,False)
    assert w.sample(InkSample(5,99,215),True,True,False,False)
    assert len(w.tool.batch.marks) == 1 and w.tool.colors[first] == RED
    assert not w.sample(InkSample(4,99,205),False,False,True,False)
    assert w.sample(InkSample(5,131,215),True,False,False,False)
    assert len(w.tool.batch.marks) == 4
    assert w.sample(InkSample(5,131,215),True,False,True,True)
    assert not w.active and not w.prior and len(w.tool.batch.marks) == 1
    # Cross all nine panes, then cancel to restore the red tap.
    assert not w.sample(InkSample(6,105,205),True,True,False,False)
    for p in [InkSample(6,125,205),InkSample(6,125,215),InkSample(6,105,215),
              InkSample(6,105,225),InkSample(6,115,225)]:
        assert w.sample(p,True,False,False,False)
    assert len(w.tool.batch.marks) == 8 and w.active
    assert w.sample(InkSample(6,125,225),True,False,False,False)
    assert w.active and len(w.tool.batch.marks) == 9
    assert w.sample(InkSample(6,125,225),True,False,True,True)
    assert not w.active and not w.prior and len(w.tool.batch.marks) == 1
    assert not w.sample(InkSample(6,105,205),True,False,True,False)
    assert w.tool.colors[first] == RED
    w.removing = True
    assert not w.sample(InkSample(7,99,205),True,True,False,False)
    assert w.sample(InkSample(7,131,205),True,False,True,False)
    assert not w.prior and not len(w.tool.batch.marks)

    # Two disconnected pairs. Same must ignore a blank and restore both
    # groups when the pen takes over or the gesture is cancelled.
    for x in [105,125]:
        assert w.tool.paint(Float64(x),205,RED)
        assert w.tool.paint(Float64(x),215,BLUE)
    var saved = w.tool.colors.copy()
    # Recolor in place first, then add a missing pane in the same
    # gesture. Cancelling must restore both colors and compact path rows.
    var initial = replica.encode(w.tool.batch,0,True)
    var identity = w.tool.batch.marks.storage_identity()
    w.choose(0x12345680)
    assert not w.sample(InkSample(11,99,205),False,True,False,False)
    assert w.sample(InkSample(11,106,205),False,False,False,False)
    assert w.prior and not w.prior.value().batch
    assert w.tool.batch.marks.storage_identity() == identity
    var left = w.tool.graph.hit(105,205)
    assert w.tool.colors[left] == 0x12345680
    var index = 0
    for i in range(left):
        if saved[i]:
            index += 1
    assert w.tool.batch.marks[index].color == 0x12345680
    assert w.sample(InkSample(11,116,205),False,False,False,False)
    assert w.prior.value().batch and len(w.tool.batch.marks) == 5
    assert w.sample(InkSample(11,116,225),False,False,False,False)
    assert w.sample(InkSample(11,116,225),False,False,True,True)
    assert w.tool.colors == saved and w.tool.batch.marks.storage_identity() == identity
    assert initial == replica.encode(w.tool.batch,0,True)
    # With Same a replacement can merge color groups without changing
    # the saved starting colors. A pen can still take over the sweep.
    w.same = True
    w.choose(BLUE)
    assert not w.sample(InkSample(12,99,205),False,True,False,False)
    assert w.sample(InkSample(12,106,205),False,False,False,False)
    assert w.prior and not w.prior.value().batch and w.prior.value().colors == saved
    assert w.sample(InkSample(13,115,215),True,True,False,False)
    assert not w.sample(InkSample(13,115,215),True,False,True,True)
    assert initial == replica.encode(w.tool.batch,0,True)
    w.removing = True
    assert not w.sample(InkSample(8,115,215),False,True,False,False)
    assert not w.sample(InkSample(8,115,215),False,False,True,False)
    assert w.tool.colors == saved
    assert not w.sample(InkSample(8,105,205),False,True,False,False)
    assert w.sample(InkSample(8,105,215),False,False,False,False)
    assert not len(w.tool.batch.marks)
    assert w.sample(InkSample(9,125,205),True,True,False,False)
    assert w.tool.colors == saved and len(w.tool.batch.marks) == 4
    assert not w.sample(InkSample(8,105,215),False,False,True,False)
    assert w.sample(InkSample(9,125,211),True,False,False,False)
    assert not len(w.tool.batch.marks)
    assert w.sample(InkSample(9,125,215),True,False,True,True)
    assert w.tool.colors == saved and not w.prior
    w.choose(BLUE)
    assert not w.sample(InkSample(10,105,205),True,True,False,False)
    assert w.sample(InkSample(10,105,205),True,False,True,False)
    for i in range(len(saved)):
        assert w.tool.colors[i] == (BLUE if saved[i] else 0)


def check_full_history(mut batch: Studio) raises:
    # The last bottom-insertion tag sits next to the first tail append.
    # Insert into a layer interleaved with another one, then branch.
    var book = Studio()
    book.layers.append(Layer(LayerStyle(True,False,100)))
    for i in range(4):
        book.append_mark(Mark([InkVertex(2,3,1)],0x202300FF+UInt32(i)*256,i%2))
    for first in range(2):
        var data = replica.encode(batch,0,True,first)
        var short = data.copy()
        _ = short.pop()
        var refused = False
        try:
            replica.decode(book,short,True)
        except:
            refused = True
        assert refused and len(book.marks) == 4
        replica.decode(book,data,True)
        assert not book.can_redo()
        for _ in range(2):
            assert len(book.marks) == 68 and len(book.curves) == 64
            assert book.marks[1].color == 0x202301FF and book.marks[3].color == 0x202303FF
            for i in range(64):
                var slot = book.layers[0].slots[first+i]
                assert book.marks[slot].filled and Int(book.marks[slot].curve) == i
            assert book.marks[book.layers[0].slots[65]].color == 0x202302FF
            book.undo()
            assert len(book.marks) == 4 and len(book.curves) == 64 and book.can_redo()
            for i in range(4):
                assert book.marks[i].color == 0x202300FF+UInt32(i)*256
            book.redo()
        book.undo()
    var empty = Studio()
    replica.decode(empty,replica.encode(batch,0,True),True)
    assert len(empty.marks) == 64 and empty.marks[63].filled
    empty.undo()
    assert not len(empty.marks) and empty.can_redo()
    empty.redo()
    assert len(empty.marks) == 64 and empty.marks[63].filled
    batch.append_mark(Mark([InkVertex(2,3,1)],0x202304FF))
    for first in range(2):
        var excess = replica.encode(batch,0,True,first)
        var refused = False
        try:
            replica.decode(book,excess,True)
        except:
            refused = True
        assert refused and len(book.marks) == 4 and book.can_redo()
    replica.decode(book,replica.encode(batch,0))
    assert len(book.marks) == 69 and not book.can_redo() and not book.marks[0].filled
    book.undo()
    assert len(book.marks) == 4 and len(book.curves) == 64 and book.can_redo()


def time_sweep() raises:
    var n = 1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x111111FF))
    var slots = List[Int]()
    for i in range(9):
        var s = Float64(i)*10
        var row: List[InkVertex] = [InkVertex(-1,s,2),InkVertex(81,s,2)]
        var column: List[InkVertex] = [InkVertex(s,-1,2),InkVertex(s,81,2)]
        book.append_mark(Mark(row^,0x113355FF,0))
        book.append_mark(Mark(column^,0x113355FF,0))
        slots.append(n+2*i)
        slots.append(n+2*i+1)
    var start = perf_counter_ns()
    var w = BucketPanel(book,slots,1)
    var graph = perf_counter_ns()-start
    var p = InkSample(1,-1,75)
    var q = InkSample(1,81,75)
    assert not w.sample(p,True,True,False,False)
    var t = perf_counter_ns()
    assert w.sample(q,True,False,False,False)
    var build = perf_counter_ns()-t
    assert len(w.tool.batch.marks) == 8
    var hits = w.visited
    for i in range(8):
        assert (hits & at(w.tool.graph,5+10*Float64(i),75)) != 0
    t = perf_counter_ns()
    for i in range(100):
        assert not w.sample(p if i%2 == 0 else q,True,False,False,False)
    var repeat = (perf_counter_ns()-t)//100
    t = perf_counter_ns()
    assert not w.sample(q,True,False,True,False)
    var release = perf_counter_ns()-t
    var a = InkVertex(p.x,p.y,0)
    var b = InkVertex(q.x,q.y,0)
    t = perf_counter_ns()
    for _ in range(100):
        assert sweep_cells(w.tool.graph,w.tool.fit,a,b) == hits
        swap(a,b)
    var query = (perf_counter_ns()-t)//100
    var payload = replica.encode(w.tool.batch,0,True,w.tool.first)
    var original = w.color
    w.same = True
    var tap = InkSample(2,5,75)
    t = perf_counter_ns()
    for i in range(100):
        w.choose(0xD24E39FF if i%2 == 0 else original)
        assert not w.sample(tap,True,True,False,False)
        assert w.sample(tap,True,False,True,False)
        if not i:
            for j in range(8):
                assert w.tool.colors[w.tool.graph.hit(5+10*Float64(j),75)] == w.color
    var replace = (perf_counter_ns()-t)//100
    assert len(w.tool.batch.marks) == 8
    assert payload == replica.encode(w.tool.batch,0,True,w.tool.first)
    var batch = Studio()
    swap(batch,w.tool.batch)
    t = perf_counter_ns()
    book.append_group(batch^,0,True,w.tool.first)
    var publish = perf_counter_ns()-t
    assert book.marks[n].filled and book.marks[n+7].filled and not book.marks[n+8].filled
    book.undo()
    assert len(book.marks) == n+18 and not book.marks[n].filled
    book.redo()
    assert len(book.marks) == n+26 and book.marks[n+7].filled
    print(n,"older marks, 8 of 64 cells, ns: graph",graph,"query",query,"first preview",build,
          "repeat",repeat,"lift",release,"replace",replace,"publish",publish,"bytes",len(payload))

    book.undo()
    var full = BucketPanel(book,slots,1)
    t = perf_counter_ns()
    for row in range(8):
        var y = 5+Float64(row)*10
        assert not full.sample(InkSample(3,-1,y),True,True,False,False)
        assert full.sample(InkSample(3,81,y),True,False,True,False)
        assert len(full.tool.batch.marks) == 8*(row+1)
    var rows = perf_counter_ns()-t
    assert full.tool.colors[63] == original
    var owner = full.tool.batch.marks.storage_identity()
    var initial = replica.encode(full.tool.batch,0,True,full.tool.first)
    full.same = True
    t = perf_counter_ns()
    for i in range(100):
        full.choose(0xD24E39FF if i%2 == 0 else original)
        assert not full.sample(tap,True,True,False,False)
        assert full.sample(tap,True,False,True,False)
        assert owner == full.tool.batch.marks.storage_identity()
        assert full.tool.colors[63] == full.color
    var all_same = (perf_counter_ns()-t)//100
    t = perf_counter_ns()
    var data = replica.encode(full.tool.batch,0,True,full.tool.first)
    var encoded = perf_counter_ns()-t
    assert data == initial
    var test_batch = Studio()
    replica.decode(test_batch,replica.encode(full.tool.batch,0))
    var stage = Studio()
    swap(stage,full.tool.batch)
    t = perf_counter_ns()
    book.append_group(stage^,0,True,n)
    var applied = perf_counter_ns()-t
    assert len(book.marks) == n+82 and book.marks[n-1].color == 0x111111FF
    for i in range(64):
        assert book.marks[n+i].filled and book.marks[n+i].color == original
    assert not book.marks[n+64].filled
    t = perf_counter_ns()
    book.undo()
    var undone = perf_counter_ns()-t
    assert len(book.marks) == n+18 and not book.marks[n].filled
    book.redo()
    assert len(book.marks) == n+82 and book.marks[n+63].filled
    book.undo()
    replica.decode(book,data,True)
    assert len(book.marks) == n+82 and book.marks[n+63].filled and not book.can_redo()
    print(n,"older marks, 64 cells, ns: rows",rows,"replace",all_same,"encode",encoded,
          "publish",applied,"undo",undone,"bytes",len(data))
    check_full_history(test_batch)


def main() raises:
    grid_crossings()
    check_intervals()
    time_sweep()
    for rev in range(2):
        var g = grid(2,rev == 1)
        line(g,18,10,3,10)
        line(g,0,5,6,5)
        line(g,6,5,6,7)
        var c = Cells(g)
        assert len(c.loops) == 4
        assert c.hit(-1,5) == -1 and c.hit(10,6) == -1 and c.hit(10,10) == -1
        assert c.hit(1,2) == c.hit(4,7) and c.hit(1,2) != c.hit(11,2)
        assert c.path(c.hit(1,2)).count() == 4
        line(g,6,5,10,5)
        assert len(Cells(g).loops) == 5

    var h = Boundaries()
    box(h,0,100)
    box(h,10,90)
    box(h,30,70)
    line(h,0,40,10,40)
    var nested = Cells(h)
    assert len(nested.loops) == 3
    assert sweep(nested,35,35,65,65) == at(nested,50,50)
    assert sweep(nested,-1,50,101,50) == 7
    assert sweep(nested,30,30,70,30) == 0
    var outer = nested.path(nested.hit(2,2))
    assert outer.compound() and outer.count() == 8
    assert bezier_hit(outer,2,2,0,True) == BezierHitState.HIT
    assert bezier_hit(outer,20,20,0,True) == BezierHitState.MISS
    assert bezier_hit(outer,50,50,0,True) == BezierHitState.MISS
    assert nested.path(nested.hit(20,20)).count() == 8
    assert nested.path(nested.hit(50,50)).count() == 4
    var cross = Boundaries()
    cross.add([InkVertex(0,0,1),InkVertex(10,10,1),InkVertex(0,10,1),InkVertex(10,0,1)],True)
    var pair = Cells(cross)
    assert len(pair.loops) == 2 and pair.hit(5,2) != pair.hit(5,9)
    var open = Boundaries()
    line(open,0,0,30,0)
    line(open,0,1,30,1)
    assert len(Cells(open).loops) == 0
    var refused = False
    try:
        _ = Cells(grid(9,False))
    except:
        refused = True
    assert refused
    var t = perf_counter_ns()
    var full = Cells(grid(8,False))
    assert len(full.loops) == 64
    print("64 bucket cells, us:",(perf_counter_ns()-t)//1000)

    var book = Studio()
    for i in range(4):
        var s = Float64(i)*10
        var p = BezierPath()
        p.append_line(s,-2)
        p.append_line(s,32)
        book.append_curve(p^,0x113355FF,3,0)
        var ink: List[InkVertex] = [InkVertex(-2,s,2),InkVertex(32,s,4)]
        book.append_mark(Mark(ink^,0x664422FF,0))
    var slots: List[Int] = [0,1,2,3,4,5,6,7]
    assert book.move_marks(slots,100,200)
    check_gesture(book,slots)
    var bucket = Bucket(book,slots,1)
    assert not bucket.paint(1,1,0x223344FF)
    for i in range(8):
        assert bucket.paint(105+Float64(i%3)*10,205+Float64(i//3)*10,0x556677FF)
    assert bucket.paint(125,225,0x112233FF)
    assert len(bucket.batch.marks) == 9
    assert bucket.paint(105,205,0)
    assert bucket.paint(125,225,0x112233FF)
    assert bucket.paint(125,225,0xD24E39FF)
    var payload = replica.encode(bucket.batch,0,True)
    refused = False
    try:
        replica.decode(book,payload)
    except:
        refused = True
    assert refused and len(book.marks) == 8
    var bad = payload.copy()
    _ = bad.pop()
    refused = False
    try:
        replica.decode(book,bad,True)
    except:
        refused = True
    assert refused and len(book.marks) == 8
    replica.decode(book,payload,True)
    assert len(book.marks) == 16 and book.marks[0].filled and not book.marks[8].filled
    assert book.offset(8).x == 100 and book.offset(9).y == 200
    book.undo()
    assert book.visible_count() == 8 and book.offset(0).x == 100
    book.redo()
    assert book.visible_count() == 16 and book.offset(8).x == 100
    print("Paint choices, capacity, replay, undo and redo passed")

    var broken = Boundaries()
    broken.add([InkVertex(0,0,2),InkVertex(100,0,2),InkVertex(100,100,2),
                InkVertex(0,100,2),InkVertex(0,5,2)])
    assert len(Cells(broken).loops) == 0
    assert len(Cells(broken,4).loops) == 0
    var repaired = Cells(broken,5)
    assert len(repaired.bridges) == 1 and repaired.hit(50,50) == 0
    assert sweep(repaired,-1,3,1,3) == 1
    assert not sweep(repaired,0,0,0,5)
    assert len(Cells(broken,5).loops) == 1 and len(broken.lines) == 4
    line(broken,-5,4,-45,40)
    assert len(Cells(broken,6).bridges) == 0

    var sampled = Boundaries()
    sampled.add([InkVertex(0,0,2),InkVertex(100,0,2),InkVertex(100,100,2),
                 InkVertex(0,100,2),InkVertex(0,7,2),InkVertex(0,6,2),InkVertex(0,5,2)])
    assert len(Cells(sampled,5).loops) == 1
    assert len(Cells(sampled,12).bridges) == 1

    var doorway = Boundaries()
    box(doorway,0,100)
    line(doorway,30,0,30,93)
    assert len(Cells(doorway,6).loops) == 1
    assert len(Cells(doorway,7).loops) == 2
    assert len(Cells(grid(2,False),6).bridges) == 0
    var slant = Boundaries()
    line(slant,-35,13,103,-2)
    line(slant,0,0,0,80)
    line(slant,0,80,80,80)
    line(slant,80,80,80,3)
    var tilted = Cells(slant,3)
    assert len(tilted.bridges) == 1 and tilted.hit(40,40) == 0
    print("Gap previews, projected join, competing endpoints and overshoots passed")

    # A middle insertion rotates a bounded suffix and remains distinct
    # from recent tail appends. An interleaved layer must not move.
    var layered = Studio()
    layered.layers.append(Layer(LayerStyle(True,False,100)))
    for i in range(8):
        var ink: List[InkVertex] = [InkVertex(2,3,1)]
        layered.append_mark(Mark(ink^,0x202300FF+UInt32(i)*256,i%2))
    var fill = replica.encode(bucket.batch,0,True,2)
    assert fill[0] == replica.INSERT_RECORD
    var invalid = fill.copy()
    invalid[6] = 5
    refused = False
    try:
        replica.decode(layered,invalid,True)
    except:
        refused = True
    assert refused and len(layered.marks) == 8
    var tail = replica.encode(bucket.batch,0,True,4)
    replica.decode(layered,tail,True)
    assert layered.marks[8].filled and not layered.marks[6].filled
    layered.undo()
    assert len(layered.marks) == 8 and not layered.marks[6].filled
    layered.redo()
    assert len(layered.marks) == 16 and layered.marks[8].filled
    layered.undo()
    replica.decode(layered,fill,True)
    assert layered.marks[4].filled and layered.marks[6].filled
    assert layered.marks[14].color == 0x202304FF and layered.marks[15].color == 0x202306FF
    for i in range(1,8,2):
        assert layered.marks[i].color == 0x202300FF+UInt32(i)*256
    layered.undo()
    for i in range(8):
        assert layered.marks[i].color == 0x202300FF+UInt32(i)*256
    layered.redo()
    assert layered.marks[14].color == 0x202304FF
    layered.undo()
    replica.decode(layered,payload,True)
    assert layered.marks[0].filled and not layered.can_redo()
    print("Interleaved insertion, eight fills, branching and invalid position passed")

    # A shallow bow falls inside the visual tolerance but closes a large
    # cell. Its chord alone would leak past the vertical line at y=50.04.
    var bow = Studio()
    var rim = BezierPath()
    rim.append_line(0,0)
    rim.append_line(100,0)
    rim.append_line(100,100)
    rim.append_line(0,100)
    rim.set_closed(True)
    bow.append_curve(rim^,0x112233FF,2,0)
    var shallow = BezierPath()
    shallow.append_line(0,50)
    shallow.append_cubic(0,50.1,100,50.1,100,50)
    bow.append_curve(shallow^,0x112233FF,2,0)
    var stop: List[InkVertex] = [InkVertex(50,50.04,1),InkVertex(50,100,1)]
    bow.append_mark(Mark(stop^,0x112233FF,0))
    var lens: List[InkVertex] = [InkVertex(0,50.04,1),InkVertex(100,50.04,1)]
    bow.append_mark(Mark(lens^,0x112233FF,0))
    var three = Bucket(bow,[0,1,2],1)
    assert len(three.graph.loops) == 3
    assert three.paint(25,75,0xD24E39FF)
    assert bezier_hit(three.batch.curves[0],75,75,0,True) == BezierHitState.MISS
    var five = Bucket(bow,[0,1,3],1)
    assert len(five.graph.loops) == 5
    refused = False
    try:
        _ = five.paint(50,50.07499,0xD24E39FF)
    except:
        refused = True
    assert refused and len(five.batch.marks) == 0
    assert five.paint(50,50.06,0xD24E39FF)
    assert bezier_hit(five.batch.curves[0],25,75,0,True) == BezierHitState.MISS
    var baseline: List[InkVertex] = [InkVertex(-25,50,1),InkVertex(125,50,1)]
    bow.append_mark(Mark(baseline^,0x112233FF,0))
    var covered = Bucket(bow,[1,4],1)
    assert len(covered.graph.loops) == 1
    assert covered.paint(50,50.01,0xD24E39FF)
    var touch = Studio()
    for _ in range(2):
        var arch = BezierPath()
        arch.append_line(0,110)
        arch.append_cubic(100,90,200,100,300,140)
        arch.append_line(300,250)
        arch.append_line(0,250)
        arch.set_closed(True)
        touch.append_curve(arch^,0x112233FF,2,0)
    var tangent: List[InkVertex] = [InkVertex(-20,100,1),InkVertex(400,100,1)]
    touch.append_mark(Mark(tangent^,0x112233FF,0))
    var doubled = Bucket(touch,[0,1],1)
    assert len(doubled.graph.loops) == 1
    var grazing = Bucket(touch,[0,1,2],1)
    assert len(grazing.graph.loops) == 1 and grazing.paint(100,200,0xD24E39FF)
    print("Duplicate curved outlines and a horizontal tangent at one third passed")
    print("Shallow lens, near-crossing division and uncertain tap passed")
