"""One compact history entry for reflected pressure, filled and Pencil gestures."""
from std.math import cos, sin
from moxi_vector.gradient import Gradient
from moxi_vector.symmetry import expand_gesture
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark
from moxi_vector.symmetry import Mirror, reflect_gesture, MAX_SOURCE
from recovery import Recovery
import symmetry_wire


def turned() raises:
    var angles: List[Int] = [-90,-45,-29,0,37,45,90]
    for angle in angles:
        var radians = Float64(angle)*3.141592653589793/180
        var u = cos(radians)
        var v = sin(radians)
        var projection = 2*(2*u+7*v)
        for i in range(1,4):
            var m = Mirror.BOTH.image(i,10,20,angle)
            var x = m.x(12,27)
            var y = m.y(12,27)
            var sign = Float64(1 if i == 2 else -1)
            assert abs(x-(8 if i == 3 else 10+sign*(projection*u-2))) < 1e-10
            assert abs(y-(13 if i == 3 else 20+sign*(projection*v-7))) < 1e-10
            assert m.reversed() == (i != 3)
            assert abs(m.x(x,y)-12) < 1e-10 and abs(m.y(x,y)-27) < 1e-10

    var replay = Recovery()
    replay.has_header = True
    var pen = Studio()
    var path = BezierPath()
    path.append_line(10,20)
    path.append_cubic(10,30,40,40,50,60)
    pen.append_curve(path^,0x223344FF,3,0)
    var book = Studio()
    book.append_mark(Mark([InkVertex(1,2,3)],0x123456FF,0))
    var data = symmetry_wire.encode(pen,Mirror.BOTH,0,200,300,True,10,20,45)
    replay.apply(book,data.copy())
    assert len(book.marks) == 5 and book.marks[4].color == 0x123456FF
    ref knots = book.curves[Int(book.marks[1].curve)]._knots
    assert knots[0].out_x == 0 and knots[0].out_y == 20
    assert knots[1].in_x == -10 and knots[1].in_y == -10
    book.undo()
    var revision = book.revision
    for i in range(8):
        var bad = data.copy()
        if i < 2:
            bad[1] = symmetry_wire.CUSTOM | UInt8(i*4)
        elif i == 2:
            bad[symmetry_wire.HEADER] = 181
        elif i < 5:
            for j in range(3+(i-3)*8,11+(i-3)*8):
                bad[j] = 255
        elif i == 5:
            _ = bad.pop()
        elif i == 6:
            bad[symmetry_wire.HEADER+1] = 0
        else:
            while len(bad) > symmetry_wire.HEADER+1:
                _ = bad.pop()
        var refused = False
        try:
            replay.apply(book,bad^)
        except:
            refused = True
        assert refused and book.revision == revision and book.can_redo() and len(book.marks) == 1
    replay.apply(book,symmetry_wire.encode(pen,Mirror.X,0,200,300,False,10,20,0))
    assert book.curves[Int(book.marks[2].curve)]._knots[1].x == -30
    var fill = Studio()
    var triangle = BezierPath()
    triangle.append_line(10,20)
    triangle.append_line(40,20)
    triangle.append_line(10,60)
    triangle.set_closed(True)
    fill.append_curve(triangle^,0xFF0000FF,1,0,False,True,0,Gradient(0x00FF00FF,10,20,30,20,True,0,10))
    expand_gesture(fill,Mirror.Y,10,20,45)
    var ramp = fill.gradients.get(1)
    assert ramp.x == 10 and ramp.y == 20 and ramp.u == 10 and ramp.v == 40
    assert ramp.sx == 10 and ramp.sy == 0


