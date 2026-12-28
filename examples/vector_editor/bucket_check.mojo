"""Planar line art, bounded paint choices, history and recovery."""
import replica
from bucket import Bucket
from moxi_vector.studio import Studio, Mark, Layer, LayerStyle
from std.time import perf_counter_ns
from moxi_vector.cells import Boundaries, Cells, SEGMENTS
from moxi_vector.ink import InkVertex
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


def main() raises:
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
    var bucket = Bucket(book,slots,1)
    assert not bucket.paint(1,1,0x223344FF)
    for i in range(8):
        assert bucket.paint(105+Float64(i%3)*10,205+Float64(i//3)*10,0x556677FF)
    refused = False
    try:
        _ = bucket.paint(125,225,0x112233FF)
    except:
        refused = True
    assert refused and len(bucket.batch.marks) == 8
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
    for i in range(2):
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
