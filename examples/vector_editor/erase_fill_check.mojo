"""One swept eraser on a filled path can change its topology, never its stack."""
from std.sys import argv, size_of
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierKnot, BezierPath, bezier_hit, BezierHitState
from moxi_vector.boolean import curved
from moxi_vector.gradient import Gradient
from moxi_vector.ink import InkVertex, InkSample
from knife_panel import KnifePanel, MAX_CUTS, MAX_SAMPLES
from moxi_vector.nib import Nib
from moxi_vector.knife import erase_fill
from moxi_vector.shapes import shape_path, ShapeKind
from moxi_vector.studio import Studio, Mark, CONTOUR_HISTORY
from recovery import Recovery
import simplify_wire


def contains(path: BezierPath, x: Float64, y: Float64) raises -> Bool:
    var result = bezier_hit(path,x,y,0,True)
    assert result == BezierHitState.HIT or result == BezierHitState.MISS
    return result == BezierHitState.HIT


def cases() raises:
    var p = shape_path(ShapeKind.RECTANGLE,0,0,100,100)
    for i in range(4):
        var failed = False
        try:
            if i == 0:
                _ = erase_fill(p,[InkVertex(120,45,20)],1)
            elif i == 1:
                _ = erase_fill(p,[InkVertex(50,50,180)],1)
            elif i == 2:
                _ = erase_fill(p,List[InkVertex](),1)
            else:
                _ = erase_fill(p,[InkVertex(10,10,0)],1)
        except:
            failed = True
        assert failed
    var ring = erase_fill(p,[InkVertex(20,20,10),InkVertex(80,20,10),InkVertex(80,80,10),
                             InkVertex(20,80,10),InkVertex(20,20,10)],1)
    assert ring.compound() and contains(ring,5,50) and not contains(ring,20,50) and contains(ring,50,50)
    var tap = erase_fill(p,[InkVertex(52,48,24)],1)
    assert tap.compound() and not contains(tap,52,48) and contains(tap,80,48)
    var edge = erase_fill(p,[InkVertex(95,48,24)],1)
    assert not edge.compound() and not contains(edge,92,48) and curved(edge)
    var across = erase_fill(p,[InkVertex(-20,50,4),InkVertex(120,50,40)],1)
    assert across.compound() and not contains(across,10,50)
    assert contains(across,8,62) and not contains(across,92,62)
    assert contains(across,92,90) and contains(across,92,10)


def chisel() raises:
    var p = shape_path(ShapeKind.RECTANGLE,0,0,240,240)
    var tap: List[InkVertex] = [InkVertex(100,100,40)]
    var unturned = erase_fill(p,tap,1)
    var round_tip = erase_fill(p,tap,1,Nib(71,100))
    assert unturned._knots == round_tip._knots
    var diagonal = erase_fill(p,tap,1,Nib(45,25))
    assert not contains(diagonal,112,112) and contains(diagonal,106,94)
    var nib = Nib(0,25)
    var parallel = erase_fill(p,[InkVertex(50,100,40),InkVertex(150,100,40)],1,nib)
    assert not contains(parallel,31,100) and not contains(parallel,100,104)
    assert contains(parallel,100,106) and contains(parallel,171,100)
    var across = erase_fill(p,[InkVertex(100,50,40),InkVertex(100,150,40)],1,nib)
    assert contains(across,100,44) and not contains(across,119,100)
    var tapered = erase_fill(p,[InkVertex(40,40,8),InkVertex(180,180,40)],1,Nib(45,25))
    assert contains(tapered,38,42) and not contains(tapered,178,182)
    var loop = erase_fill(p,[InkVertex(40,40,24),InkVertex(180,40,24),
        InkVertex(180,180,24),InkVertex(40,180,24),InkVertex(40,40,24)],1,nib)
    assert contains(loop,110,110) and not contains(loop,40,110)
    assert contains(loop,110,44) and not contains(loop,110,42)
    var thin = erase_fill(p,tap,1,Nib(90,5))
    assert contains(thin,102,100) and not contains(thin,100,118)


