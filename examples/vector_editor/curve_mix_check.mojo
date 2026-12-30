"""Cubic Booleans. Compare analytic cuts, authored handles and sampled regions."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, BezierKind, bezier_hit, BezierHitState
from moxi_vector.contours import reverse_direction
from moxi_vector.boolean import BooleanOp, curved
from moxi_vector.curve_mix import combine_curves, CurveSources
from moxi_vector.svg_import import import_svg_path
from moxi_vector.faces import Division, Faces
from moxi_vector.studio import Studio, Mark
from boolean_check import refused_record
from recovery import Recovery
import boolean_wire
from moxi_vector.shapes import ShapeKind, shape_path


def disk() raises -> BezierPath:
    return shape_path(ShapeKind.ELLIPSE,-100,-100,100,100,ellipse_segments=4)


def arch() raises -> BezierPath:
    var p = BezierPath()
    p.append_line(200,250)
    p.append_cubic(200,150,400,150,400,250)
    p.append_line(400,350)
    p.append_line(200,350)
    p.set_closed(True)
    return p^


def clipper() raises -> BezierPath:
    return shape_path(ShapeKind.RECTANGLE,300,120,460,310)


def clipped() raises:
    var a = arch()
    var b = clipper()
    for _ in range(2):
        var p = combine_curves(a,b,0,0,BooleanOp.MINUS_FRONT)
        assert p.count() == 6 and not p.compound()
        var count = 0
        for i in range(p.count()):
            var s = p._segment(i)
            if s.kind == BezierKind.CUBIC:
                count += 1
                assert s.p0.x == 200 and s.p0.y == 250
                assert abs(s.p1.x-200)+abs(s.p1.y-200) < 1e-8
                assert abs(s.p2.x-250)+abs(s.p2.y-175) < 1e-8
                assert abs(s.p3.x-300)+abs(s.p3.y-175) < 1e-8
        assert count == 1
        reverse_direction(a)
        reverse_direction(b)
    print("Passed half cubic and reversed inputs")


def inside(path: BezierPath, x: Float64, y: Float64) raises -> Bool:
    return bezier_hit(path,x,y,0,True) == BezierHitState.HIT


def circles() raises:
    var a = disk()
    var b = disk()
    for _ in range(2):
        for op in range(5):
            var p = combine_curves(a,b,100,0,BooleanOp(op))
            p.validate_loops()
            assert p.count() == (8 if op == 0 else 4 if op == 1 else 12 if op == 4 else 6)
            assert p.compound() == (op == 4)
            for k in p._knots:
                assert k.outgoing == BezierKind.CUBIC
            for i in range(-10,21):
                for j in range(-10,11):
                    var x = Float64(i)*10+0.723
                    var y = Float64(j)*10+0.128
                    var l = inside(a,x,y)
                    var r = inside(b,x-100,y)
                    var expected = (l or r) if op == 0 else (l and r) if op == 1 else (l != r) if op == 4 else (l and not r)
                    assert inside(p,x,y) == expected
        reverse_direction(b)
    var child = shape_path(ShapeKind.ELLIPSE,-50,-50,50,50,ellipse_segments=4)
    var ring = combine_curves(a,child,18,7,BooleanOp.MINUS_BACK)
    assert ring.count() == 8 and ring.compound() and not inside(ring,18,7) and inside(ring,81,7)
    var islands = combine_curves(a,b,235,0,BooleanOp.UNION)
    assert islands.compound() and islands.count() == 8
    for i in range(2):
        var x = Float64(i)*200
        var rejected = False
        try:
            _ = combine_curves(a,b,x,0,BooleanOp.UNION)
        except:
            rejected = True
        assert rejected
    print("Passed oriented cubic intersections, containment, disjoint, ambiguous contacts")


def placed() raises -> Studio:
    var b = Studio()
    b.append_curve(disk(),0x336699FF,3,0,filled=True)
    b.append_curve(disk(),0x88CC11FF,5,0,filled=True)
    assert b.move_marks([0],200,210)
    assert b.move_marks([1],300,210)
    return b^


def replay() raises:
    var book = placed()
    var replay = Recovery()
    replay.has_header = True
    for i in range(5):
        var op = BooleanOp(i)
        var path = book.mix_preview(1,0,op,0,True)
        var knots = path._knots.copy()
        var data = boolean_wire.resolved(1,0,op,path)
        var broken = data.copy()
        broken[1] = UInt8(BooleanOp.DIVIDE.value)
        refused_record(book,broken^)
        broken = data.copy()
        broken.append(0)
        refused_record(book,broken^)
        replay.apply(book,data^)
        var target = 0 if op == BooleanOp.MINUS_FRONT else 1
        assert book.curves[target]._knots == knots and book.marks[1-target].hidden
        assert book.offset(target).x == Float64(200+100*target)
        book.undo()
        assert book.visible_count() == 2
    var parts = book.divide_preview(1,0,0,True)
    assert len(parts.front) == 2 and len(parts.back) == 1
    assert inside(parts.front[0],-50,0) and inside(parts.front[1],75,0) and inside(parts.back[0],-75,0)
    assert not inside(parts.back[0],75,0)
    var twins = 0
    for i in range(parts.front[0].count()):
        var a = parts.front[0]._segment(i)
        for side in range(2):
            ref pieces = parts.front if side == 0 else parts.back
            ref mate = pieces[1-side]
            var dx = Float64(side)*100
            for j in range(mate.count()):
                var b = mate._segment(j)
                if abs(a.p0.x+dx-b.p3.x) < 1e-10 and abs(a.p0.y-b.p3.y) < 1e-10:
                    if abs(a.p3.x+dx-b.p0.x) < 1e-10 and abs(a.p3.y-b.p0.y) < 1e-10:
                        assert abs(a.p1.x+dx-b.p2.x) < 1e-10 and abs(a.p1.y-b.p2.y) < 1e-10
                        assert abs(a.p2.x+dx-b.p1.x) < 1e-10 and abs(a.p2.y-b.p1.y) < 1e-10
                        twins += 1
    assert twins == 4
    var data = boolean_wire.division(1,0,parts)
    for i in range(4):
        var broken = data.copy()
        if i == 0:
            broken[boolean_wire.SIZE] = 0
        elif i == 1:
            broken[boolean_wire.SIZE+1] = 64
        elif i == 2:
            broken.append(0)
        else:
            _ = broken.pop()
        refused_record(book,broken^)
    replay.apply(book,data^)
    assert book.visible_count() == 3 and book.marks[0].hidden
    assert book.curves[1]._knots == parts.front[0]._knots
    assert book.curves[2]._knots == parts.front[1]._knots
    assert book.curves[3]._knots == parts.back[0]._knots
    # Paint slots rotate, while the underlying curve rows stay in append order.
    assert book.marks[1].curve == 3 and book.marks[2].curve == 1 and book.marks[3].curve == 2
    assert book.offset(1).x == 200 and book.offset(2).x == 300 and book.offset(3).x == 300
    var back_color = book.marks[0].color
    var front_color = book.marks[3].color
    assert book.marks[1].color == back_color and book.marks[2].color == front_color
    book.undo()
    assert book.visible_count() == 2 and not book.marks[0].hidden
    book.redo()
    assert book.visible_count() == 3 and book.marks[0].hidden
    print("Passed translated Mix and Divide, matching handles, replay, damaged records and undo")


def panel() raises -> BezierPath:
    var path = import_svg_path("M0 0H180V130H0Z M20 60C20 20 80 20 80 60V100H20Z M100 60C100 20 160 20 160 60V100H100Z")
    path.even_odd = True
    return path^


def compounds() raises:
    var a = panel()
    var b = import_svg_path("M0 -10H15V140H0Z")
    var left = combine_curves(a,b,50,0,BooleanOp.MINUS_FRONT)
    var matches = 0
    for i in range(left.count()):
        if left._knots[i].outgoing == BezierKind.CUBIC:
            var s = left._segment(i)
            if abs(s.p0.x-50) < 1e-8:
                assert abs(s.p0.y-30)+abs(s.p1.x-35)+abs(s.p1.y-30) < 1e-8
                assert abs(s.p2.x-20)+abs(s.p2.y-40)+abs(s.p3.x-20)+abs(s.p3.y-60) < 1e-8
                matches += 1
            if s.p0.x == 160:
                assert s.p1.x == 160 and s.p1.y == 20 and s.p2.x == 100 and s.p2.y == 20
                matches += 1
    assert matches == 2
    var flipped = import_svg_path("M0 0V130H180V0Z M20 60C20 20 80 20 80 60V100H20Z M100 60C100 20 160 20 160 60V100H100Z")
    var reversed = combine_curves(flipped,b,50,0,BooleanOp.MINUS_FRONT)
    assert curved(reversed) and not inside(reversed,130,50) and inside(reversed,90,85)
    for trial in range(3):
        var rejected = False
        try:
            var sources = CurveSources()
            if trial == 0:
                # The strip meets a counter exactly at its first anchor.
                _ = sources.trace(a,b,20,0)
            elif trial == 1:
                _ = sources.trace(a,b,50,0,1e-7)
            else:
                var touching = import_svg_path("M0 0H180V130H0Z M0 60C0 20 80 20 80 60V100H0Z")
                _ = sources.trace(touching,b,50,0)
        except:
            rejected = True
        assert rejected
    var twice = combine_curves(left,b,130,0,BooleanOp.MINUS_FRONT)
    assert curved(twice) and twice.compound() and inside(twice,95,37) and not inside(twice,135,12)
    var parts = Division(b,a,-50,0,curves=True)
    assert len(parts.back) == 2 and parts.back[0].compound() != parts.back[1].compound()
    for k in range(len(parts.back)):
        ref part = parts.back[k]
        assert curved(part) and not inside(part,130,78)
    var bar = import_svg_path("M-5 40H185V50H-5Z")
    var faces = Faces(a,bar,0,0,0.25,True)
    var bit = faces.sweep(0,InkVertex(10,15,0),InkVertex(10,20,0),False)
    var roof = faces.merge(bit)
    assert curved(roof) and inside(roof,10,15) and not inside(roof,50,37)
    var cutter = import_svg_path("M0 -10H15V140H0Z M80 -10H95V140H80Z")
    for parity in range(2):
        a.even_odd = parity == 0
        for op in range(5):
            var p = combine_curves(cutter,a,-50,0,BooleanOp(op))
            assert curved(p) == (parity == 0)
            for x in range(-51,133,6):
                for y in range(-11,142,7):
                    var u = Float64(x)+0.237
                    var v = Float64(y)+0.274
                    var l = inside(cutter,u,v)
                    var r = inside(a,u+50,v)
                    var expected = (l or r) if op == 0 else (l and r) if op == 1 else (l != r) if op == 4 else (l and not r)
                    assert inside(p,u,v) == expected
    print("Passed directed compound arcs, detached handles, second cut, curved Divide and Builder")


def foreground(n: Int) raises:
    var book = Studio()
    for i in range(n):
        var dot: List[InkVertex] = [InkVertex(Float64(i%1000),Float64(i//1000),1)]
        book.append_mark(Mark(dot^,0x112233FF))
    book.append_curve(disk(),0x336699FF,3,0,filled=True)
    book.append_curve(disk(),0x88CC11FF,5,0,filled=True)
    assert book.move_marks([n+1],100,0)
    var t = perf_counter_ns()
    var graph = book.regions(n+1,n,1)
    var t1 = perf_counter_ns()
    assert graph.retains_curves()
    var mask = graph.sweep(0,InkVertex(-150,0,0),InkVertex(50,0,0),False)
    var result = graph.merge(mask)
    var t2 = perf_counter_ns()
    assert result.count() == 8 and curved(result)
    assert book.build_shape(n+1,n,result^,False,True) == n+1
    var t3 = perf_counter_ns()
    assert book.visible_count() == n+1
    book.undo()
    assert book.visible_count() == n+2
    book.append_curve(panel(),0x336699FF,2,0,filled=True)
    book.append_curve(import_svg_path("M50 -10H65V140H50Z"),0x773311FF,2,0,filled=True)
    var t4 = perf_counter_ns()
    var cut = book.mix_preview(n+3,n+2,BooleanOp.MINUS_FRONT,0,True)
    var t5 = perf_counter_ns()
    assert book.install_mix(n+3,n+2,BooleanOp.MINUS_FRONT,cut^) == n+2
    var t6 = perf_counter_ns()
    assert book.curves[2].compound() and curved(book.curves[2])
    book.undo()
    assert book.curves[2].even_odd and book.visible_count() == n+4
    book.append_curve(disk(),0x336699FF,2,0,filled=True)
    book.append_curve(shape_path(ShapeKind.ELLIPSE,-25,-25,25,25,ellipse_segments=4),
                      0x773311FF,2,0,filled=True)
    assert book.move_marks([n+5],20,0)
    var t7 = perf_counter_ns()
    var rings = book.regions(n+5,n+4,1)
    var t8 = perf_counter_ns()
    var pick = InkVertex(-80,0,0)
    var rim = rings.merge(rings.sweep(0,pick,pick,False))
    var t9 = perf_counter_ns()
    assert rings.retains_curves() and rim.compound() and rim.count() == 8
    assert book.build_shape(n+5,n+4,rim^,False,True) == n+5
    var t10 = perf_counter_ns()
    ref badge = book.curves[5]
    assert inside(badge,-80,0) and not inside(badge,0,0) and not inside(badge,90,0)
    for k in badge._knots:
        assert k.outgoing == BezierKind.CUBIC
    book.undo()
    assert book.curves[5].count() == 4 and not book.marks[n+4].hidden
    book.redo()
    assert book.curves[5].count() == 8 and book.marks[n+4].hidden
    print(n,"older marks. Ring map / pick and join / publish ns",t8-t7,t9-t8,t10-t9)
    print(n,"older marks. Compound curves preview / publish ns",t5-t4,t6-t5)
    print(n,"older marks. Curved map / sweep and join / publish ns",t1-t,t2-t1,t3-t2)


def uneven() raises:
    for i in range(2):
        var y = Float64(i)*0.01
        var a = BezierPath()
        a.append_line(0,0)
        a.append_cubic(10*y,y,20*y,2*y,100,0)
        a.append_line(100,100)
        a.append_line(0,100)
        a.set_closed(True)
        var b = shape_path(ShapeKind.RECTANGLE,25,-20,125,50)
        for _ in range(2):
            var overlap = combine_curves(a,b,0,0,BooleanOp.INTERSECT)
            assert curved(overlap) and overlap.count() == 4
            assert inside(overlap,30,5) and not inside(overlap,23,5)
            reverse_direction(a)


def main() raises:
    clipped()
    uneven()
    compounds()
    circles()
    replay()
    foreground(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 200)
