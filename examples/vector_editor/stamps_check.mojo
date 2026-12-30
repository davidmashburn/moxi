"""Store a mixed stamp, restore, transform, commit and replay in another drawing."""
from std.math import sqrt
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierPath
from moxi_vector.gradient import Gradient
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark
from moxi_vector.guide import GUIDE_POINTS
from pattern_fill import PatternFill
from moxi_vector.tiles import tile_centers
from moxi_vector.visibility import InkBounds
from spray import Spray
import replica
from stamps import capture, Stamp, OBJECTS


def reject(data: List[UInt8]) raises:
    var refused = False
    try:
        _ = Stamp(data)
    except:
        refused = True
    assert refused


def main() raises:
    var book = Studio()
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(100,0)
    path.append_line(100,100)
    path.append_line(0,100)
    path.set_closed(True)
    path.even_odd = True
    book.append_curve(path^,0xAA1122FF,4,0,filled=True,outline=0x668811CC,ramp=Gradient(0xFF00DDFF,0,50,100,50))
    var ink: List[InkVertex] = [InkVertex(20,20,4),InkVertex(80,80,8)]
    book.append_mark(Mark(ink^,0x3311FF77,0))
    assert book.move_marks([0,1],10,20)
    var measured = Spray()
    measured.use_path(book,1)
    var diagonal = sqrt(Float64(7200))
    assert measured.guide.length == diagonal and measured.guide.at(0).x == 30
    assert measured.guide.at(diagonal).y == 100 and measured.pressure_at(0) == 1
    measured.pressure = True
    assert abs(0.25+0.75*measured.pressure_at(0)-0.5) < 1e-6
    assert measured.pressure_at(diagonal) == 1
    assert abs(0.25+0.75*measured.pressure_at(diagonal/2)-0.75) < 1e-6
    measured.use_path(book,0)
    assert measured.guide.closed and measured.guide.length == 400
    assert measured.guide.at(400).x == 10 and measured.guide.at(400).y == 20
    var loop_stamp = Stamp(capture(book,[0]))
    var dots = measured.stage(loop_stamp,1,0)
    assert len(dots.marks) == 4
    var ring = replica.encode(dots,0,True,1,True)
    replica.decode(book,ring,behind=True)
    assert book.visible_count() == 5 and book.marks[0].hidden
    book.undo()
    assert book.visible_count() == 2 and not book.marks[0].hidden
    book.redo()
    assert book.visible_count() == 5 and book.marks[0].hidden
    book.undo()
    var lattice = PatternFill(book,0,loop_stamp)
    assert lattice.box == InkBounds(10,20,110,120)
    lattice.brick = True
    var tiles = lattice.stage(loop_stamp,60,70,0.5,90)
    assert len(tiles.marks) == 7
    var packed = replica.encode(tiles,0,clip=0)
    var old = book.cursor
    var held = book.visibility_bytes
    var bad = packed.copy()
    bad[replica.HEADER] = 1  # sampled ink cannot be a clipping boundary
    var refused = False
    try:
        replica.decode(book,bad,clipped=True)
    except:
        refused = True
    assert refused and book.cursor == old and len(book.layers) == 1
    replica.decode(book,packed,clipped=True)
    assert book.cursor == old+1 and len(book.layers) == 2 and book.current_layer == 1
    assert book.visible_count() == 9 and book.layers[1].boundary.even_odd
    assert book.layers[1].boundary.knot(0).x == 10 and book.layers[1].boundary.knot(0).y == 20
    assert book.path_paint(8).ramp.end and book.path_paint(8).outline == 0x668811CC
    book.release_clip(1)
    book.undo()
    book.undo()
    assert book.current_layer == 0 and len(book.layers) == 1 and book.visible_count() == 2
    assert book.visibility_bytes == held and book.clip_knots == 0
    book.redo()
    assert book.visible_count() == 9 and book.clip_knots == 4
    book.redo()
    assert not book.layers[1].boundary.count()
    book.undo()
    book.undo()
    book.draw_inside(0)
    assert not book.can_redo() and len(book.curves) == 1 and len(book.gradients.rows) == 1
    book.undo()
    var region = InkBounds(0,0,800,800)
    var centers = tile_centers(region,50,50,100,100,0,0,False,64)
    assert len(centers) == 64 and centers[63].x == 750 and centers[63].y == 750
    refused = False
    try:
        _ = tile_centers(region,50,50,1e-6,1e-6,0,0,False,64)
    except:
        refused = True
    assert refused
    print("Passed bounded pattern, release, branching, gradients and single-step clipped layer undo")
    var first = dots.bounds(0)
    var last = dots.bounds(3)
    assert abs(first.x0-last.x0) < 1e-8 and abs(last.y0-first.y0-100) < 1e-8
    var rejected = False
    try:
        measured.use_path(book,2)
    except:
        rejected = True
    assert rejected and measured.guide.closed and measured.guide.length == 400
    var author = Studio()
    var line = BezierPath()
    line.append_line(10,200)
    line.append_line(50,230)
    author.append_curve(line^,0x112233FF,2,0)
    assert author.move_marks([0],-30,5)
    measured.use_path(author,0)
    assert measured.guide.length == 50 and measured.pressure_at(25) == 1
    assert measured.guide.at(25).x == 0 and measured.guide.at(25).y == 220
    measured.point(8,0,3,True,True,False,False)
    measured.point(8,0,3,True,False,False,True)
    assert measured.guide.length == 50 and measured.pressure_at(25) == 1
    var data = capture(book,[0,1])
    var motif = Stamp(data)
    assert motif.cx == 60 and motif.cy == 70
    var same = motif.place(60,70,1,0)
    assert capture(same,[0,1]) == data
    book.undo()
    var batch = motif.place(300,200,2,90)
    var g = batch.path_paint(0)
    assert g.width == 8 and g.outline == 0x668811CC and batch.curves[0].even_odd
    assert g.ramp.x == 300 and g.ramp.y == 100 and g.ramp.u == 300 and g.ramp.v == 300
    assert batch.marks[1].points[0].x == 360 and batch.marks[1].points[0].y == 140
    assert batch.marks[1].points[1].width == 16
    var copy = replica.encode(batch,0)
    var dest = Studio()
    replica.decode(dest,copy)
    dest.undo()
    assert not dest.visible_count()
    dest.redo()
    assert dest.visible_count() == 2 and dest.path_paint(0).ramp.v == 300
    var trail = Spray()
    trail.point(50,50,1,False,True,False,False)
    trail.point(50,50,1,False,False,True,False)
    var dab = trail.stage(motif,1,0)
    assert capture(dab,[0,1]) == capture(motif.place(50,50,1,0),[0,1])
    var unit = motif.span
    trail.point(0,0,1,False,True,False,False)
    trail.point(0,unit*4,1,False,False,True,False)
    trail.follow = True
    var sparse = trail.stage(motif,1,0)
    assert len(sparse.marks) == 10
    assert sparse.path_paint(0).ramp.y == -50 and sparse.path_paint(0).ramp.v == 50
    assert sparse.marks[9].points[1].y == unit*4+30
    var a = replica.encode(sparse,0)
    trail.point(4,4,1,False,True,False,False)
    trail.point(8,9,2,True,True,False,False)
    trail.point(7,7,1,False,False,True,False)
    assert trail.active
    trail.point(1,2,2,True,False,False,True)
    assert not trail.active and replica.encode(trail.stage(motif,1,0),0) == a
    var t0 = perf_counter_ns()
    trail.point(0,0,2,True,True,False,False)
    for i in range(1,GUIDE_POINTS):
        trail.point(0,unit*4*Float64(i)/Float64(GUIDE_POINTS-1),2,True,False,i==GUIDE_POINTS-1,False)
    var t1 = perf_counter_ns()
    assert replica.encode(trail.stage(motif,1,0),0) == a
    trail.scatter = 100
    var b = replica.encode(trail.stage(motif,1,0),0)
    assert b != a and b == replica.encode(trail.stage(motif,1,0),0)
    trail.seed += 1
    assert b != replica.encode(trail.stage(motif,1,0),0)
    assert capture(motif.source,motif.slots) == data
    trail.clear()
    trail.guide.push(0,0)
    trail.guide.push(0,unit*32)
    trail.guide.push(0,unit)
    assert trail.guide.heading(unit*32,unit/4).y == -1
    var t2 = perf_counter_ns()
    var many = trail.stage(motif,1,0)
    assert len(many.marks) == 128
    print("Spray 16384 points ns",t1-t0,"64 mixed copies ns",perf_counter_ns()-t2)
    trail.guide.push(0,0)
    var over = False
    try:
        _ = trail.stage(motif,1,0)
    except:
        over = True
    assert over
    trail = Spray()
    trail.pressure = True
    trail.point(0,0,7,True,True,False,False,0,True)
    trail.point(0,unit*2,7,True,False,False,False,1,True)
    trail.point(0,unit*2,7,True,False,True,False,0,True)
    var pressure = trail.stage(motif,1,0)
    assert pressure.marks[1].points[0].width == 1
    assert pressure.marks[3].points[0].width == 2.5
    assert pressure.marks[5].points[0].width == 4
    trail.point(3,6,5,False,True,False,False)
    trail.point(0,0,7,True,True,False,False,0.5,True)
    trail.point(0,0,7,True,False,False,True)
    assert replica.encode(trail.stage(motif,1,0),0) == replica.encode(pressure,0)
    trail.point(0,0,7,True,True,False,False,0.75,True)
    trail.point(0,0,7,True,False,False,False,0.5,True)
    trail.point(0,0,7,True,False,True,False,0,True)
    assert trail.stage(motif,1,0).marks[1].points[0].width == 2.5
    trail.point(0,0,7,True,True,False,False,0,False)
    trail.point(0,0,7,True,False,True,False,0,False)
    assert trail.stage(motif,1,0).marks[1].points[0].width == 4
    trail.spin = 90
    trail.shrink = 75
    var varied = trail.stage(motif,1,0)
    assert varied.marks[1].points[0].width < 4
    var varied_data = replica.encode(varied,0)
    assert replica.encode(trail.stage(motif,1,0),0) == varied_data
    trail.seed += 71
    assert replica.encode(trail.stage(motif,1,0),0) != varied_data
    print("Passed pressure interpolation, takeover, stationary dab, missing pressure, lift and variation")
    reject(List[UInt8]())
    for i in range(len(data)):
        data[i] ^= 1
        reject(data)
        data[i] ^= 1
    _ = data.pop()
    reject(data)
    var dense = Studio()
    var slots = List[Int]()
    for i in range(OBJECTS+1):
        var pts = List[InkVertex]()
        for j in range(9):
            pts.append(InkVertex(Float64(i),Float64(j),2))
        dense.append_mark(Mark(pts^,0x123456FF,0))
        if i < OBJECTS:
            slots.append(i)
    var start = perf_counter_ns()
    var saved = capture(dense,slots)
    var loaded = Stamp(saved)
    var t = perf_counter_ns()
    var placed = loaded.place(400,400,2,45)
    print("Stamp",len(saved),"bytes for",len(placed.marks),"marks, capture and open ns",t-start,"place ns",perf_counter_ns()-t)
    # Insert a full batch between existing marks. The previous stroke
    # stays available to undo, including its old placement and width.
    author.append_mark(Mark([InkVertex(3,4,2)],0x773311FF))
    var replace = replica.encode(placed,0,True,1,True)
    var prior = author.cursor
    replica.decode(author,replace,behind=True)
    assert author.cursor == prior+1 and author.visible_count() == OBJECTS+1
    assert author.marks[0].hidden and author.marks[OBJECTS+1].color == 0x773311FF
    assert author.marks[1].color == 0x123456FF and author.hidden_count == 1
    var invalid = False
    try:
        replica.decode(author,replace,behind=True)
    except:
        invalid = True
    assert invalid and author.cursor == prior+1
    author.marks[2].hidden = True
    author.finish_erase([2])
    author.undo()
    author.undo()
    assert author.visible_count() == 2 and author.hidden_count == 0
    assert author.offset(0).x == -30 and author.marks[1].color == 0x773311FF
    author.redo()
    author.redo()
    assert author.visible_count() == OBJECTS and author.hidden_count == 2
    assert author.marks[0].hidden and author.marks[2].hidden
    author.undo()
    author.undo()
    assert author.move_marks([0],20,20)
    assert not author.can_redo() and not len(author.slots) and author.visible_count() == 2
    print("Passed brush replacement, stack, undo, branching and hidden source rejection")
    var failed = False
    slots.append(OBJECTS)
    try:
        _ = capture(dense,slots)
    except:
        failed = True
    assert failed
    print("Passed stamp offsets, pressure, paint, placement, recovery, limits and byte corruption")
