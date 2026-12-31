"""A spine places expanded blend copies without editing any of the three inputs."""
from moxi_vector.bezier import BezierKind, BezierKnot, BezierPath, bezier_geometry_bounds
from moxi_vector.blend import blend, BlendSpine, BlendSpacing, START, step_limit
from moxi_vector.studio import Studio
import replica


def sources() raises -> Studio:
    var book = Studio()
    var p = BezierPath()
    p.append_line(100,0)
    p.append_line(140,0)
    book.append_curve(p^,0x000000FF,2,0)
    var q = BezierPath()
    q.append_knot(BezierKnot(100,100,100,100,100,60,BezierKind.CUBIC))
    q.append_knot(BezierKnot(180,100,180,60,180,100))
    book.append_curve(q^,0xFFFFFFFF,6,0)
    var path = BezierPath()
    path.append_line(20,30)
    path.append_line(20,230)
    book.append_curve(path^,0xFF0000FF,1,0)
    var slots: List[Int] = [2]
    assert book.move_marks(slots,10,20)
    return book^


def centered(path: BezierPath, x: Float64, y: Float64) raises:
    var b = bezier_geometry_bounds(path)
    assert abs((b.x0+b.x1)/2-x) < 1e-8
    assert abs((b.y0+b.y1)/2-y) < 1e-8


def open_spine() raises:
    var book = sources()
    var spine = BlendSpine(book,2)
    var batch = blend(book,0,1,1,spacing=BlendSpacing(START),spine=spine)
    assert len(batch.marks) == 3
    centered(batch.curves[0],30,50)
    centered(batch.curves[1],30,100)
    centered(batch.curves[2],30,250)
    assert batch.path_paint(1).color == 0x404040FF and batch.path_paint(1).width == 3
    assert batch.path_paint(0) == book.path_paint(0) and batch.path_paint(2) == book.path_paint(1)
    assert batch.curves[0].knot(0).x == 10
    spine.follow = True
    spine.backwards = True
    batch = blend(book,0,1,1,spine=spine)
    centered(batch.curves[0],30,250)
    centered(batch.curves[1],30,150)
    centered(batch.curves[2],30,50)
    assert batch.curves[0].knot(0).y == 270
    var s = batch.curves[2].segment(0)
    assert s.p0.x == 45 and s.p0.y == 90
    assert s.p1.x == 5 and s.p1.y == 90
    assert s.p2.x == 5 and s.p2.y == 10
    assert len(book.marks) == 3
    var data = replica.encode(batch,0)
    book.append_group(batch^,0)
    book.undo()
    assert book.visible_count() == 3
    book.redo()
    assert book.visible_count() == 6
    var replay = sources()
    replica.decode(replay,data)
    for i in range(6):
        assert replay.curves[i]._knots == book.curves[i]._knots
        assert replay.path_paint(i) == book.path_paint(i)


def loop_and_turn() raises:
    var book = sources()
    var loop = BezierPath()
    loop.append_line(0,0)
    loop.append_line(40,0)
    loop.append_line(40,40)
    loop.append_line(0,40)
    loop.set_closed(True)
    book.append_curve(loop^,0x00FF00FF,1,0)
    var spine = BlendSpine(book,3)
    var batch = blend(book,0,1,2,spine=spine)
    centered(batch.curves[0],0,0)
    centered(batch.curves[1],40,0)
    centered(batch.curves[2],40,40)
    centered(batch.curves[3],0,40)
    spine.backwards = True
    batch = blend(book,0,1,2,spine=spine)
    centered(batch.curves[0],0,0)
    centered(batch.curves[1],0,40)
    centered(batch.curves[3],40,0)
    var hook = BezierPath()
    hook.append_line(0,0)
    hook.append_line(50,0)
    hook.append_line(0,0)
    book.append_curve(hook^,0x00FF00FF,1,0)
    spine = BlendSpine(book,4)
    spine.follow = True
    var failed = False
    try:
        _ = blend(book,0,1,1,spine=spine)
    except:
        failed = True
    assert failed and len(book.marks) == 5
    spine.follow = False
    batch = blend(book,0,1,1,spine=spine)
    centered(batch.curves[1],50,0)


def pivot() raises:
    # The midpoint of the diagonal stays on the guide as this right
    # triangle turns. Its rotated page-aligned bounds have another center.
    var book = sources()
    var guide = BezierPath()
    guide.append_line(0,0)
    guide.append_line(100,100)
    book.append_curve(guide^,0xFF0000FF,1,0)
    var spine = BlendSpine(book,3)
    spine.follow = True
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(10,0)
    p.append_line(0,10)
    p.set_closed(True)
    spine.place(p,0.5,2)
    var a = p.knot(1)
    var b = p.knot(2)
    assert abs(a.x+b.x-100) < 1e-9 and abs(a.y+b.y-100) < 1e-9
    assert abs(a.y-b.y) < 1e-9 and a.x > b.x


def limits() raises:
    var book = sources()
    for n in [100,101]:
        var p = BezierPath()
        for i in range(n+1):
            p.append_line(Float64(i),Float64(i%2))
        book.append_curve(p^,0x101010FF,1,0)
    assert step_limit(book.curves[3],book.curves[4]) == 20
    assert step_limit(book.curves[3],book.curves[4],True) == 18
    var spine = BlendSpine(book,2)
    var refused = False
    try:
        _ = blend(book,3,4,19,spine=spine)
    except:
        refused = True
    assert refused
    var batch = blend(book,3,4,18,spine=spine)
    assert len(batch.curves) == 20


def main() raises:
    open_spine()
    loop_and_turn()
    pivot()
    limits()
    print("Passed blend spine endpoints, spacing, tangent, reverse, seam, limits, undo and replay")
