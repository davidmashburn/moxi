"""One path can have thousands of anchors. Save just the ones that move."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.anchor_set import AnchorSet, PointSelection
from moxi_vector.handle_pull import HandlePull, HandleScope, Grip
from handle_guides import guides
import simplify_wire as sw
from moxi_vector.point_insert import Insertion, parameter
from moxi_vector.bezier import BezierKind, BezierPath
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.svg_import import import_svg_path
from moxi_vector.gradient import Gradient
from moxi_vector.studio import Studio, Mark, CONTOUR_HISTORY
import point_corner_panel as pc
import point_transform as turn
import points_panel as pts
import anchor_wire as wire
from recovery import Recovery


def masks(path: BezierPath, split: Int = 0) raises:
    var draft = AnchorSet(path,0)
    var n = path.count()
    for bits in range(1 << n):
        for op in range(PointSelection.INVERT_ALL.value+1):
            var mode = PointSelection(op)
            draft.count = 0
            for i in range(n):
                draft.chosen[i] = Bool(bits & (1 << i))
                draft.count += Int(draft.chosen[i])
            var old = draft.chosen.copy()
            var blocked = not path.closed and ((mode == PointSelection.PREVIOUS and old[0])
                            or (mode == PointSelection.NEXT and old[n-1]))
            draft.step(mode)
            var count = 0
            for i in range(n):
                var lo = split if i >= split else 0
                var hi = n if i >= split else split
                var any_selected = False
                for j in range(lo,hi):
                    any_selected = any_selected or old[j]
                var have_left = path.closed or i > lo
                var have_right = path.closed or i+1 < hi
                var left = old[path.previous_index(i)] and have_left
                var right = old[path.next_index(i)] and have_right
                var want = old[i]
                if blocked:
                    pass
                elif mode == PointSelection.GROW:
                    want = old[i] or left or right
                elif mode == PointSelection.SHRINK:
                    want = old[i] and (left or not have_left) and (right or not have_right)
                elif mode == PointSelection.NEXT:
                    want = left
                elif mode == PointSelection.PREVIOUS:
                    want = right
                elif mode == PointSelection.CONTOUR:
                    want = any_selected
                elif mode == PointSelection.INVERT:
                    want = any_selected and not old[i]
                else:
                    want = not old[i]
                assert draft.chosen[i] == want
                count += Int(want)
            assert draft.count == count and draft.changed == 0 and draft.focus == 0
    assert draft.path._knots == path._knots


def selections() raises:
    masks(import_svg_path("M10 10H30"))
    masks(import_svg_path("M10 10H30L40 20V40H10"))
    masks(import_svg_path("M10 10H30L40 20V40H10Z"))
    masks(import_svg_path("M0 0H100V100H0Z M20 20H50V50Z",filled=True),4)
    # Grow across the seam, transform only those points and replay the edit.
    var book = Studio()
    var square = import_svg_path("M0 0H100V100H0Z",filled=True)
    var before = square._knots.copy()
    book.append_curve(square^,0x225588FF,1,0,filled=True)
    var d = pts.PointsPanel(book,0,0)
    d.action(book,pts.ALIGN)
    d.action(book,pts.SELECT)
    d.action(book,pts.GROW)
    d.action(book,turn.SHOW)
    d.action(book,turn.HALF)
    d.action(book,turn.SET)
    assert d.edit.changed == 3 and d.edit.path._knots[2] == before[2]
    var data = wire.encode(book,0,d.edit)
    wire.decode(book,data)
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before


def cases() raises:
    var book = Studio()
    var path = import_svg_path("M0 0H100V100H0Z M20 20C25 15 40 15 50 20V50H20Z",filled=True)
    path.even_odd = True
    var original = path._knots.copy()
    var ramp = Gradient(0xAA55CCFF,0,0,100,40)
    book.append_curve(path^,0x441199FF,3,0,True,True,0x11AA77FF,ramp)
    assert book.move_marks([0],50,10)
    var d = pts.PointsPanel(book,0,2)
    assert d.edit.count == 1 and d.edit.chosen[2]
    _ = d.sample(book,InkSample(1,100,30),2,False,True,False,False)
    _ = d.sample(book,InkSample(1,70,29),2,False,False,True,False)
    assert d.edit.count == 2 and d.edit.chosen[4] and d.edit.chosen[5]
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(3,0,0),2,True,True,False,False)
    _ = d.sample(book,InkSample(3,15,10),2,True,False,False,False)
    assert d.edit.path._knots[4].out_x == 40
    assert not d.sample(book,InkSample(4,50,20),2,True,False,True,False)
    assert not d.sample(book,InkSample(3,50,20),2,False,False,True,False)
    assert d.active and d.edit.path._knots[4].out_x == 40
    _ = d.sample(book,InkSample(3,0,0),2,True,False,False,True)
    assert not d.active and d.edit.path._knots == original and not d.edit.changed
    _ = d.sample(book,InkSample(3,0,0),2,True,True,False,False)
    _ = d.sample(book,InkSample(3,12,7),2,True,False,True,False)
    assert d.edit.changed == 2
    var moved = d.edit.path._knots.copy()
    assert moved[4].out_x == 37 and moved[5].in_y == 22 and moved[7].loop == 4
    d.action(book,pts.MEAN_Y)
    assert d.edit.path._knots == moved
    d.action(book,pts.ALL)
    d.action(book,pts.BOTH)
    assert d.message and d.edit.path._knots == moved and d.edit.changed == 2
    d.action(book,pts.RESET)
    assert d.edit.path._knots == original and not d.edit.changed
    d.action(book,pts.ADD)
    d.action(book,pts.LOOP)
    _ = d.sample(book,InkSample(1,60,20),1,False,True,False,False)
    _ = d.sample(book,InkSample(1,105,20),1,False,False,False,False)
    _ = d.sample(book,InkSample(1,105,35),1,False,False,False,False)
    _ = d.sample(book,InkSample(1,60,35),1,False,False,True,False)
    assert d.edit.count == 3 and d.edit.chosen[2] and d.edit.chosen[4] and d.edit.chosen[5]
    d.action(book,pts.MEAN_X)
    assert d.edit.path._knots[2].x == 170.0/3 or abs(d.edit.path._knots[2].x-170.0/3) < 1e-12
    assert d.edit.changed == 3
    var record = wire.encode(book,0,d.edit)
    assert len(record) == 63
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,record.copy())
    assert book.curves[0]._knots == d.edit.path._knots
    assert len(book.contours) == 1 and len(book.contours[0].indices) == 3
    assert book.contours[0].alternate.count() == 3
    assert book.curves[0].even_odd and book.curves[0].compound() and book.path_paint(0).ramp == ramp
    assert book.offset(0).x == 50 and book.path_paint(0).outline == 0x11AA77FF
    book.undo()
    assert book.curves[0]._knots == original
    book.redo()
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.contour_cost == 0
    var rev = book.revision
    for i in range(7):
        var bad = record.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad[1] = 1
        elif i == 2:
            bad[5] = 7
        elif i == 3:
            bad[wire.HEADER+wire.ENTRY] = bad[wire.HEADER]
        elif i == 4:
            bad[wire.HEADER] = 8
        elif i == 5:
            for j in range(8):
                bad[wire.HEADER+2+j] = 255
        else:
            book.contour_cost = CONTOUR_HISTORY
        var failed = False
        try:
            wire.decode(book,bad)
        except:
            failed = True
        assert failed and book.can_redo() and book.revision == rev and book.curves[0]._knots == original
    book.contour_cost = 0
    d.action(book,pts.RESET)
    d.edit.toggle(100,0,1)
    d.action(book,pts.MEAN_Y)
    wire.decode(book,wire.encode(book,0,d.edit))
    assert len(book.contours) == 1 and len(book.contours[0].indices) == 2
    assert book.contour_cost == book.contours[0].charge
    assert not book.can_redo() and book.curves[0]._knots[1].y == 50


def spacing() raises:
    var book = Studio()
    var path = import_svg_path("M100.125 100L20.125 60L20.125 40L0.125 30L10.125 0",filled=False)
    var original = path._knots.copy()
    book.append_curve(path^,0x123456FF,4,0)
    var d = pts.PointsPanel(book,0,1)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.SPACE_X)
    assert d.edit.count == 5 and d.edit.changed == 3
    assert d.edit.path._knots[0] == original[0] and d.edit.path._knots[3] == original[3]
    assert d.edit.path._knots[1].x == 50.125 and d.edit.path._knots[2].x == 75.125
    assert d.edit.path._knots[4].x == 25.125
    d.action(book,pts.SPACE_Y)
    assert d.edit.path._knots[1].y == 75 and d.edit.path._knots[3].y == 25
    d.action(book,pts.LEFT)
    d.action(book,pts.SPACE_X)
    for i in range(5):
        assert d.edit.path._knots[i].x == 0.125
    d.action(book,pts.RESET)
    assert d.section == pts.SHOW and d.edit.path._knots == original
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.RIGHT)
    for i in range(5):
        assert d.edit.path._knots[i].x == 100.125
    d.action(book,pts.RESET)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.TOP)
    for i in range(5):
        assert d.edit.path._knots[i].y == 0
    d.action(book,pts.RESET)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.BOTTOM)
    for i in range(5):
        assert d.edit.path._knots[i].y == 100


def sculpting() raises:
    var book = Studio()
    var line = import_svg_path("M100 220H200H300H400H500",filled=False)
    var before = line._knots.copy()
    book.append_curve(line^,0x556677FF,8,0)
    var d = pts.PointsPanel(book,0,0)
    d.action(book,pts.ALL)
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(2,270,220),1,False,True,False,False)
    assert not d.active and d.message
    _ = d.sample(book,InkSample(2,304,222,0),1,True,True,False,False,True)
    assert d.active and d.grip == 2
    _ = d.sample(book,InkSample(2,304,142,0.25),1,True,False,False,False,True)
    assert d.edit.path._knots[1].y == 190 and d.edit.path._knots[2].y == 140
    _ = d.sample(book,InkSample(2,304,142,0.75),1,True,False,False,False,True)
    assert d.edit.path._knots[3].y == 170 and d.edit.path._knots[2].y == 140
    _ = d.sample(book,InkSample(2,304,142,0),1,True,False,True,False,True)
    assert d.edit.path._knots[1].y == 170 and d.edit.path._knots[2].y == 140
    assert d.edit.path._knots[0] == before[0] and d.edit.path._knots[4] == before[4]
    var pulled = d.edit.path._knots.copy()
    _ = d.sample(book,InkSample(3,300,140),1,False,True,False,False)
    _ = d.sample(book,InkSample(3,310,250),1,False,False,False,False)
    _ = d.sample(book,InkSample(3,310,250),1,False,False,False,True)
    assert d.edit.path._knots == pulled and d.edit.changed == 3
    wire.decode(book,wire.encode(book,0,d.edit))
    assert book.curves[0]._knots == pulled
    book.undo()
    assert book.curves[0]._knots == before
    d.action(book,pts.RESET)
    d.action(book,pts.ALL)
    d.edit.toggle(400,220,1)
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(4,300,220),1,True,True,False,False)
    _ = d.sample(book,InkSample(4,300,140),1,True,False,True,False)
    assert d.edit.path._knots[1].y == 180 and d.edit.path._knots[2].y == 140
    assert d.edit.path._knots[3] == before[3] and d.edit.path._knots[4] == before[4]
    var loops = import_svg_path("M0 0H100V100H0Z M10 10H30V30H10Z",filled=True)
    var original = loops._knots.copy()
    book.append_curve(loops^,0x226655FF,1,0,filled=True)
    d = pts.PointsPanel(book,1,0)
    d.action(book,pts.ALL)
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(1,0,0),1,False,True,False,False)
    _ = d.sample(book,InkSample(1,-20,-40),1,False,False,True,False)
    assert d.edit.path._knots[1].x == 90 and d.edit.path._knots[3].y == 80
    assert d.edit.path._knots[0].x == -20 and d.edit.changed == 3
    for i in range(4,8):
        assert d.edit.path._knots[i] == original[i]
    var cord = import_svg_path("M0 0C0 100 100 100 100 0L200 0L200 0",filled=False)
    book.append_curve(cord^,0x556677FF,8,0)
    d = pts.PointsPanel(book,2,0)
    d.action(book,pts.ALL)
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(2,0,0),1,False,True,False,False)
    _ = d.sample(book,InkSample(2,0,100),1,False,False,True,False)
    var q = d.edit.path._knots[1]
    assert q.y > 25 and q.y < 28 and q.in_y == 100+q.y
    assert d.edit.path._knots[2].y == 0 and d.edit.path._knots[3].y == 0
    d.action(book,pts.RESET)
    d.edit.toggle(0,0,1)
    d.edit.chosen[2] = True
    d.edit.chosen[3] = True
    d.edit.count = 2
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(2,200,0),1,False,True,False,False)
    _ = d.sample(book,InkSample(2,200,50),1,False,False,True,False)
    assert d.edit.path._knots[2].y == 50 and d.edit.path._knots[3].y == 50


def transformations() raises:
    var book = Studio()
    var p = import_svg_path("M180 180C240 110 330 110 380 200L540 180L540 420H180Z",filled=True)
    var before = p._knots.copy()
    book.append_curve(p^,0x225588FF,1,0,filled=True)
    var d = pts.PointsPanel(book,0,0)
    d.action(book,turn.SHOW)
    d.action(book,turn.RIGHT)
    var k = d.edit.path._knots[0]
    assert k.x == 180 and k.y == 180 and k.out_x == 250 and k.out_y == 240
    assert d.turning.value().ready
    d.action(book,turn.SET)
    assert d.edit.changed == 1
    var handles = wire.encode(book,0,d.edit)
    assert len(handles) == 59 and handles[0] == wire.HANDLES
    var r = Recovery()
    r.has_header = True
    r.apply(book,handles.copy())
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before
    for i in range(7):
        var bad = handles.copy()
        if i == 0:
            bad[0] = wire.RECORD
        elif i == 1:
            bad.append(1)
        elif i == 2:
            _ = bad.pop()
        elif i == 3:
            bad[wire.HEADER+1] = 0
        elif i == 4:
            for j in range(8):
                bad[wire.HEADER+wire.ENTRY+j] = 255
        elif i == 5:
            bad[wire.HEADER] = 5
        else:
            bad[7] = 2
        var failed = False
        try:
            r.apply(book,bad^)
        except:
            failed = True
        assert failed and book.curves[0]._knots == before and book.can_redo()
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(1,100,100),1,False,True,False,False)
    _ = d.sample(book,InkSample(1,160,150),1,False,False,True,False)
    assert d.edit.path._knots[0].out_x == 310 and d.edit.path._knots[0].out_y == 290
    d.edit.toggle(540,180,1)
    d.action(book,pts.MEAN_Y)
    assert d.edit.path._knots[0].out_y == 265 and d.edit.changed == 2
    var mixed = wire.encode(book,0,d.edit)
    assert len(mixed) == 77 and mixed[0] == wire.HANDLES
    wire.decode(book,mixed)
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before
    d.action(book,pts.RESET)
    d.edit.toggle(380,200,1)
    d.action(book,turn.SHOW)
    assert d.turning.value().pivot.x == 280 and d.turning.value().pivot.y == 190
    d.action(book,turn.RIGHT)
    var q = d.edit.path._knots.copy()
    assert q[0].x == 290 and q[0].y == 90 and q[0].out_x == 360 and q[0].out_y == 150
    assert q[1].x == 270 and q[1].y == 290 and q[1].in_x == 360 and q[1].in_y == 240
    assert q[2] == before[2] and q[3] == before[3] and q[4] == before[4]
    _ = d.sample(book,InkSample(1,200,220),1,True,True,False,False)
    assert d.edit.path._knots[0].x == 240 and d.edit.path._knots[0].y == 200
    _ = d.sample(book,InkSample(1,250,240),1,True,False,False,True)
    assert d.edit.path._knots == q and not d.active
    d.action(book,turn.HALF)
    assert d.edit.path._knots[0].x == 285 and d.edit.path._knots[0].y == 140
    d.action(book,turn.DOUBLE)
    assert d.edit.path._knots == q
    d.action(book,turn.FLIP_X)
    assert d.edit.path._knots[0].x == 290 and d.edit.path._knots[0].y == 290
    d.action(book,turn.FLIP_Y)
    assert d.edit.path._knots[0].x == 270 and d.edit.path._knots[0].y == 290
    d.action(book,turn.BACK)
    assert d.edit.path._knots == before and not d.edit.changed
    d.action(book,turn.SHOW)
    d.action(book,turn.ANGLE,0.75)
    assert d.edit.path._knots == q
    d.action(book,turn.SCALE,0)
    assert d.turning.value().percent == 25
    d.action(book,turn.SCALE,1)
    assert d.turning.value().percent == 200
    d.turning.value().pivot = InkVertex(1e12,1e12,0)
    d.update_turn(book)
    assert d.message and not d.turning.value().ready and d.edit.path._knots == before
    d.action(book,turn.CENTER)
    assert d.turning.value().ready
    d.action(book,turn.SET)
    assert d.edit.changed == 2
    d.action(book,turn.SHOW)
    d.action(book,turn.LEFT)
    d.action(book,turn.HALF)
    d.action(book,turn.SET)
    assert not d.edit.changed and d.edit.path._knots == before


def insertion() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C0 -100 100 -100 100 0V100H0Z M20 20V45H45V20Z",filled=True)
    # Give the seam a cubic directly. SVG's explicit return to the start
    # would add a separate knot followed by a zero-length closing line.
    p._knots[3].outgoing = BezierKind.CUBIC
    p._knots[3].out_x = -100
    p._knots[0].in_x = -100
    p.even_odd = True
    var before = p._knots.copy()
    book.append_curve(p^,0x445599FF,2,0,filled=True)
    assert book.move_marks([0],90,140)
    var d = pts.PointsPanel(book,0,6)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    d.action(book,pts.MID)
    assert d.edit.path.count() == 16 and d.edit.focus == 12 and d.edit.count == 16
    assert d.edit.path._knots[7].loop == 8 and d.edit.path._knots[15].loop == 8
    assert d.edit.path.even_odd and d.edit.path.closed
    for i in range(8):
        var old = book.curves[0].segment(i)
        for j in range(33):
            var t = Float64(j)/32
            var a = old.at(t)
            var b = d.edit.path.segment(2*i+Int(j>=16)).at(2*t-Float64(Int(j>=16)))
            assert abs(a.x-b.x) < 1e-12 and abs(a.y-b.y) < 1e-12
    d.action(book,pts.NEW_ONLY)
    d.action(book,pts.MID)
    assert d.edit.path.count() == 32 and d.edit.count == 16 and d.edit.focus == 24
    for i in range(32):
        assert d.edit.chosen[i] == Bool(i%2)
    d.action(book,pts.MID)
    assert d.edit.path.count() == 32 and d.message == "No selected edge to split"
    d.action(book,pts.ALIGN)
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(4,30,30),1,False,True,False,False)
    _ = d.sample(book,InkSample(4,40,43),1,False,False,True,False)
    assert d.edit.path._knots[31].x == 36.25 and d.edit.path._knots[31].y == 33
    d.action(book,pts.SPACE_Y)
    d.action(book,turn.SHOW)
    d.action(book,turn.RIGHT)
    d.action(book,turn.SET)
    assert d.edit.changed and d.edit.path.count() == 32
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,sw.encode(0,d.edit.path,sw.WARP))
    assert book.offset(0).x == 90 and book.offset(0).y == 140
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    d.action(book,pts.RESET)
    assert d.edit.focus == 6 and d.edit.count == 1 and d.section == pts.SHOW and not d.new_only
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    d.action(book,pts.AT_TOP)
    assert d.edit.path.count() == 9 and d.edit.path._knots[1].y == -75
    d.action(book,pts.AT_TOP)
    assert d.edit.path.count() == 9 and d.message
    d.action(book,pts.AT_LEFT)
    assert d.edit.path.count() == 10 and d.edit.path._knots[5].x == -75
    assert d.edit.path._knots[5].loop == 6 and d.edit.path._knots[9].loop == 4
    d.action(book,pts.RESET)
    d.edit.toggle(45,45,1)
    d.edit.toggle(0,0,1)
    d.edit.toggle(0,100,1)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    d.action(book,pts.MID)
    assert d.edit.path.count() == 9 and d.edit.path._knots[4].loop == 5
    assert d.edit.path._knots[8].loop == 4 and d.edit.focus == 7
    var wave = import_svg_path("M0 0C100 100 -100 -100 0 0.01C0 1 0 2 0 3")
    var s = wave.segment(0)
    var l = parameter(s,Insertion.LEFT)
    var r = parameter(s,Insertion.RIGHT)
    assert abs(s.at(l).x+28.86751345948) < 1e-10 and abs(s.at(r).x-28.86751345948) < 1e-10
    assert parameter(s,Insertion.TOP) > 0.7 and parameter(s,Insertion.BOTTOM) < 0.3
    assert not parameter(wave.segment(1),Insertion.LEFT)
    assert not parameter(wave.segment(1),Insertion.BOTTOM)
    var slow = import_svg_path("M0 0C1 1 0 2 1 3C2 3.00001 3 3.00001 4 3")
    assert not parameter(slow.segment(0),Insertion.RIGHT)
    assert not parameter(slow.segment(0),Insertion.LEFT)
    assert parameter(slow.segment(1),Insertion.BOTTOM) == 0.5


def half_length() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C0 0 0 0 80 0V90H0Z",filled=True)
    var before = p._knots.copy()
    book.append_curve(p^,0x445599FF,2,0,filled=True)
    var d = pts.PointsPanel(book,0,0)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    assert pts.control(0,True,pts.INSERT) == pts.MID
    assert pts.control(1,True,pts.INSERT) == pts.DIVIDE
    assert pts.control(6,True,pts.INSERT) == pts.NEW_ONLY
    d.action(book,pts.NEW_ONLY)
    d.edit.toggle(80,0,1)
    d.action(book,pts.DIVIDE)
    assert d.edit.count == 1 and d.edit.path.count() == 5 and d.edit.chosen[1]
    assert abs(d.edit.path._knots[1].x-40) < 1e-9 and book.curves[0]._knots == before
    d.action(book,pts.DIVIDE)
    assert d.message == "No selected edge to split" and d.edit.path.count() == 5
    assert not d.cancel_drag(book)
    var split = d.edit.path._knots.copy()
    d.action(book,pts.ALIGN)
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(27,40,0),1,True,True,False,False)
    assert d.sample(book,InkSample(27,40,12),1,True,False,False,False)
    assert d.active and d.edit.path._knots[1].y == 12
    assert d.cancel_drag(book)
    assert not d.sample(book,InkSample(27,30,27),2,True,False,True,False)
    assert not d.active and d.edit.path._knots == split and d.edit.changed == 5
    d.action(book,pts.RESET)
    assert not d.edit.changed and d.edit.path._knots == before


def divided_edges() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C0 0 0 0 90 0V120H0Z",filled=True)
    book.append_curve(p^,0x445599FF,2,0,filled=True)
    var d = pts.PointsPanel(book,0,0)
    d.action(book,pts.MORE)
    assert d.parts == 2
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    assert pts.control(0,False,pts.INSERT) == pts.FEWER
    assert pts.control(1,False,pts.INSERT) == pts.MORE
    for _ in range(34):
        d.action(book,pts.MORE)
    assert d.parts == 32 and not d.edit.changed
    d.action(book,pts.RESET)
    assert d.parts == 2
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    d.action(book,pts.FEWER)
    assert d.parts == 2 and not d.edit.changed
    d.action(book,pts.MORE)
    d.action(book,pts.MORE)
    d.action(book,pts.FEWER)
    assert d.parts == 3 and not d.edit.changed
    d.action(book,pts.NEW_ONLY)
    d.action(book,pts.DIVIDE)
    assert d.edit.count == 8 and d.edit.path.count() == 12
    for i in range(3):
        assert abs(d.edit.path._knots[i].x-30*Float64(i)) < 1e-9
    d.action(book,pts.MID)
    assert d.edit.count == 4 and d.edit.path.count() == 16
    d.action(book,pts.INSERT)
    assert d.section == pts.ALIGN and pts.control(0,False,d.section) == pts.HANDLES
    assert book.curves[0].count() == 4


def selected_corners() raises:
    var book = Studio()
    var path = import_svg_path("M0 0H100V100H0Z M20 20H50V50H20Z",filled=True)
    path.even_odd = True
    var before = path._knots.copy()
    var ramp = Gradient(0xAA55CCFF,0,0,100,40)
    book.append_curve(path^,0x441199FF,3,0,True,True,0x11AA77FF,ramp)
    assert book.move_marks([0],50,10)
    var d = pts.PointsPanel(book,0,7)
    d.edit.toggle(0,0,1)
    d.edit.toggle(20,20,1)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    d.action(book,pc.SHOW)
    assert d.shown().count() == 11 and d.rounding.value().limited == 2
    assert d.shown()._knots[4].loop == 5 and d.shown()._knots[10].loop == 6
    var initial = d.shown()._knots.copy()
    _ = d.sample(book,InkSample(2,300,300),1,True,True,False,False)
    assert not d.active
    _ = d.sample(book,InkSample(2,78,38),1,True,True,False,False)
    assert d.active and d.grip == 0
    assert not d.sample(book,InkSample(3,95,55),1,True,False,True,False)
    assert d.sample(book,InkSample(2,95,55),1,True,False,False,False)
    assert d.rounding.value().size == 40 and d.shown()._knots[0].y == 40
    assert d.sample(book,InkSample(2,95,55),1,True,False,False,True)
    assert d.shown()._knots == initial and not d.active
    d.action(book,pc.SLIDER,1)
    assert d.rounding.value().limited == 3
    d.action(book,pc.INVERTED)
    d.action(book,pc.SLIDER,0)
    assert d.rounding.value().limited == 0
    d.action(book,pc.BACK)
    assert d.shown()._knots == before and d.edit.count == 3 and d.edit.focus == 7
    d.action(book,pc.SHOW)
    d.rounding.value().size = 0
    d.update_corners(book)
    assert not d.rounding.value().ready and d.shown()._knots == before
    d.action(book,pc.SET)
    assert d.rounding and not d.edit.changed
    d.action(book,pc.MORE)
    d.action(book,pc.BEVEL)
    d.action(book,pc.SET)
    assert not d.rounding and d.edit.count == 6 and d.edit.focus == 9
    assert d.edit.path._knots[0].y == 1 and d.edit.path._knots[1].x == 1
    for i in range(11):
        assert d.edit.chosen[i] == (i < 2 or i == 5 or i == 6 or i >= 9)
    assert d.edit.path.closed and d.edit.path.even_odd
    assert d.edit.path._knots[2] == before[1]
    d.action(book,pts.ALIGN)
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(4,20,20),1,False,True,False,False)
    _ = d.sample(book,InkSample(4,24,25),1,False,False,True,False)
    assert d.edit.path._knots[0].x == 4 and d.edit.path._knots[0].y == 6
    assert d.edit.path._knots[2] == before[1]
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,sw.encode(0,d.edit.path,sw.WARP))
    assert book.curves[0]._knots == d.edit.path._knots and book.curves[0].even_odd
    assert book.path_paint(0).outline == 0x11AA77FF and book.offset(0).x == 50
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == d.edit.path._knots

    var line = import_svg_path("M0 0H30H60V40C70 40 70 10 80 10V80")
    book.append_curve(line^,0x551133FF,3,0)
    var edge = pts.PointsPanel(book,1,0)
    edge.action(book,pts.ALIGN)
    edge.action(book,pts.HANDLES)
    edge.action(book,pc.SHOW)
    assert not edge.rounding and edge.message
    edge.action(book,pts.ALL)
    edge.action(book,pc.SHOW)
    assert len(edge.rounding.value().sites) == 1 and edge.rounding.value().sites[0].source == 2
    edge.action(book,pc.SET)
    assert edge.edit.count == 7 and edge.edit.path.count() == 7
    assert edge.edit.path._knots[4] == book.curves[1]._knots[3]


def corner_cost(mut book: Studio, n: Int) raises:
    var path = BezierPath()
    for i in range(2048):
        path.append_line(Float64(i),Float64(i%2))
    path.set_closed(True)
    book.append_curve(path^,0x125e98FF,2,0)
    var d = pts.PointsPanel(book,n,0)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    var t = perf_counter_ns()
    d.action(book,pc.SHOW)
    var t1 = perf_counter_ns()
    assert d.shown().count() == 4096
    assert pc.stride(d.rounding.value()) == 32
    for i in range(32):
        d.action(book,pc.SLIDER,Float32(i)/31)
        assert d.rounding.value().ready
    var t2 = perf_counter_ns()
    d.action(book,pc.SET)
    assert d.edit.count == 4096
    d.action(book,pc.SHOW)
    assert d.message == "Select corners between straight lines" and not d.rounding
    print(n,"older marks. 2048 corners first, mean preview ns",t1-t,(t2-t1)//32)


def double_ring(mut book: Studio, n: Int) raises:
    var ring = BezierPath()
    for i in range(2048):
        ring.append_line(Float64(i),Float64(i%11))
    ring.set_closed(True)
    book.append_curve(ring^,0x445599FF,2,0)
    var d = pts.PointsPanel(book,n,2047)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.INSERT)
    var start = perf_counter_ns()
    d.action(book,pts.MID)
    var finish = perf_counter_ns()
    assert d.edit.count == 4096 and d.edit.focus == 4094
    var first = d.edit.path._knots.copy()
    d.action(book,pts.MID)
    assert d.message and d.edit.path._knots == first and d.edit.count == 4096
    d.action(book,pts.HANDLES)
    d.action(book,pc.SHOW)
    assert d.message == "Too many points for corners" and not d.rounding
    assert d.edit.path._knots == first
    # Operate on the expanded draft, including the new seam vertex.
    d.action(book,pts.ALIGN)
    d.action(book,pts.ALIGN)
    d.action(book,pts.SELECT)
    assert d.section == pts.SELECT
    d.edit.select(False)
    d.edit.toggle(0,0,0.1)
    assert d.edit.count == 1
    var step_start = perf_counter_ns()
    for _ in range(100):
        d.action(book,pts.GROW)
        assert d.edit.count == 3 and d.edit.chosen[4095] and d.edit.chosen[0] and d.edit.chosen[1]
        d.action(book,pts.SHRINK)
    print("Mean selection step ns",(perf_counter_ns()-step_start)//200)
    assert d.edit.count == 1 and d.edit.chosen[0] and d.edit.changed == 4096
    assert d.edit.path._knots == first
    var t2 = perf_counter_ns()
    var data = sw.encode(n,d.edit.path,sw.WARP)
    var t3 = perf_counter_ns()
    sw.decode(book,data)
    var t4 = perf_counter_ns()
    assert book.curves[1]._knots == first
    book.undo()
    assert book.curves[1].count() == 2048
    book.redo()
    assert book.curves[1]._knots == first
    print(n,"older marks. Doubled ring / encode / apply ns",finish-start,t3-t2,t4-t3,"bytes",len(data))


def shaping() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C10 20 30 40 60 0L120 0L210 0")
    p._knots[0].in_y = 68
    p._knots[3].out_y = 93
    p._knots[1].out_x = 900
    p._knots[2].in_x = -400
    var before = p._knots.copy()
    book.append_curve(p^,0x445599FF,2,0)
    var d = pts.PointsPanel(book,0,1)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    d.action(book,pts.LINE)
    assert d.edit.changed == 0
    d.action(book,pts.SMOOTH)
    var k = d.edit.path._knots[1]
    assert k.in_x == 30 and k.in_y == 40 and k.out_x == 72 and k.out_y == -16
    assert d.edit.path._knots[2].in_x == 120 and d.edit.path._knots[2].in_y == 0
    assert d.edit.path._knots[0] == before[0] and d.edit.path._knots[3] == before[3]
    d.action(book,pts.SYMMETRIC)
    k = d.edit.path._knots[1]
    assert k.in_x == 39 and k.in_y == 28 and k.out_x == 81 and k.out_y == -28
    d.action(book,pts.CORNER)
    assert d.edit.path._knots[1].in_x == 60 and d.edit.path._knots[1].out_x == 60
    d.action(book,pts.RESET)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    d.action(book,pts.CURVE)
    assert d.edit.path._knots[0] == before[0] and d.edit.path._knots[1].in_y == 40
    assert d.edit.path._knots[1].out_x == 80 and d.edit.path._knots[2].in_x == 100
    assert d.edit.path._knots[2].out_x == 150 and d.edit.path._knots[3].in_x == 180
    assert d.edit.path._knots[3].outgoing == BezierKind.LINE
    d.action(book,pts.CURVE)
    assert d.message == "No edge changed"
    var record = wire.encode(book,0,d.edit)
    assert record[0] == wire.KINDS and len(record) == 159
    var r = Recovery()
    r.has_header = True
    r.apply(book,record.copy())
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before
    for i in range(7):
        var bad = record.copy()
        if i == 0:
            bad[0] = wire.HANDLES
        elif i == 1:
            _ = bad.pop()
        elif i == 2:
            bad[wire.HEADER+1] = UInt8((wire.EXPLICIT+wire.KIND_MASK)>>8)
        elif i == 3:
            bad[wire.HEADER+1] = UInt8((wire.EXPLICIT+wire.TO_LINE)>>8)
        elif i == 4:
            bad[wire.HEADER+1] = UInt8(wire.EXPLICIT>>8)
            bad[wire.HEADER+51] = UInt8(wire.EXPLICIT>>8)
        elif i == 5:
            bad[wire.HEADER+101] = UInt8((wire.EXPLICIT+wire.TO_CURVE)>>8)
        else:
            bad[wire.HEADER+1] = UInt8((wire.EXPLICIT+wire.TO_CURVE+4096)>>8)
        var failed = False
        try:
            r.apply(book,bad^)
        except:
            failed = True
        assert failed and book.can_redo() and book.curves[0]._knots == before
    d.action(book,pts.RESET)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    d.action(book,pts.LINE)
    d.action(book,pts.CORNER)
    assert d.edit.changed == 1 and d.edit.path._knots[0].in_y == 68
    assert d.edit.path._knots[3].out_y == 93
    var line = wire.encode(book,0,d.edit)
    assert len(line) == 27 and line[0] == wire.KINDS
    r.apply(book,line.copy())
    assert book.curves[0]._knots[0].outgoing == BezierKind.LINE
    assert len(book.contours[0].indices) == 1
    book.undo()
    assert book.curves[0]._knots == before
    d.action(book,pts.SMOOTH)
    assert d.edit.path._knots[0].out_x == 20 and d.edit.path._knots[0].out_y == 0
    assert d.edit.path._knots[3].in_x == 180 and d.edit.path._knots[3].outgoing == BezierKind.LINE
    assert d.edit.path._knots[1].in_x == 40 and d.edit.path._knots[1].out_x == 80
    d.action(book,pts.ALIGN)
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(1,0,0),1,False,True,False,False)
    _ = d.sample(book,InkSample(1,30,12),1,False,False,True,False)
    assert d.edit.path._knots[1].in_x == 70 and d.edit.path._knots[1].out_x == 110
    assert d.edit.path._knots[1].out_y == 12
    d.action(book,pts.SCULPT)
    _ = d.sample(book,InkSample(1,90,12),1,False,True,False,False)
    _ = d.sample(book,InkSample(1,90,32),1,False,False,True,False)
    assert d.edit.path._knots[1].out_y == 32
    d.action(book,turn.SHOW)
    d.action(book,turn.FLIP_X)
    d.action(book,turn.SET)
    assert d.edit.path._knots[1].out_x == d.edit.path._knots[1].x-20
    wire.decode(book,wire.encode(book,0,d.edit))
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    assert book.curves[0]._knots == before
    var ring = import_svg_path("M0 0H300V240H0Z M30 30H150V150H30Z",filled=True)
    ring.even_odd = True
    book.append_curve(ring^,0x445599FF,2,0,filled=True)
    var hole = pts.PointsPanel(book,1,4)
    hole.action(book,pts.ALIGN)
    hole.action(book,pts.HANDLES)
    hole.action(book,pts.SMOOTH)
    var h = hole.edit.path._knots[4]
    assert h.in_x < 30 and h.in_y > 30 and abs(h.in_x+h.in_y-60)<1e-10
    assert hole.edit.path._knots[7].outgoing == BezierKind.CUBIC
    assert hole.edit.path._knots[7].loop == 4 and hole.edit.path._knots[3] == book.curves[1]._knots[3]
    hole.edit.toggle(30,150,1)
    hole.action(book,pts.LINE)
    assert hole.edit.path._knots[7].outgoing == BezierKind.LINE
    assert hole.edit.path._knots[4].outgoing == BezierKind.CUBIC
    hole.action(book,pts.INSERT)
    hole.action(book,pts.MID)
    hole.action(book,pts.HANDLES)
    hole.action(book,pts.CURVE)
    assert hole.edit.count == 3 and hole.edit.path._knots[8].loop == 5
    assert hole.edit.path._knots[8].outgoing == BezierKind.CUBIC
    var lens = import_svg_path("M0 0C0 120 120 120 120 0Z",filled=True)
    book.append_curve(lens^,0x445599FF,2,0,filled=True)
    var pair = pts.PointsPanel(book,2,0)
    pair.action(book,pts.ALL)
    pair.action(book,pts.ALIGN)
    pair.action(book,pts.HANDLES)
    pair.action(book,pts.SYMMETRIC)
    assert pair.edit.path._knots[1].outgoing == BezierKind.CUBIC
    var prior = pair.edit.path._knots.copy()
    pair.action(book,pts.CORNER)
    assert pair.message == "Cannot reshape these points" and pair.edit.path._knots == prior


def handle_pulls() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C60 0 120 0 180 0C180 30 240 60 240 120L300 180")
    p._knots[2].out_x = 900
    p._knots[3].in_x = -900
    book.append_curve(p^,0x445599FF,2,0)
    assert book.move_marks([0],50,100)
    var d = pts.PointsPanel(book,0,1)
    d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    d.action(book,pts.SCOPE)
    assert d.scope == HandleScope.SIDE
    # Local incoming control (120,0). Begin slightly off-center on a translated path.
    _ = d.sample(book,InkSample(5,172,104),1,True,True,False,False)
    assert d.pulling and d.pulling.value().grip == Grip(1,True)
    _ = d.sample(book,InkSample(6,100,500),1,True,False,True,False)
    _ = d.sample(book,InkSample(5,100,500),1,False,False,True,False)
    assert d.active and d.edit.path._knots == book.curves[0]._knots
    _ = d.sample(book,InkSample(5,180,115),1,True,False,False,False)
    _ = d.sample(book,InkSample(5,232,-16),1,True,False,True,False)
    assert not d.active and not d.pulling and d.edit.changed == 2
    assert d.edit.path._knots[1].in_x == 180 and d.edit.path._knots[1].in_y == -120
    assert d.edit.path._knots[1].out_x == 180 and d.edit.path._knots[1].out_y == 30
    assert d.edit.path._knots[2].in_x == 360 and d.edit.path._knots[2].in_y == 120
    assert d.edit.path._knots[2].out_x == 900 and d.edit.path._knots[3].in_x == -900
    var prior = d.edit.path._knots.copy()
    d.action(book,pts.SCOPE)
    for i in range(3):
        _ = d.sample(book,InkSample(5,110,100),1,True,True,False,False)
        _ = d.sample(book,InkSample(5,50,160),1,True,False,False,False)
        assert d.edit.path._knots[1].in_x == 300 and d.edit.path._knots[1].in_y == 0
        assert d.edit.path._knots[1].out_x == 150 and d.edit.path._knots[1].out_y == 0
        assert d.edit.path._knots[2].out_x == 900 and d.edit.path._knots[3].in_x == -900
        if i == 0:
            _ = d.sample(book,InkSample(5,0,0),1,True,False,False,True)
        elif i == 1:
            _ = d.sample(book,InkSample(5,1e13,0),1,True,False,True,False)
        else:
            _ = d.sample(book,InkSample(5,1e12,100),1,True,False,True,False)
        assert not d.active and not d.pulling and d.edit.path._knots == prior and d.edit.changed == 2
    d.action(book,pts.SCOPE)
    assert d.scope == HandleScope.SINGLE
    _ = d.sample(book,InkSample(6,110,100),1,False,True,False,False)
    _ = d.sample(book,InkSample(6,111,100),1,False,False,True,False)
    assert d.edit.path._knots == prior and d.edit.count == 4
    _ = d.sample(book,InkSample(6,110,100),1,False,True,False,False)
    _ = d.sample(book,InkSample(6,-10,100),1,False,False,True,False)
    assert d.edit.path._knots[0].out_x == -60 and d.edit.path._knots[1] == prior[1]
    d.action(book,pts.ALIGN)
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(6,0,0),1,False,True,False,False)
    _ = d.sample(book,InkSample(6,15,30),1,False,False,True,False)
    assert d.edit.path._knots[0].out_x == -45 and d.edit.path._knots[2].in_y == 150
    wire.decode(book,wire.encode(book,0,d.edit))
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    var lens = import_svg_path("M0 0C0 120 120 120 120 0Z",filled=True)
    book.append_curve(lens^,0x445599FF,2,0,filled=True)
    var pair = pts.PointsPanel(book,1,0)
    pair.action(book,pts.ALL)
    pair.action(book,pts.ALIGN)
    pair.action(book,pts.HANDLES)
    pair.action(book,pts.SCOPE)
    pair.action(book,pts.SCOPE)
    _ = pair.sample(book,InkSample(2,0,120),1,True,True,False,False)
    _ = pair.sample(book,InkSample(2,0,0),1,True,False,True,False)
    assert pair.message == "Cannot stretch these handles" and pair.edit.changed == 0
    assert pair.edit.path._knots == book.curves[1]._knots
    assert guides[False](pair.edit,0.05,0,120).knot == -1
    assert guides[False](pair.edit,1,120,120) == Grip(1,True)
    assert guides[False](pair.edit,1,0,0).knot == -1
    pair.action(book,pts.INSERT)
    pair.action(book,pts.MID)
    pair.action(book,pts.HANDLES)
    assert pair.edit.path.count() == 4
    var overlap = import_svg_path("M100 100C100 160 106 104 200 100")
    book.append_curve(overlap^,0x445599FF,2,0)
    var covered = pts.PointsPanel(book,2,0)
    covered.action(book,pts.ALL)
    assert guides[False](covered.edit,1,106,104).knot == -1
    assert guides[False](covered.edit,1,108,104) == Grip(1,True)
    var inserted = HandlePull(pair.edit,Grip(0,False),HandleScope.BOTH)
    inserted.preview(pair.edit,15,10)
    inserted.finish(pair.edit,book,1)
    assert pair.edit.changed == 4 and pair.edit.path._knots[0].out_y == 70


def pull_cost(mut book: Studio, n: Int, scope: HandleScope) raises:
    var d = pts.PointsPanel(book,n,0)
    d.action(book,pts.ALL)
    var k = d.edit.path._knots[0]
    assert guides[False](d.edit,200,k.out_x,k.out_y) == Grip(0,False)
    k = d.edit.path._knots[1]
    assert guides[False](d.edit,200,k.out_x,k.out_y).knot == -1
    var t = perf_counter_ns()
    var pull = HandlePull(d.edit,Grip(0,False),scope)
    var t1 = perf_counter_ns()
    for i in range(100):
        pull.preview(d.edit,0,Float64(i+1)/500)
    var t2 = perf_counter_ns()
    pull.finish(d.edit,book,n)
    var t3 = perf_counter_ns()
    assert d.edit.changed == (1 if scope == HandleScope.SINGLE else 4096)
    var data = wire.encode(book,n,d.edit)
    assert data[0] == wire.HANDLES
    wire.decode(book,data)
    assert book.curves[0]._knots == d.edit.path._knots
    book.undo()
    print("Handle pull",d.edit.changed,"nodes. Start, mean sample, finish ns",t1-t,(t2-t1)//100,t3-t2,"bytes",len(data))


def shape_cost(mut book: Studio, n: Int, all_points: Bool) raises:
    var d = pts.PointsPanel(book,n,100)
    if all_points:
        d.action(book,pts.ALL)
    d.action(book,pts.ALIGN)
    d.action(book,pts.HANDLES)
    var t = perf_counter_ns()
    d.action(book,pts.CURVE if all_points else pts.SMOOTH)
    var t1 = perf_counter_ns()
    assert d.edit.changed == (4096 if all_points else 2)
    var record = wire.encode(book,n,d.edit)
    var t2 = perf_counter_ns()
    var before = book.contour_cost
    wire.decode(book,record)
    var t3 = perf_counter_ns()
    assert book.curves[0]._knots == d.edit.path._knots
    print("Shape",d.edit.count,"nodes. Draft, encode, replay ns",t1-t,t2-t1,t3-t2,
          "bytes",len(record),"history units",book.contour_cost-before)
    if all_points:
        pull_cost(book,n,HandleScope.SINGLE)
        pull_cost(book,n,HandleScope.BOTH)
    book.undo()


def large(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    var p = BezierPath()
    for i in range(4096):
        p.append_line(Float64(i),Float64(i%7))
    book.append_curve(p^,0x445599FF,2,0)
    var full = book.curves[0]._knots.capacity()+8
    var before = book.curves[0]._knots.copy()
    var samples = book.curve_samples_used
    var t = perf_counter_ns()
    var d = pts.PointsPanel(book,n,2)
    d.edit.toggle(4095,0,1)
    assert d.edit.count == 2
    d.action(book,pts.MOVE)
    _ = d.sample(book,InkSample(1,20,0),1,True,True,False,False)
    var t1 = perf_counter_ns()
    for i in range(100):
        _ = d.sample(book,InkSample(1,32,Float64(i)),1,True,False,False,False)
    var t2 = perf_counter_ns()
    _ = d.sample(book,InkSample(1,33,10),1,True,False,True,False)
    var t3 = perf_counter_ns()
    var data = wire.encode(book,n,d.edit)
    var t4 = perf_counter_ns()
    wire.decode(book,data)
    var t5 = perf_counter_ns()
    assert book.curves[0]._knots == d.edit.path._knots and len(data) == 45
    assert book.curves[0]._knots[2].x == 15 and book.curves[0]._knots[4095].x == 4108
    var cost = book.contour_cost
    assert cost == 11 and full >= 4104
    assert len(book.contours[0].indices) == 2
    assert book.contours[0].indices[0] == 2 and book.contours[0].indices[1] == 4095
    for _ in range(3):
        book.undo()
        assert book.contour_cost == 0 and book.curves[0]._knots == before
        assert book.curve_knots_used == 4096 and book.curve_samples_used == samples
        book.redo()
        assert book.contour_cost == cost and book.curves[0]._knots == d.edit.path._knots
    for i in range(254):
        assert d.loop.append(Float64(i*17),-10-Float64(i%2))
    assert d.loop.append(4600,20) and d.loop.append(-1,20)
    var t6 = perf_counter_ns()
    d.edit.region(0,0,0,0,d.loop,True,False)
    var t7 = perf_counter_ns()
    assert d.edit.count == 4096
    var moved = d.edit.path._knots.copy()
    var t8 = perf_counter_ns()
    d.action(book,pts.SPACE_Y)
    var t9 = perf_counter_ns()
    assert d.edit.count == 4096 and d.edit.changed > 4000
    assert d.edit.path._knots[0].y == 0 and d.edit.path._knots[2].y == 12
    var pull = pts.PointsPanel(book,n,0)
    pull.action(book,pts.ALL)
    pull.action(book,pts.SCULPT)
    var t10 = perf_counter_ns()
    _ = pull.sample(book,InkSample(2,2048,4),1,True,True,False,False,True)
    var t11 = perf_counter_ns()
    for i in range(100):
        _ = pull.sample(book,InkSample(2,2048,Float64(i),0.75),1,True,False,False,False,True)
    var t12 = perf_counter_ns()
    _ = pull.sample(book,InkSample(2,2048,100,0),1,True,False,True,False,True)
    var t13 = perf_counter_ns()
    assert pull.edit.changed >= 4094
    var group = pts.PointsPanel(book,n,0)
    group.action(book,pts.ALL)
    var t14 = perf_counter_ns()
    group.action(book,turn.SHOW)
    var t15 = perf_counter_ns()
    for i in range(100):
        group.action(book,turn.ANGLE,Float32(i+1)/100)
    var t16 = perf_counter_ns()
    assert group.turning.value().ready
    group.action(book,turn.SET)
    var t17 = perf_counter_ns()
    assert group.edit.changed == 4096
    var all_points = pts.PointsPanel(book,n,0)
    all_points.action(book,pts.ALL)
    all_points.action(book,pts.MOVE)
    _ = all_points.sample(book,InkSample(2,0,0),1,True,True,False,False)
    _ = all_points.sample(book,InkSample(2,20,13),1,True,False,True,False)
    wire.decode(book,wire.encode(book,n,all_points.edit))
    assert len(book.contours) == 2 and not len(book.contours[1].indices)
    assert book.contour_cost == cost+full and book.curves[0]._knots == all_points.edit.path._knots
    book.undo()
    assert book.contour_cost == cost and book.curves[0]._knots == moved
    book.undo()
    assert book.curves[0]._knots == before and book.contour_cost == 0
    book.redo()
    book.redo()
    assert book.curves[0]._knots == all_points.edit.path._knots
    print(n,"older marks. 4096 anchors. Start / mean drag / finish / encode / apply / lasso ns",
          t1-t,(t2-t1)//100,t3-t2,t4-t3,t5-t4,t7-t6,"bytes",len(data),"history units sparse/full",cost,full,"spacing ns",t9-t8,
          "sculpt ns",t11-t10,(t12-t11)//100,t13-t12,
          "transform ns",t15-t14,(t16-t15)//100,t17-t16)
    shape_cost(book,n,False)
    shape_cost(book,n,True)
    double_ring(book,n+1)
    corner_cost(book,n+2)


def main() raises:
    selected_corners()
    selections()
    cases()
    spacing()
    sculpting()
    transformations()
    insertion()
    half_length()
    divided_edges()
    shaping()
    handle_pulls()
    large(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 100)