def contacts() raises:
    # The broad initial proxy for distant holes must refine a near miss,
    # a tiny overlap and a cut that runs close to an existing cubic.
    var square = shape_path(ShapeKind.RECTANGLE,0,0,100,100)
    var first = erase_fill(square,[InkVertex(38,50,24)],1)
    var apart = erase_fill(first,[InkVertex(62.04,50,24)],1)
    assert contains(apart,50.02,50)
    assert not contains(apart,49.98,50) and not contains(apart,50.06,50)
    var joined = erase_fill(first,[InkVertex(61.96,50,24)],1)
    assert not contains(joined,49.98,50) and not contains(joined,50.02,50)
    var band = erase_fill(first,[InkVertex(14,64.1,4),InkVertex(62,64.1,4)],1)
    assert contains(band,38,62.05) and not contains(band,38,62.2)
    var refused = False
    try:
        _ = erase_fill(first,[InkVertex(62,50,24)],1)
    except:
        refused = True
    assert refused
    assert not contains(first,38,50) and contains(first,62,50)


def batch(mut book: Studio, slot: Int) raises:
    var p = shape_path(ShapeKind.RECTANGLE,0,0,240,240)
    book.append_curve(p^,0x224466FF,2,0,True,True)
    var draft = KnifePanel(slot,True)
    var revision = book.revision
    var t = perf_counter_ns()
    for i in range(MAX_CUTS):
        var point = InkSample(3,30+Float64(i%4)*60,30+Float64(i//4)*60)
        draft.sample(book,point,1,3,True,True,True,False,False)
        assert draft.can_apply(), draft.title
        assert draft.can_keep() == (i+1 < MAX_CUTS)
        draft.keep()
        assert draft.can_apply() and len(draft.cuts) == min(i+1,MAX_CUTS-1)
    var elapsed = perf_counter_ns()-t
    var storage = draft.shown(0)._knots.capacity()
    for i in range(len(draft.cuts)):
        storage += draft.cuts[i]._knots.capacity()
    for i in range(MAX_CUTS):
        assert not contains(draft.shown(0),30+Float64(i%4)*60,30+Float64(i//4)*60)
    var data = simplify_wire.encode(slot,draft.shown(0),simplify_wire.REPLACE_FILL)
    print(slot,"older marks. Batch cuts",MAX_CUTS,"ns",elapsed,"knot bytes",storage*size_of[BezierKnot](),"record bytes",len(data))
    # An unusable pointer sample cancels contact, just like a lost pen.
    draft.sample(book,InkSample(3,1e14,30),1,3,True,True,True,False,False)
    assert not draft.active and draft.can_apply() and not contains(draft.shown(0),210,210)
    # A pen takeover and cancellation must restore the sixteenth proposal.
    draft.sample(book,InkSample(4,60,60),1,4,False,True,False,False,False)
    assert not draft.can_apply() and contains(draft.shown(0),210,210)
    draft.sample(book,InkSample(5,60,60),1,5,True,True,False,False,False)
    draft.sample(book,InkSample(4,60,60),1,4,False,False,True,False,False)
    assert draft.active
    draft.sample(book,InkSample(5,60,60),1,5,True,False,True,True,False)
    assert draft.can_apply() and not contains(draft.shown(0),210,210)
    draft.undo_cut()
    assert draft.can_apply() and contains(draft.shown(0),210,210)
    draft.sample(book,InkSample(3,30,30),1,3,True,True,True,False,False)
    assert not draft.can_apply() and draft.visible()
    draft.undo_cut()
    assert draft.can_apply() and len(draft.cuts) == MAX_CUTS-1
    # Force a geometric refusal with a zigzag inside the sample limit.
    for i in range(300):
        draft.sample(book,InkSample(3,Float64(i)*0.7,80+Float64(i%2)*40),1,
                     3,True,i == 0,i == 299,False,False)
    assert not draft.overflow and not draft.can_apply() and draft.visible()
    assert len(draft.gesture) == 300 and len(draft.cuts) == MAX_CUTS-1
    draft.undo_cut()
    assert draft.can_apply() and not contains(draft.shown(0),30,30)
    for i in range(MAX_SAMPLES+1):
        draft.sample(book,InkSample(3,Float64(i),55),1,3,True,i == 0,i == MAX_SAMPLES,False,False)
    assert draft.overflow and not draft.can_apply() and draft.visible()
    draft.preview(book,1)
    assert not draft.can_apply()
    draft.undo_cut()
    assert draft.can_apply() and len(draft.cuts) == MAX_CUTS-1
    for _ in range(MAX_CUTS-1):
        draft.undo_cut()
    assert not draft.visible() and not draft.can_apply() and not len(draft.cuts)
    assert book.revision == revision
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,data^)
    var row = Int(book.marks[slot].curve)
    assert not contains(book.curves[row],30,30) and not contains(book.curves[row],210,210)
    book.undo()
    assert book.curves[row].count() == 4
    book.redo()
    assert not contains(book.curves[row],210,210)


def selected(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    var p = shape_path(ShapeKind.ELLIPSE,200,200,400,400)
    p.even_odd = True
    var before = p._knots.copy()
    var ramp = Gradient(0x221133FF,230,320,350,300)
    book.append_curve(p^,0x117733FF,2,0,True,True,0x112233FF,ramp)
    assert book.move_marks([n],30,10)
    var sweep: List[InkVertex] = [InkVertex(170,315,22),InkVertex(450,315,22)]
    var t = perf_counter_ns()
    var path = erase_fill(book.curves[0],sweep,1)
    var t1 = perf_counter_ns()
    var data = simplify_wire.encode(n,path,simplify_wire.REPLACE_FILL)
    var t2 = perf_counter_ns()
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,data.copy())
    var t3 = perf_counter_ns()
    assert book.curves[0]._knots == path._knots and book.curves[0].even_odd
    assert curved(path) and not contains(path,300,315) and contains(path,300,240)
    assert book.path_paint(n).ramp == ramp and book.path_paint(n).outline == 0x112233FF
    assert book.offset(n).x == 30 and book.offset(n).y == 10 and len(book.marks) == n+1
    book.undo()
    var revision = book.revision
    for i in range(5):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad[1] += 1
        elif i == 2:
            book.layers[0].style.locked = True
        elif i == 3:
            book.contour_cost = CONTOUR_HISTORY
        else:
            book.marks[n].filled = False
        var failed = False
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        book.layers[0].style.locked = False
        book.contour_cost = 0
        book.marks[n].filled = True
        assert failed and book.can_redo() and book.revision == revision
        assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == path._knots
    book.undo()
    var hole = erase_fill(book.curves[0],[InkVertex(290,315,14)],1)
    book.replace_fill(n,hole^)
    assert not book.can_redo() and not contains(book.curves[0],290,315)
    var previous = book.curves[0]._knots.copy()
    var t4 = perf_counter_ns()
    var second = erase_fill(book.curves[0],[InkVertex(340,310,22)],1)
    var t5 = perf_counter_ns()
    var frame = simplify_wire.encode(n,second,simplify_wire.REPLACE_FILL)
    var t6 = perf_counter_ns()
    replay.apply(book,frame^)
    var t7 = perf_counter_ns()
    ref pair = book.curves[0]
    assert pair.even_odd and pair.compound() and pair._knots == second._knots
    assert not contains(pair,290,315) and not contains(pair,340,310) and contains(pair,320,310)
    assert book.path_paint(n).ramp == ramp and book.path_paint(n).outline == 0x112233FF
    assert book.offset(n).x == 30 and book.offset(n).y == 10
    var opened = erase_fill(pair,[InkVertex(340,310,10),InkVertex(440,310,18)],1)
    assert opened.compound() and not contains(opened,380,310) and not contains(opened,290,315)
    var failed = False
    try:
        _ = erase_fill(pair,[InkVertex(340,310,6)],1)
    except:
        failed = True
    assert failed
    book.undo()
    assert book.curves[0]._knots == previous
    book.redo()
    assert book.curves[0]._knots == second._knots
    var tip = Nib(35,25)
    var t8 = perf_counter_ns()
    var angled = erase_fill(book.curves[0],[InkVertex(270,280,10),InkVertex(310,260,32)],1,tip)
    var t9 = perf_counter_ns()
    assert not contains(angled,290,270) and not contains(angled,290,315)
    print(n,"older marks. Chisel sweep ns",t9-t8,"knot bytes",angled._knots.capacity()*size_of[BezierKnot]())
    batch(book,n+1)
    print(n,"older marks. Second hole / encode / replay ns",t5-t4,t6-t5,t7-t6)
    print(n,"older marks. Erase fill / encode / replay ns",t1-t,t2-t1,t3-t2,"record bytes",len(data))


def main() raises:
    cases()
    chisel()
    contacts()
    selected(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200)