def timed(data: List[UInt8], label: String, images: Int = 4) raises:
    var book = Studio()
    symmetry_wire.decode(book,data)
    book.undo()
    var total = Int(0)
    for _ in range(10):
        var start = perf_counter_ns()
        symmetry_wire.decode(book,data)
        total += Int(perf_counter_ns()-start)
        assert len(book.marks) == images and book.marks[1].points[7].width == 1
        book.undo()
    print(label,"record bytes",len(data),"decode and publish mean ns",total//10)


def spinning() raises:
    var replay = Recovery()
    replay.has_header = True
    var pen = Studio()
    var path = BezierPath()
    path.append_line(10,20)
    path.append_cubic(10,30,40,40,50,60)
    pen.append_curve(path^,0x223344FF,3,0)
    var book = Studio()
    book.append_mark(Mark([InkVertex(1,2,3)],0x123456FF,0))
    for n in range(2,9):
        var mode = Mirror.radial(n)
        var data = symmetry_wire.encode(pen,mode,0,200,300,True,10,10)
        replay.apply(book,data.copy())
        assert len(book.marks) == n+1 and book.marks[n].color == 0x123456FF
        assert book.curve_knots_used == 2*n
        for j in range(n):
            var row = Int(book.marks[j].curve)
            var v = book.curves[row]._knots[0]
            var x = v.x-10
            var y = v.y-10
            assert abs(x*x+y*y-100)<1e-9
            assert abs(v.out_x-10-2*x)<1e-9 and abs(v.out_y-10-2*y)<1e-9
            if n == 4 and j == 1:
                assert v.x == 0 and v.y == 10
            assert book.layers[0].visibility.cached_bounds(j) == book.bounds(j)
        book.undo()
        assert len(book.marks) == 1 and book.marks[0].color == 0x123456FF
        book.redo()
        assert len(book.marks) == n+1 and book.marks[n].color == 0x123456FF
        book.undo()
        var revision = book.revision
        for i in range(3):
            var bad = data.copy()
            if i == 2:
                for j in range(3,11):
                    bad[j] = 255
            else:
                bad[1] = UInt8(1 if i == 0 else 9)
            var refused = False
            try:
                replay.apply(book,bad^)
            except:
                refused = True
            assert refused and book.revision == revision and book.can_redo()
    for n in range(8192,8194):
        var source = Studio()
        var points = List[InkVertex](capacity=n)
        for i in range(n):
            points.append(InkVertex(Float64(i),100,Float64(1+i%5)))
        source.append_mark(Mark(points^,0xFF5533AA,0))
        var data = symmetry_wire.encode(source,Mirror.radial(8),0,200,300,False,0,0)
        assert len(data) == 19+16+24*n
        var failed = False
        try:
            var start = perf_counter_ns()
            replay.apply(book,data^)
            print("8-way, 8192 points incl. decode (ns)",perf_counter_ns()-start)
        except:
            failed = True
        assert failed == (n == 8193)
        if not failed:
            assert len(book.marks) == 9 and book.marks[3].points[12].x == -100
            assert book.marks[3].points[12].y == 12 and book.marks[3].points[12].width == 3
            book.undo()
        assert len(book.marks) == 1 and book.can_redo()


def paired() raises:
    # Pair at a quarter turn maps (dx,dy) to (-dy,-dx).
    var art = Studio()
    var leaf = BezierPath()
    leaf.append_line(10,20)
    leaf.append_cubic(14,23,18,25,21,30)
    leaf.append_line(10,35)
    leaf.set_closed(True)
    art.append_curve(leaf^,0xFF0000FF,1,0,False,True,0,Gradient(0x00FF00FF,12,23,20,23,True,0,6))
    expand_gesture(art,Mirror.radial(4,True),10,20)
    ref knots = art.curves[Int(art.marks[5].curve)]._knots
    assert knots[0].out_x == 7 and knots[0].out_y == 16
    assert knots[1].in_x == 5 and knots[1].in_y == 12
    var ramp = art.gradients.get(5)
    assert ramp.radial and ramp.x == 7 and ramp.y == 18 and ramp.u == 7 and ramp.v == 10
    assert ramp.sx == -6 and ramp.sy == 0

    var replay = Recovery()
    replay.has_header = True
    var book = Studio()
    book.append_mark(Mark([InkVertex(1,2,3)],0x123456FF,0))
    for n in range(2,9):
        var mode = Mirror.radial(n,True)
        assert mode.count() == 2*n and mode.sectors() == n
        var stage = Studio()
        stage.append_mark(Mark([InkVertex(12,27,3),InkVertex(22,47,5)],0x335577CC,0))
        var data = symmetry_wire.encode(stage,mode,0,200,300,True,10,20)
        replay.apply(book,data.copy())
        assert len(book.marks) == 2*n+1 and book.marks[2*n].color == 0x123456FF
        for i in range(2*n):
            var a = Float64(i%n)*6.283185307179586/Float64(n)
            var x = Float64(2 if i < n else -2)
            ref p = book.marks[i].points[0]
            assert abs(p.x-10-(x*cos(a)-7*sin(a))) < 1e-10
            assert abs(p.y-20-(x*sin(a)+7*cos(a))) < 1e-10
            assert p.width == 3 and book.marks[i].points[1].width == 5
            assert mode.image(i,10,20).reversed() == (i >= n)
            assert book.layers[0].visibility.cached_bounds(i) == book.bounds(i)
        book.undo()
        assert len(book.marks) == 1
        book.redo()
        assert len(book.marks) == 2*n+1 and book.marks[2*n].color == 0x123456FF
        book.undo()
        var revision = book.revision
        for j in range(3):
            var bad = data.copy()
            bad[1] = symmetry_wire.PAIRED | UInt8(1 if j == 0 else 9 if j == 1 else 66)
            var refused = False
            try:
                replay.apply(book,bad^)
            except:
                refused = True
            assert refused and book.can_redo() and book.revision == revision

    var mode = Mirror.radial(8,True)
    assert mode.source_limit() == 4096
    for count in range(4096,4098):
        var stage = Studio()
        var pts = List[InkVertex](capacity=count)
        for i in range(count):
            pts.append(InkVertex(Float64(i),50,Float64(i%7+1)))
        stage.append_mark(Mark(pts^,0x123456FF,0))
        var data = symmetry_wire.encode(stage,mode,0,200,300,False,10,20)
        if count == 4096:
            var plain = symmetry_wire.encode(stage,Mirror.radial(8),0,200,300,False,10,20)
            assert len(data) == len(plain) and len(data) == 19+16+count*24
            timed(plain,"Eight rotations",8)
            timed(data,"Eight pairs",16)
        else:
            var failed = False
            var revision = book.revision
            try:
                replay.apply(book,data^)
            except:
                failed = True
            assert failed and book.can_redo() and book.revision == revision and len(book.marks) == 1


def main() raises:
    paired()
    turned()
    spinning()
    var stage = Studio()
    var points = List[InkVertex](capacity=MAX_SOURCE)
    for i in range(MAX_SOURCE):
        points.append(InkVertex(Float64(i%80),Float64(i%120),Float64(i%7+1)))
    stage.append_mark(Mark(points^,0xFF5555AA,0))
    var data = symmetry_wire.encode(stage,Mirror.BOTH,0,200,300)
    assert len(data) == 19+16+MAX_SOURCE*24
    var tilted = symmetry_wire.encode(stage,Mirror.BOTH,0,200,300,False,100,150,33)
    assert len(tilted) == len(data)+1
    timed(data,"Centered")
    timed(tilted,"Tilted")
    var start = perf_counter_ns()
    reflect_gesture(stage,Mirror.BOTH,200,300)
    print("Four-way expansion, 16384 samples (ns)",perf_counter_ns()-start)
    var book = Studio()
    book.append_group(stage^,0)
    var replay = Recovery()
    replay.has_header = True
    var recovered = Studio()
    replay.apply(recovered,data.copy())
    assert len(book.marks) == 4 and len(recovered.marks) == 4
    for j in range(4):
        ref stroke = book.marks[j]
        assert stroke.color == 0xFF5555AA and len(stroke.points) == MAX_SOURCE
        for i in range(MAX_SOURCE):
            ref v = stroke.points[i]
            ref w = recovered.marks[j].points[i]
            assert v.width == Float64(i%7+1) and v.width == w.width and v.x == w.x and v.y == w.y
            assert v.x == Float64((200-i%80) if j%2 else i%80)
            assert v.y == Float64((300-i%120) if j>=2 else i%120)
    book.undo()
    assert not len(book.marks) and book.can_redo()
    var revision = book.revision
    for i in range(6):
        var bad = data.copy()
        if i == 0:
            bad[1] = 0
        elif i == 1:
            bad[1] = 4
        elif i == 2:
            bad[2] = 99
        elif i == 3:
            for j in range(3,11):
                bad[j] = 255
        elif i == 4:
            _ = bad.pop()
        else:
            book.layers[0].style.locked = True
        var failed = False
        try:
            replay.apply(book,bad^)
        except:
            failed = True
        book.layers[0].style.locked = False
        assert failed and book.can_redo() and book.revision == revision and not len(book.marks)
    book.redo()
    assert len(book.marks) == 4
    var pen = Studio()
    var path = BezierPath()
    path.append_line(10,20)
    path.append_cubic(10,30,40,40,50,60)
    pen.append_curve(path^,0x223344FF,3,0)
    replay.apply(book,symmetry_wire.encode(pen,Mirror.X,0,200,300))
    assert book.curves[1]._knots[0].out_x == 190 and book.curves[1]._knots[1].in_x == 160
    assert book.curves[1]._knots[1].in_y == 40 and book.curve_info[1].width == 3
    book.undo()
    assert book.curve_knots_used == 0 and len(book.marks) == 4
    var fill = Studio()
    fill.append_mark(Mark([InkVertex(1,1,3),InkVertex(10,1,3),InkVertex(1,10,3)],0x223344AA,0,True))
    replay.apply(book,symmetry_wire.encode(fill,Mirror.Y,0,200,300))
    assert book.marks[5].filled and book.marks[5].points[2].y == 290
    assert not book.can_redo()
    print("Passed reflected pressure, Pencil controls, filled gesture, rejection, undo and recovery")
