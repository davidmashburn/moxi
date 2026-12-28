"""Editable polygon boundaries or no change, including replay and undo."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Mark
from moxi_vector.faces import Division
from moxi_vector.svg_import import import_svg_path
import contour_wire
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.boolean import BooleanOp, combine_polygons
from moxi_vector.gradient import Gradient
from moxi_vector.studio import Studio, LayerStyle, CONTOUR_HISTORY
from recovery import Recovery
import boolean_wire


def rect(x: Float64, y: Float64, w: Float64, h: Float64, reverse: Bool = False) raises -> BezierPath:
    var path = BezierPath()
    path.append_line(x,y)
    path.append_line(x if reverse else x+w,y+h if reverse else y)
    path.append_line(x+w,y+h)
    path.append_line(x+w if reverse else x,y if reverse else y+h)
    path.set_closed(True)
    return path^


def contains(path: BezierPath, x: Float64, y: Float64) -> Bool:
    var winding = 0
    var start = 0
    for i in range(path.count()):
        var a = path._knots[i]
        var b = path._knots[start if a.loop or i+1 == path.count() else i+1]
        if a.loop:
            start = i+1
        if (a.y > y) != (b.y > y) and x < a.x+(b.x-a.x)*(y-a.y)/(b.y-a.y):
            winding += 1 if b.y > a.y else -1
    return abs(winding)%2 != 0 if path.even_odd else winding != 0


def verify(a: BezierPath, b: BezierPath, op: BooleanOp, count: Int = 0) raises:
    var path = combine_polygons(a,b,0,0,op)
    assert path.closed and (count == 0 or path.count() == count)
    for i in range(-3,20):
        for j in range(-3,20):
            var x = Float64(i)+0.379
            var y = Float64(j)+0.157
            var l = contains(a,x,y)
            var r = contains(b,x,y)
            var expected = l and not r
            if op == BooleanOp.UNION:
                expected = l or r
            if op == BooleanOp.INTERSECT:
                expected = l and r
            if op == BooleanOp.EXCLUDE:
                expected = l != r
            assert contains(path,x,y) == expected


def refuses(a: BezierPath, b: BezierPath, op: BooleanOp) raises:
    var failed = False
    try:
        _ = combine_polygons(a,b,0,0,op)
    except:
        failed = True
    assert failed


def refused_record(mut book: Studio, var data: List[UInt8]) raises:
    var revision = book.revision
    var cursor = book.cursor
    var redo = book.can_redo()
    var journal = Recovery()
    journal.has_header = True
    var refused = False
    try:
        journal.apply(book,data^)
    except:
        refused = True
    assert refused and revision == book.revision and cursor == book.cursor and redo == book.can_redo()
    assert book.visible_count() == 2 and book.hidden_count == 0


def fixture() raises -> Studio:
    var book = Studio()
    book.append_curve(rect(0,0,10,10),0x112233FF,3,0,filled=True)
    book.append_curve(rect(0,0,10,10,True),0x778899FF,5,0,filled=True)
    var lower: List[Int] = [0]
    var upper: List[Int] = [1]
    assert book.move_marks(lower,50,30) and book.move_marks(upper,55,34)
    return book^


def history(op: BooleanOp) raises:
    var book = fixture()
    var before = book.curves[0]._knots.copy()
    var front = book.curves[1]._knots.copy()
    var survivor = book.boolean_paths(1,0,op)
    assert survivor == (0 if op == BooleanOp.MINUS_FRONT else 1)
    assert book.visible_count() == 1 and book.marks[1-survivor].hidden
    assert book.marks[survivor].color == UInt32(0x112233FF if survivor == 0 else 0x778899FF)
    assert book.layers[0].visibility.cached_bounds(survivor) == book.bounds(survivor)
    var pos = book.offset(survivor)
    var path = book.curves[survivor]._knots.copy()
    for i in range(17):
        for j in range(17):
            var l = i < 10 and j < 10
            var r = 5 <= i < 15 and 4 <= j < 14
            var expected = (l and not r) if op == BooleanOp.MINUS_FRONT else (r and not l)
            if op == BooleanOp.UNION:
                expected = l or r
            elif op == BooleanOp.INTERSECT:
                expected = l and r
            if op == BooleanOp.EXCLUDE:
                expected = l != r
            assert contains(book.curves[survivor],50.5+Float64(i)-pos.x,30.5+Float64(j)-pos.y) == expected
    var cold = fixture()
    var journal = Recovery()
    journal.has_header = True
    journal.apply(cold,boolean_wire.encode(1,0,op))
    assert cold.curves[survivor]._knots == path and cold.marks[1-survivor].hidden
    book.undo()
    assert book.curves[0]._knots == before and book.curves[1]._knots == front
    assert book.layers[0].visibility.cached_bounds(survivor) == book.bounds(survivor)
    assert book.visible_count() == 2 and book.layers[0].erased == 0
    refused_record(book,boolean_wire.encode(0,1,op))
    refused_record(book,boolean_wire.encode(9,0,op))
    refused_record(book,boolean_wire.encode(1,0,BooleanOp(6)))
    var short = boolean_wire.encode(1,0,op)
    _ = short.pop()
    refused_record(book,short^)
    book.contour_cost = CONTOUR_HISTORY
    refused_record(book,boolean_wire.encode(1,0,op))
    book.contour_cost = 0
    book.redo()
    assert book.curves[survivor]._knots == path and book.hidden_count == 1
    book.undo()
    var slots: List[Int] = [0]
    assert book.move_marks(slots,1,3)
    assert not book.can_redo() and len(book.slots) == 0 and len(book.contours) == 0


def irregular() raises:
    var l = BezierPath()
    l.append_line(0,0)
    l.append_line(10,0)
    l.append_line(10,3)
    l.append_line(4,3)
    l.append_line(4,10)
    l.append_line(0,10)
    l.set_closed(True)
    var triangle = BezierPath()
    triangle.append_line(1,1)
    triangle.append_line(12,2)
    triangle.append_line(6,12)
    triangle.set_closed(True)
    verify(l,triangle,BooleanOp.UNION)
    verify(l,triangle,BooleanOp.INTERSECT)
    verify(l,rect(3,2,4,4),BooleanOp.MINUS_FRONT)
    refuses(l,rect(1,2,1e-9,3),BooleanOp.UNION)
    refuses(l,rect(4.000000001,3,3,2),BooleanOp.UNION)
    var twisted = rect(0,0,5,5)
    var old = twisted._knots[1]
    twisted._knots[1] = twisted._knots[2]
    twisted._knots[2] = old
    refuses(l,twisted,BooleanOp.INTERSECT)
    var u = BezierPath()
    for x,y in [(0,0),(12,0),(12,12),(9,12),(9,3),(3,3),(3,12),(0,12)]:
        u.append_line(Float64(x),Float64(y))
    u.set_closed(True)
    verify(u,rect(-1,6,16,3),BooleanOp.INTERSECT,8)
    verify(u,rect(-1,6,16,3),BooleanOp.UNION)
    l._knots[2].outgoing = BezierKind.CUBIC
    refuses(l,triangle,BooleanOp.UNION)
    # Agreement between two floating evaluations need not locate a crossing
    # along almost parallel edges. The exact anchor here is at the origin.
    var a = BezierPath()
    a.append_line(-1e6,-1e6)
    a.append_line(1e6,1e6)
    a.append_line(-1e6,1e6)
    a.set_closed(True)
    var b = BezierPath()
    b.append_line(-1e6,-1e6+0.00027)
    b.append_line(1e6,1e6-0.00027)
    b.append_line(1e6,-1e6)
    b.set_closed(True)
    refuses(a,b,BooleanOp.UNION)
    var many = BezierPath()
    for i in range(254):
        many.append_line(Float64(i),0)
    many.append_line(0,2)
    many.set_closed(True)
    refuses(many,triangle,BooleanOp.UNION)


def curves(op: BooleanOp) raises:
    var cap = BezierPath()
    cap.append_line(0,100)
    cap.append_cubic(0,0,200,0,200,100)
    cap.append_line(200,200)
    cap.append_line(0,200)
    cap.set_closed(True)
    var book = Studio()
    book.append_curve(cap^,0x123456FF,2,0,filled=True)
    book.append_curve(rect(0,0,140,130),0x778899FF,2,0,filled=True)
    assert book.move_marks([0],50,20) and book.move_marks([1],164,13)
    assert book.needs_linearization(1,0)
    var before = book.curves[0]._knots.copy()
    var revision = book.revision
    var result = book.mix_preview(1,0,op,0.25)
    assert book.revision == revision and book.curves[0]._knots == before
    assert result.closed and result.count() > 5
    for k in result._knots:
        assert k.outgoing == BezierKind.LINE
    refused_record(book,boolean_wire.encode(1,0,op))
    refused_record(book,boolean_wire.encode(1,0,op,1e-7))
    refused_record(book,boolean_wire.encode(1,0,op,-1))
    refused_record(book,boolean_wire.encode(1,0,BooleanOp(6),0.25))
    var record = boolean_wire.encode(1,0,op,0.25)
    var short = record.copy()
    _ = short.pop()
    refused_record(book,short^)
    book.contour_cost = CONTOUR_HISTORY
    refused_record(book,record.copy())
    book.contour_cost = 0
    var replay = Recovery()
    replay.has_header = True
    replay.apply(book,record^)
    var row = 0 if op == BooleanOp.MINUS_FRONT else 1
    assert book.curves[row]._knots == result._knots and book.marks[1-row].hidden
    assert book.layers[0].visibility.cached_bounds(row) == book.bounds(row)
    var delta = book.offset(row)
    for x in range(0,300,7):
        for y in range(0,230,7):
            var u = Float64(x)+0.7
            var v = Float64(y)+0.4
            var t = Float64(0)
            var high = Float64(1)
            for _ in range(28):
                var mid = (t+high)/2
                if 50+200*mid*mid*(3-2*mid) < u:
                    t = mid
                else:
                    high = mid
            var top = 120-300*t*(1-t)
            if abs(v-top) < 1:
                continue
            var a = 50.0 < u < 250.0 and top < v and v < 220
            var b = 164.0 < u < 304.0 and 13.0 < v < 143.0
            var expected = (a or b) if op == BooleanOp.UNION else (a and b)
            if op == BooleanOp.MINUS_FRONT:
                expected = a and not b
            if op == BooleanOp.MINUS_BACK:
                expected = b and not a
            if op == BooleanOp.EXCLUDE:
                expected = a != b
            assert contains(result,u-delta.x,v-delta.y) == expected
    book.undo()
    assert book.curves[0]._knots == before and book.visible_count() == 2
    book.redo()
    assert book.curves[row]._knots == result._knots


def division() raises:
    # A translated belt over a translated square, with unrelated objects
    # between and above. Each side of the cut owns its original placement.
    var book = Studio()
    assert book.change_layer(1,LayerStyle(True,False,100))
    book.current_layer = 0
    var ramp = Gradient(0xAA1122FF,0,0,10,10)
    book.append_curve(rect(0,0,10,10),0x112233FF,2,0,filled=True,ramp=ramp)
    book.append_curve(rect(1,2,3,4),0x999999FF,2,1,filled=True)
    book.append_curve(rect(11,20,1,1),0x123456FF,1,0,filled=True)
    book.append_curve(rect(0,0,2,14,True),0x778899FF,3,0,filled=True,outline=0xFF0000FF)
    book.append_curve(rect(19,25,2,2),0xAABBCCFF,1,0,filled=True)
    assert book.move_marks([0],10,20) and book.move_marks([3],14,18)
    var before = book.curve_knots_used
    var samples = book.curve_samples_used
    var revision = book.revision
    var preview = book.divide_preview(3,0,0)
    assert len(preview.front) == 3 and len(preview.back) == 2 and book.revision == revision
    var journal = Recovery()
    journal.has_header = True
    journal.apply(book,boolean_wire.encode(3,0,BooleanOp.DIVIDE))
    for attempt in range(3):
        assert book.visible_count() == 8 and len(book.marks) == 9 and book.marks[0].hidden
        assert book.marks[1].layer == 1 and book.marks[4].color == 0x123456FF
        assert book.marks[8].color == 0xAABBCCFF and book.layers[0].erased == 1
        for i in range(2,9):
            assert book.layers[0].visibility.cached_bounds(i-1) == book.bounds(i)
            if i < 4:
                assert book.path_paint(i).ramp == ramp and book.offset(i).x == 10
            elif 5 <= i <= 7:
                assert book.path_paint(i).outline == 0xFF0000FF and book.offset(i).x == 14
        for i in range(10):
            for j in range(-2,12):
                var hits = 0
                for slot in [2,3,5,6,7]:
                    var p = book.offset(slot)
                    if contains(book.curves[Int(book.marks[slot].curve)],10.5+Float64(i)-p.x,20.5+Float64(j)-p.y):
                        hits += 1
                        assert (slot >= 5) == (4 <= i < 6)
                assert hits == Int(4 <= i < 6 or 0 <= j < 10)
        book.undo()
        assert book.curve_knots_used == before and book.curve_samples_used == samples
        assert book.hidden_count == 0 and book.visible_count() == 5
        for i in range(5):
            assert Int(book.marks[i].curve) == i
        if attempt < 2:
            book.redo()
    assert book.move_marks([3],20,30)
    assert not book.can_redo() and len(book.curves) == 5 and len(book.gradients.rows) == 1
    for flip in [False,True]:
        var nested = Studio()
        for inner in [flip,not flip]:
            var size = 2 if inner else 10
            var x = 2 if inner else 0
            nested.append_curve(rect(Float64(x),Float64(x),Float64(size),Float64(size)),
                                UInt32(0x112233FF if inner else 0xABCDEFFF),1,0,filled=True)
        var slot = nested.boolean_paths(1,0,BooleanOp.DIVIDE)
        assert slot == (1 if flip else 2)
        assert nested.visible_count() == 2 and nested.marks[slot].color == UInt32(0xABCDEFFF if flip else 0x112233FF)
        assert nested.curves[Int(nested.marks[3-slot].curve)].compound()
        nested.undo()
        assert nested.hidden_count == 0 and nested.curve_knots_used == 8
        nested.redo()
        assert nested.curves[Int(nested.marks[3-slot].curve)].compound()
    var limited = fixture()
    limited.contour_cost = CONTOUR_HISTORY
    refused_record(limited,boolean_wire.encode(1,0,BooleanOp.DIVIDE))
    limited.contour_cost = 0
    assert limited.move_marks([0],30,30)
    refused_record(limited,boolean_wire.encode(1,0,BooleanOp.DIVIDE))


def windows() raises:
    var side = rect(9,-1,4,18)
    for rule in [False,True]:
        for reverse in [False,True]:
            var panel = rect(0,0,16,16,reverse)
            panel.close_loop(0)
            for hole in [2,11]:
                var start = panel.count()
                var part = rect(Float64(hole),2,3,5,reverse)
                for k in part._knots:
                    panel.append_knot(k)
                panel.close_loop(start)
            panel.even_odd = rule
            for op in [BooleanOp.UNION,BooleanOp.INTERSECT,BooleanOp.MINUS_FRONT,BooleanOp.EXCLUDE]:
                verify(panel,side,op)
                verify(side,panel,op)
            var pieces = Division(side,panel,0,0)
            # The right window opens into a notch, the left stays enclosed.
            assert len(pieces.back) == 2
            var left = 0 if contains(pieces.back[0],1,1) else 1
            assert pieces.back[left].compound() == rule and not pieces.back[1-left].compound()
            assert contains(pieces.back[left],3,4) != rule
            assert contains(pieces.back[1-left],13.5,4) != rule
    # A small front rectangle inside a large back one starts the remaining
    # back piece at its hole. Preserve the saved index of every node.
    var old = Division(rect(2,2,2,2),rect(0,0,8,8),0,0)
    assert len(old.back) == 1 and old.back[0]._knots[0].x == 2
    assert old.back[0]._knots[4].x == 0 and old.back[0]._knots[3].loop == 4
    var rings = import_svg_path("M0 0H18V18H0Z M2 2V16H16V2Z M4 4H14V14H4Z M6 6V12H12V6Z")
    var belt = import_svg_path("M8 -2H9V20H8Z M10 -2H11V20H10Z")
    for op in [BooleanOp.UNION,BooleanOp.INTERSECT,BooleanOp.MINUS_FRONT,BooleanOp.MINUS_BACK,BooleanOp.EXCLUDE]:
        verify(rings,belt,op)
        verify(belt,rings,op)
    var divided = Division(rect(-2,-2,22,22),rings,0,0)
    # Two rings of common paint, then two more rings and the center.
    assert len(divided.front) == 5 and not len(divided.back)
    for i in range(5):
        assert divided.front[i].compound() == (i != 4)
    for x in range(18):
        var hits = 0
        for j in range(len(divided.front)):
            hits += Int(contains(divided.front[j],Float64(x)+0.25,9))
        assert hits == 1
    # A + + - - stack only changes coverage twice. Do not reverse or
    # discard the middle loops until all four windings have been measured.
    var deep = import_svg_path("M0 0H18V18H0Z M2 2H16V16H2Z M4 4V14H14V4Z M6 6V12H12V6Z")
    verify(deep,rect(-2,-2,22,22),BooleanOp.INTERSECT,8)
    refuses(rings,rect(7,7,1,1),BooleanOp.MINUS_FRONT)
    refuses(import_svg_path("M0 0H6V6H0Z M4 4H8V8H4Z"),side,BooleanOp.UNION)
    refuses(import_svg_path("M0 0H6V6H0Z M6 6H8V8H6Z"),side,BooleanOp.UNION)
    var arch = import_svg_path("M0 0C0 -5 18 -5 18 0V18H0Z M2 2V6H6V2Z")
    refuses(arch,side,BooleanOp.UNION)
    var sampled = combine_polygons(arch,side,0,0,BooleanOp.MINUS_FRONT,0.1)
    assert not contains(sampled,3,3) and contains(sampled,1,-0.5)
    assert not contains(sampled,10,4) and contains(sampled,17,4)
    var book = Studio()
    book.append_curve(import_svg_path("M0 0H18V18H0Z M20 0H38V18H20Z"),0x112233FF,2,0,filled=True)
    book.append_curve(import_svg_path("M0 0H5V4H0Z M20 0C20 -1 25 -1 25 0V4H20Z"),0x778899FF,2,0,filled=True)
    assert book.move_marks([1],2,3)
    var before = book.curves[0]._knots.copy()
    contour_wire.decode(book,contour_wire.encode(1,0,contour_wire.FLIP_FRONT))
    ref result = book.curves[0]
    assert result.count() == 16 and result._knots[15].loop == 4
    assert result._knots[11].x == 2 and result._knots[11].y == 3
    assert result._knots[14].outgoing == BezierKind.CUBIC and result._knots[14].out_y == 2
    assert not contains(result,3,4) and not contains(result,23,4)
    var saved = result._knots.copy()
    book.undo()
    assert book.curves[0]._knots == before and book.visible_count() == 2
    book.redo()
    assert book.curves[0]._knots == saved and book.visible_count() == 1


def repeat_cut(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    book.append_curve(rect(0,0,18,18),0x123456FF,2,0,filled=True)
    book.append_curve(rect(2,2,4,4),0x456789FF,2,0,filled=True)
    book.append_curve(rect(2,2,4,4),0xABCDEFff,2,0,filled=True)
    assert book.move_marks([n+2],10,0)
    assert book.boolean_paths(n+1,n,BooleanOp.MINUS_FRONT) == n
    var original = book.curves[0]._knots.copy()
    var record = boolean_wire.encode(n+2,n,BooleanOp.MINUS_FRONT)
    var start = perf_counter_ns()
    boolean_wire.decode(book,record)
    var finished = perf_counter_ns()
    var after = book.curves[0]._knots.copy()
    assert len(after) == 12 and book.visible_count() == n+1
    assert not contains(book.curves[0],3,3) and not contains(book.curves[0],13,3)
    book.undo()
    assert book.curves[0]._knots == original and book.visible_count() == n+2
    book.redo()
    assert book.curves[0]._knots == after
    print(n,"older marks. Second window including history ns",finished-start,"bytes",len(record))


def main() raises:
    windows()
    repeat_cut(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 100)
    division()
    irregular()
    for op in [BooleanOp.UNION,BooleanOp.INTERSECT,BooleanOp.MINUS_FRONT,BooleanOp.MINUS_BACK,BooleanOp.EXCLUDE]:
        history(op)
        curves(op)
    for first in [True,False]:
        for second in [True,False]:
            var a = rect(0,0,10,10,first)
            var b = rect(5,4,10,8,second)
            verify(a,b,BooleanOp.EXCLUDE,12)
            verify(a,rect(5,0,10,10,second),BooleanOp.EXCLUDE,8)
            verify(a,rect(2,2,4,4,second),BooleanOp.EXCLUDE,8)
            verify(rect(2,2,4,4,second),a,BooleanOp.EXCLUDE,8)
            verify(a,rect(10,0,5,10,second),BooleanOp.EXCLUDE,4)
            verify(a,rect(13,10,5,10,second),BooleanOp.EXCLUDE,8)
            verify(a,rect(4,-1,2,16,second),BooleanOp.EXCLUDE,16)
            refuses(a,rect(0,0,10,10,second),BooleanOp.EXCLUDE)
            verify(a,b,BooleanOp.UNION,8)
            verify(a,b,BooleanOp.INTERSECT,4)
            verify(a,b,BooleanOp.MINUS_FRONT,6)
            verify(b,a,BooleanOp.MINUS_BACK,6)
            verify(a,rect(5,0,10,10,second),BooleanOp.UNION,4)
            verify(a,rect(5,0,10,10,second),BooleanOp.MINUS_BACK,4)
            verify(a,rect(10,3,4,2,second),BooleanOp.UNION,8)
            verify(a,rect(2,2,3,3,second),BooleanOp.INTERSECT,4)
            verify(a,rect(0,0,10,10,second),BooleanOp.UNION,4)
            verify(a,rect(2,2,4,4,second),BooleanOp.MINUS_FRONT,8)
            verify(a,rect(12,12,3,3,second),BooleanOp.UNION,8)
            refuses(a,rect(10,0,2,5),BooleanOp.MINUS_BACK)
            refuses(a,rect(10,10,1,1),BooleanOp.UNION)
            refuses(a,rect(12,12,1,1),BooleanOp.INTERSECT)
            verify(a,rect(4,-1,2,16,second),BooleanOp.MINUS_FRONT,8)
            refuses(a,rect(0,0,10,10),BooleanOp.MINUS_BACK)
    print("polygon membership and topology checks passed")
