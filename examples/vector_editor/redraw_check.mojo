"""Draw over a section, including both routes around a seam."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.ink import InkVertex
from moxi_vector.redraw import Redraw, Tip, extension, pick_tip
from moxi_vector.studio import Studio, CONTOUR_HISTORY
from recovery import Recovery
import simplify_wire


def refuse(p: BezierPath, var points: List[InkVertex]) raises:
    var failed = False
    try:
        _ = Redraw(p,points,1,0)
    except:
        failed = True
    assert failed


def extend_ends() raises:
    var b = Studio()
    var source = BezierPath()
    source.append_line(0,0)
    source.append_cubic(12,60,60,70,100,20)
    var original = source._knots.copy()
    var points: List[InkVertex] = [InkVertex(7,0,1),InkVertex(-12,-10,1),InkVertex(-32,-12,1)]
    assert pick_tip(source,points[0],2,Tip.NEAREST) == 0
    for i in range(4):
        var failed = False
        try:
            if i == 0:
                _ = pick_tip(source,points[0],2.01,Tip.NEAREST)
            elif i == 1:
                _ = pick_tip(source,points[0],1,Tip.END)
            else:
                var flick: List[InkVertex] = [points[0],InkVertex(0.1 if i == 2 else 7.2,0,1)]
                _ = extension(source,flick,1,0,Tip.NEAREST,True)
        except:
            failed = True
        assert failed
    var left = extension(source,points,2,0,Tip.NEAREST,False)
    assert points[0].x == 7 and left.count() == 3 and left._knots[0].x == 0
    points[0] = InkVertex(105,20,1)
    points[2] = InkVertex(130,5,1)
    var right = extension(source,points,1,0.5,Tip.END,True)
    assert right.count() == 2 and right._knots[0].x == 100
    b.append_curve(source^,0x41203099,8,0)
    assert b.move_marks([0],20,30)
    var record = simplify_wire.encode(0,right,simplify_wire.APPEND)
    var recovery = Recovery()
    recovery.has_header = True
    recovery.apply(b,record.copy())
    assert b.curves[0]._knots[2].x == 130 and b.curves[0]._knots[1].in_y == 70
    b.undo()
    var revision = b.revision
    for i in range(6):
        var bad = record.copy()
        if i == 0:
            bad[0] = simplify_wire.PREPEND
        elif i == 1:
            bad[1] = 1
        elif i == 2:
            bad[len(bad)-1] ^= 8
        elif i == 3:
            b.layers[0].style.locked = True
        elif i == 4:
            b.contour_cost = CONTOUR_HISTORY
        else:
            _ = bad.pop()
        var failed = False
        try:
            recovery.apply(b,bad^)
        except:
            failed = True
        b.layers[0].style.locked = False
        b.contour_cost = 0
        assert failed and b.revision == revision and b.can_redo() and b.curves[0]._knots == original
    b.redo()
    recovery.apply(b,simplify_wire.encode(0,left,simplify_wire.PREPEND))
    assert b.curves[0].count() == 5 and b.curves[0]._knots[0].x == -32
    assert b.curves[0]._knots[2] == original[0] and b.curves[0]._knots[3] == original[1]
    assert b.offset(0).x == 20 and b.offset(0).y == 30 and b.visible_count() == 1
    var more = BezierPath(4096)
    for i in range(4095):
        more.append_line(Float64(i),0)
    b.append_curve(more^,0x225544FF,1,0)
    var segment = BezierPath()
    segment.append_line(4094,0)
    segment.append_line(4095,1)
    var short = simplify_wire.encode(1,segment,simplify_wire.APPEND)
    assert len(short) == 71
    recovery.apply(b,short^)
    assert b.curves[1].count() == 4096
    var limited = False
    try:
        b.extend_path(1,left,True)
    except:
        limited = True
    assert limited and b.curves[1].count() == 4096
    print("Extension of 4095 knots: 71 bytes vs ",len(simplify_wire.encode(1,b.curves[1]))," for full path")


def fitted_ends() raises:
    for side in range(2):
        var start = side == 0
        var b = Studio()
        var p = BezierPath()
        p.append_line(0,0)
        p.append_cubic(20,60,70,20,100,0)
        var source = p._knots.copy()
        var samples = List[InkVertex]()
        for i in range(21):
            var x = Float64(i)*5
            samples.append(InkVertex(-x if start else 100+x,x*(100-x)*0.02,1))
        var piece = extension(p,samples,1,0.75,Tip.NEAREST,False)
        var fitted = False
        for k in piece._knots:
            fitted |= k.outgoing == BezierKind.CUBIC
        assert fitted
        b.append_curve(p^,0x202332FF,6,0)
        var command = simplify_wire.PREPEND if start else simplify_wire.APPEND
        var data = simplify_wire.encode(0,piece,command)
        b.extend_path(0,piece,start)
        var result = b.curves[0]._knots.copy()
        for i in range(piece.segment_count()):
            var offset = piece.segment_count()-1-i if start else 1+i
            var added = b.curves[0]._segment(offset)
            var original = piece._segment(i)
            for j in range(11):
                var t = Float64(j)/10
                var a = original.at(t)
                var c = added.at(1-t if start else t)
                assert abs(a.x-c.x)+abs(a.y-c.y) < 1e-9
        b.undo()
        assert b.curves[0]._knots == source
        var recovery = Recovery()
        recovery.has_header = True
        recovery.apply(b,data^)
        assert b.curves[0]._knots == result and not b.can_redo()


def main() raises:
    extend_ends()
    fitted_ends()
    var p = BezierPath()
    p.append_line(0,0)
    p.append_cubic(0,100,100,100,100,0)
    var s = p._segment(0)
    var points: List[InkVertex] = [s.at(0.75),InkVertex(50,98,1),s.at(0.25)]
    var draft = Redraw(p,points,1,0)
    var repaired = draft.splice()
    assert repaired.count() == 5 and repaired._knots[2].y == 98
    assert repaired._knots[1].outgoing == BezierKind.LINE
    for i in range(101):
        var t = Float64(i)/100
        var l = repaired._segment(0).at(t)
        var r = repaired._segment(3).at(t)
        var a = s.at(t*0.25)
        var b = s.at(0.75+t*0.25)
        assert abs(l.x-a.x)+abs(l.y-a.y)+abs(r.x-b.x)+abs(r.y-b.y) < 1e-10
    refuse(p,[InkVertex(0,0,1),InkVertex(50,15,1)])
    refuse(p,[InkVertex(0,0,1),InkVertex(0,0,1)])
    p.append_line(110,0)
    p.append_line(150,0)
    var endpoint: List[InkVertex] = [InkVertex(150,0,1),InkVertex(120,40,1),InkVertex(100,0,1)]
    var right = Redraw(p,endpoint,1,0)
    var changed = right.splice()
    assert changed.count() == 4 and changed._knots[2].y == 40
    assert changed._knots[0] == p._knots[0] and changed._knots[1].in_y == 100
    var q = BezierPath()
    q.append_line(0,0)
    q.append_line(100,0)
    q.append_line(100,100)
    q.append_line(0,100)
    q.set_closed(True)
    var corner: List[InkVertex] = [InkVertex(0,25,1),InkVertex(10,10,1),InkVertex(25,0,1)]
    var loop = Redraw(q,corner,1,0)
    assert loop.wrap
    var short = loop.splice()
    assert short.closed and short.count() == 6
    assert short._knots[0].x == 25 and short._knots[5].x == 10
    loop.wrap = False
    var other = loop.splice()
    assert other.closed and other.count() == 4 and other._knots[0].x == 0
    var book = Studio()
    book.append_curve(q^,0x22554499,2,0,False,True)
    assert book.move_marks([0],12,17)
    var data = simplify_wire.encode(0,short,simplify_wire.REDRAW)
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,data.copy())
    assert book.curves[0]._knots == short._knots and book.offset(0).x == 12
    assert book.marks[0].filled and book.marks[0].color == 0x22554499
    book.undo()
    assert book.curves[0].count() == 4
    var revision = book.revision
    for i in range(5):
        var failed = False
        var bad = data.copy()
        if i == 0:
            bad[1] = 1
        elif i == 1:
            bad[len(bad)-1] ^= 1
        elif i == 2:
            book.layers[0].style.locked = True
        elif i == 3:
            book.contour_cost = CONTOUR_HISTORY
        else:
            bad = simplify_wire.encode(0,changed,simplify_wire.REDRAW)
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        book.layers[0].style.locked = False
        book.contour_cost = 0
        assert failed and book.can_redo() and book.revision == revision
    book.redo()
    assert book.curves[0]._knots == short._knots
    book.undo()
    book.redraw_path(0,other^)
    assert not book.can_redo() and book.curves[0].count() == 4
    print("Passed two cubic cuts, endpoints, loop routes, misses, history, recovery and branching")
