"""Paint over the adjacent silhouette, retaining its layer and local origin."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, bezier_bounds
from moxi_vector.blob import blob_target, merge_blob
from moxi_vector.boolean import curved
from moxi_vector.gradient import Gradient
from moxi_vector.nib import Nib
from moxi_vector.svg_import import import_svg_path
from moxi_vector.studio import Studio, Mark
from recovery import Recovery
import simplify_wire


def box() raises -> BezierPath:
    var p = BezierPath()
    p.append_line(200,200)
    p.append_line(400,200)
    p.append_line(400,400)
    p.append_line(200,400)
    p.set_closed(True)
    return p^


def paint(n: Int) raises:
    var book = Studio()
    assert blob_target(book) == -1
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    assert blob_target(book) == -1
    var p = box()
    var before = p._knots.copy()
    book.append_curve(p^,book.color,1,0,filled=True)
    assert book.move_marks([n],20,10)
    var brush = Nib(0,100)
    var inside = brush.outline([InkVertex(340,310,22)],4096)
    assert merge_blob(book,n,inside).count() == 0
    var tap = brush.outline([InkVertex(425,310,22)],4096)
    var dab = merge_blob(book,n,tap)
    assert curved(dab) and abs(bezier_bounds(dab).x1-416) < 1e-8
    var miss = brush.outline([InkVertex(500,310,22)],4096)
    var failed = False
    try:
        _ = merge_blob(book,n,miss)
    except:
        failed = True
    assert failed
    var stroke = Nib(30,65).outline([InkVertex(340,300,10),InkVertex(510,300,28)],4096)
    var t = perf_counter_ns()
    var slot = blob_target(book)
    var t1 = perf_counter_ns()
    var path = merge_blob(book,slot,stroke)
    var t2 = perf_counter_ns()
    var frame = simplify_wire.encode(slot,path,simplify_wire.REDRAW)
    var size = len(frame)
    var t3 = perf_counter_ns()
    var recovery = Recovery()
    recovery.has_header = True
    recovery.apply(book,frame^)
    var t4 = perf_counter_ns()
    assert slot == n and path.closed and not path.compound() and curved(path)
    assert len(book.marks) == n+1 and book.curves[0]._knots == path._knots
    assert book.bounds(slot).x1 > 519 and book.offset(slot).x == 20
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == path._knots
    book.undo()
    book.redraw_path(n,dab^)
    assert not book.can_redo() and abs(book.bounds(slot).x1-436) < 1e-8
    print(n,"older marks. Blob lookup / union / encode / replay ns",t1-t,t2-t1,t3-t2,t4-t3,"record bytes",size)


def bridge() raises:
    var book = Studio()
    var islands = import_svg_path("M0 0H40V150H0Z M80 0H120V150H80Z")
    islands.even_odd = True
    book.append_curve(islands^,book.color,1,0,filled=True)
    assert book.move_marks([0],30,10)
    var brush = Nib(0,100)
    var replay = Recovery()
    replay.has_header = True
    for i in range(2):
        assert blob_target(book) == 0
        var y = Float64(40+90*i)
        var stroke = brush.outline([InkVertex(50,y,20),InkVertex(130,y,20)],4096)
        var path = merge_blob(book,0,stroke)
        assert path.compound() == (i == 1) and path.even_odd
        replay.apply(book,simplify_wire.encode(0,path,simplify_wire.REPLACE_FILL))
        assert book.curves[0]._knots == path._knots
    var frame = book.curves[0]._knots.copy()
    var missed = False
    try:
        _ = merge_blob(book,0,brush.outline([InkVertex(90,89,10)],4096))
    except:
        missed = True
    assert missed and book.curves[0]._knots == frame
    var small = brush.outline([InkVertex(54,89,10)],4096)
    assert merge_blob(book,0,small).count() == 0
    var plug = brush.outline([InkVertex(90,85,90)],4096)
    var sealed = merge_blob(book,0,plug)
    assert not sealed.compound() and sealed.even_odd
    book.replace_fill(0,sealed^)
    book.undo()
    assert book.curves[0]._knots == frame
    book.redo()
    assert not book.curves[0].compound() and len(book.marks) == 1
    print("Passed translated islands, new hole, no-op, disjoint dab and closing a counter")


def looped(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    book.append_curve(box(),book.color,1,0,filled=True)
    var samples = List[InkVertex]()
    for i in range(64):
        samples.append(InkVertex(350+Float64(i)*3,250,12))
    for i in range(64):
        samples.append(InkVertex(542,250+Float64(i)*2,12))
    for i in range(64):
        samples.append(InkVertex(542-Float64(i)*3,378,12))
    for i in range(64):
        samples.append(InkVertex(350,378-Float64(i)*2,12))
    var t = perf_counter_ns()
    var path = Nib(0,100).outline(samples,4096)
    var t1 = perf_counter_ns()
    assert path.compound()
    var joined = merge_blob(book,n,path)
    var t2 = perf_counter_ns()
    assert joined.compound() and curved(joined)
    book.replace_fill(n,joined^)
    var t3 = perf_counter_ns()
    assert book.curves[0].compound()
    book.undo()
    assert book.curves[0].count() == 4
    print(n,"older marks. 256 sample loop / merge / publish ns",t1-t,t2-t1,t3-t2)


def barriers() raises:
    var b = Studio()
    b.append_curve(box(),b.color,1,0,filled=True)
    b.layers[0].style.locked = True
    assert blob_target(b) == -1
    b.layers[0].style.locked = False
    b.layers[0].style.visible = False
    assert blob_target(b) == -1
    b.layers[0].style.visible = True
    b.gradients.put(0,Gradient(0xFF00FFFF,0,0,10,0))
    assert blob_target(b) == -1
    b.gradients.put(0,Gradient())
    assert blob_target(b) == 0
    b.append_curve(box(),b.color,2,0,filled=True,outline=0xFFFFFFFF)
    assert blob_target(b) == -1
    b.append_curve(box(),0xFF3322FF,2,0,filled=True)
    assert blob_target(b) == -1
    b.color = 0xFF3322AA
    b.append_curve(box(),b.color,2,0,filled=True)
    assert blob_target(b) == -1


def main() raises:
    looped(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200)
    bridge()
    barriers()
    paint(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200)
