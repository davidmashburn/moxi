"""Check a local brush against an independent displacement and replay it."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.gradient import Gradient
from moxi_vector.studio import Studio, CONTOUR_HISTORY
from moxi_vector.warp import WarpBrush, WarpMode, warp
from std.math import sqrt, cos, sin
from recovery import Recovery
import simplify_wire


def reject(path: BezierPath, field: WarpBrush, limit: Int = 4096) raises:
    var refused = False
    try:
        _ = warp(path,field,1,limit)
    except:
        refused = True
    assert refused


def radial(mode: WarpMode, amount: Float64) raises:
    # Undo the brush analytically (rotation) or by a monotone radius
    # search (scaling). Every point should return to the horizontal line.
    var line = BezierPath()
    line.append_line(-200,20)
    line.append_line(200,20)
    var path = warp(line,WarpBrush(0,0,100,0,0,mode,amount),1)
    assert path.count() > 4 and path._knots[0].x == -200
    var error = Float64(0)
    var change = Float64(0)
    for i in range(path.segment_count()):
        var segment = path._segment(i)
        for j in range(32):
            var p = segment.at(Float64(j)/31)
            var r = sqrt(p.x*p.x+p.y*p.y)
            var y = p.y
            if r < 100:
                if mode == WarpMode.TWIRL:
                    var u = 1-r*r/10000
                    var a = amount*u*u*u
                    y = p.y*cos(a)-p.x*sin(a)
                else:
                    var lo = Float64(0)
                    var hi = Float64(100)
                    for _ in range(40):
                        var m = (lo+hi)/2
                        var u = 1-m*m/10000
                        if m*(1+amount*u*u*u) < r:
                            lo = m
                        else:
                            hi = m
                    y = p.y*(lo+hi)/(2*r)
            change = max(change,abs(p.y-20))
            error = max(error,abs(y-20))
    print("Brush",amount,"inverse error",error,"knots",path.count())
    assert error < 0.3 and change > 15


def compounds() raises:
    var ring = BezierPath()
    for i in range(3):
        var x = Float64(800 if i == 2 else i*40)
        var y = Float64(40 if i == 1 else 0)
        ring.append_line(x,y)
        ring.append_line(x+300,y)
        ring.append_line(x+300,y+200)
        ring.append_line(x,y+200)
        ring.close_loop(i*4)
    ring.set_closed(True)
    ring.even_odd = True
    var field = WarpBrush(20,120,65,40,0)
    reject(ring,field,13)
    var path = warp(ring,field,1)
    path.validate_loops()
    assert path.compound() and path.even_odd and path.closed
    var last = path.count()-4
    var second = last-Int(path._knots[last-1].loop)
    assert 4 < second < last-4 and Int(path._knots[second-1].loop) == second
    assert path._knots[0] == ring._knots[0] and path._knots[second] == ring._knots[4]
    for i in range(4):
        assert path._knots[last+i] == ring._knots[8+i]
    var corner = warp(ring,WarpBrush(40,40,30,12,4),1)
    assert corner._knots[4].x == 52 and corner._knots[4].in_x == 52
    assert corner._knots[4].out_y == 44 and corner._knots[0] == ring._knots[0]
    var journal = Recovery()
    journal.has_header = True
    var book = Studio()
    var before = ring._knots.copy()
    book.append_curve(ring^,0x22334488,6,0,True,True,0x441122FF)
    journal.apply(book,simplify_wire.encode(0,path,simplify_wire.WARP))
    assert book.curves[0]._knots == path._knots and book.curves[0].even_odd
    book.undo()
    for i in range(3):
        var bad = BezierPath()
        var start = 0
        for j in range(12):
            bad.append_line(Float64(j),Float64(j*j))
            if ((i == 0 and j == 5) or (i == 1 and (j == 2 or j == 7))
                    or (i == 2 and j%3 == 2) or j == 11):
                bad.close_loop(start)
                start = j+1
        bad.set_closed(True)
        bad.even_odd = True
        var failed = False
        try:
            journal.apply(book,simplify_wire.encode(0,bad,simplify_wire.WARP))
        except:
            failed = True
        assert failed and book.can_redo() and book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == path._knots


def main() raises:
    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(10000,0)
    compounds()
    radial(WarpMode.TWIRL,3.141592653589793)
    radial(WarpMode.TWIRL,-3.141592653589793)
    radial(WarpMode.PINCH,-0.9)
    radial(WarpMode.SWELL,0.9)
    reject(line,WarpBrush(0,0,100,0,0,WarpMode.TWIRL,3.2))
    reject(line,WarpBrush(0,0,100,0,0,WarpMode.PINCH,0.8))
    reject(line,WarpBrush(0,0,100,0,0,WarpMode.SWELL,0))
    var field = WarpBrush(1234,0,100,0,60)
    var result = warp(line,field,1)
    assert result._knots[0].x == 0 and result._knots[result.count()-1].x == 10000
    var error = Float64(0)
    var peak = Float64(0)
    for i in range(result.segment_count()):
        var segment = result._segment(i)
        for j in range(32):
            var p = segment.at(Float64(j)/31)
            var x = (p.x-1234)/100
            var w = max(0.0,1-x*x)
            error = max(error,abs(p.y-60*w*w*w))
            peak = max(peak,p.y)
    print("Warp off-center edge knots",result.count(),"maximum sampled error",error)
    assert peak > 59.9 and error < 0.1
    reject(line,field,2)
    reject(line,WarpBrush(500,100,100,0,80))
    reject(line,WarpBrush(500,0,0,10,10))
    reject(line,WarpBrush(500,0,100,0,0))
    reject(line,WarpBrush(500,0,100,0,401))
    # A cubic skimming the rim reaches its largest error between
    # the quarter points. At the previous sampling density it was unsplit.
    var skim = BezierPath()
    skim.append_line(173.57340179903227,185.5875149456804)
    skim.append_cubic(137.59032185636136,172.2291315887899,198.82601494539716,247.9429513110895,
                      167.07172253367162,222.28013131499304)
    var rim = WarpBrush(0,0,256,0,1024)
    var edge = warp(skim,rim,1)
    assert edge.count() > 2
    var endpoint = warp(line,WarpBrush(0,0,50,10,20),1)
    assert endpoint._knots[0].x == 10 and endpoint._knots[0].y == 20
    var arch = BezierPath()
    arch.append_line(0,0)
    arch.append_cubic(0,100,100,100,100,0)
    var bent = warp(arch,WarpBrush(50,75,15,0,10),1)
    assert bent.count() > 2
    assert bent._knots[0].x == 0 and bent._knots[0].out_x == 0
    var box = BezierPath()
    box.append_line(100,100)
    box.append_line(500,100)
    box.append_line(500,400)
    box.append_line(100,400)
    box.set_closed(True)
    box.even_odd = True
    var corner = warp(box,WarpBrush(100,100,50,20,10),2)
    assert corner.closed and corner.even_odd
    assert corner._knots[0].x == 120 and corner._knots[0].y == 110
    assert corner._knots[0].in_x == 120 and corner._knots[0].out_y == 110
    var book = Studio()
    book.append_curve(box^,0x22334488,6,0,True,True,0x441122FF,Gradient(0xABCDEFff,100,100,500,100))
    assert book.move_marks([0],22,11)
    var style = book.path_paint(0)
    var before = book.curves[0]._knots.copy()
    var record = simplify_wire.encode(0,corner,simplify_wire.WARP)
    var journal = Recovery()
    journal.has_header = True
    journal.apply(book,record.copy())
    assert book.curves[0]._knots == corner._knots and book.path_paint(0) == style
    assert book.curves[0].even_odd and book.offset(0).x == 22
    book.undo()
    assert book.curves[0]._knots == before
    for i in range(4):
        var bad = record.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            book.contour_cost = CONTOUR_HISTORY
        elif i == 2:
            book.layers[0].style.locked = True
        else:
            corner.even_odd = False
            bad = simplify_wire.encode(0,corner,simplify_wire.WARP)
        var failed = False
        try:
            journal.apply(book,bad^)
        except:
            failed = True
        book.contour_cost = 0
        book.layers[0].style.locked = False
        assert failed and book.can_redo() and book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots == corner._knots and book.path_paint(0) == style
    var dense = BezierPath()
    for i in range(3500):
        dense.append_line(Float64(i),0)
    var start = perf_counter_ns()
    var changed = warp(dense,field,1)
    print("Warp 3500 anchors in ns",perf_counter_ns()-start)
    assert changed.count() == 3500
    assert changed._knots[1234].y == 60 and changed._knots[0] == dense._knots[0]
    print("Passed Warp locality, limits, seam, paint, undo and recovery")
