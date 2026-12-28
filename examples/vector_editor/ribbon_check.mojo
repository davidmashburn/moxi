"""Art brush geometry, pressure, bounded work and one-step replay."""
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierKind, BezierPath, bezier_geometry_bounds
from moxi_vector.guide import PathMeasure, GUIDE_POINTS
from moxi_vector.gradient import Gradient
from moxi_vector.ink import InkVertex
from moxi_vector.ribbon import Ribbon, Ends, Tiles, TileFit
from moxi_vector.studio import Studio, Mark
from moxi_vector.visibility import InkBounds
from spray import Spray
from stamps import capture, Stamp
import art_brush
import replica


def p(x: Float64, y: Float64, width: Float64 = 1) -> InkVertex:
    return InkVertex(x,y,width)


def main() raises:
    var shape = BezierPath()
    shape.append_line(0,0)
    shape.append_cubic(30,40,70,40,100,0)
    shape.append_line(50,-10)
    shape.set_closed(True)
    var b = bezier_geometry_bounds(shape)
    assert b == InkBounds(0,-10,100,30)
    var guide = PathMeasure()
    guide.push(80,10)
    guide.push(80,410)
    var ribbon = Ribbon(guide,b,0.5)
    var result = ribbon.path(shape)
    assert result.count() == 3 and result.closed
    var edge = result.segment(0)
    assert edge.kind == BezierKind.CUBIC and edge.p0.x == 85 and edge.p0.y == 10
    assert abs(edge.p1.x-65) < 1e-8 and abs(edge.p2.y-290) < 1e-8
    var flipped = Ribbon(guide,b,0.5,1,True,True)
    assert flipped.map(p(0,0)).x == 75 and flipped.map(p(0,0)).y == 410
    var pressure = Ribbon(guide,b,1,1,False,False,[Float32(0),Float32(1)])
    var stroke: List[InkVertex] = [p(0,30,8),p(100,30,4)]
    assert len(pressure.frames) == 2
    var varying = pressure.stroke(stroke,False,256)
    assert varying[0].x == 75 and varying[0].width == 2
    assert varying[len(varying)-1].width == 4 and varying[len(varying)-1].x == 60
    assert abs(pressure.map(p(50,30)).x-67.5) < 1e-7
    print("Art brush exact bounds, vertical frame, reversal, flip and width interpolation passed")

    var locks = Ends(10,30)
    var band = Ribbon(guide,b,0.5,ends=locks)
    assert abs(band.map(p(10,0)).y-15) < 1e-8 and abs(band.map(p(70,0)).y-395) < 1e-8
    var locked = band.path(shape)
    var a = locked.segment(0)
    var c = locked.segment(1)
    assert a.kind == BezierKind.CUBIC and abs(a.p3.y-15) < 1e-8
    assert c.kind == BezierKind.CUBIC and abs(c.p3.y-395) < 1e-8
    var rev = Ribbon(guide,b,0.5,reverse=True,ends=locks)
    assert abs(rev.map(p(10,0)).y-405) < 1e-8 and abs(rev.map(p(70,0)).y-25) < 1e-8
    var fine = Ribbon(guide,b,1,ends=Ends(1,1))
    var thin = fine.stroke(stroke,False,10)
    assert len(thin) == 4 and abs(thin[1].y-11) < 1e-7 and abs(thin[2].y-409) < 1e-7
    assert abs(thin[1].width-7.96) < 1e-8 and abs(thin[2].width-4.04) < 1e-8
    var short = PathMeasure()
    short.push(0,0)
    short.push(40,0)
    var refused = False
    try:
        _ = Ribbon(short,b,1,ends=locks)
    except:
        refused = True
    assert refused
    assert not Ends(60,0).fits(100,400,1)
    var backtrack = BezierPath()
    backtrack.append_line(0,10)
    backtrack.append_cubic(90,50,90,-50,0,-10)
    var lobed = Ribbon(guide,b,1,ends=Ends(30,0))
    var lobe = lobed.path(backtrack)
    var crossings = 0
    for k in lobe._knots:
        crossings += Int(abs(k.y-40) < 1e-8)
    assert crossings == 2
    # A non-dyadic tangency at x=40. The hull crosses but the curve
    # stays entirely to the right, x(t) = 40 + 90*(t-1/3)^2.
    var tangent = BezierPath()
    tangent.append_line(50,0)
    tangent.append_cubic(30,30,40,60,80,90)
    var touch = Ribbon(guide,InkBounds(0,0,100,90),1,ends=Ends(40,0))
    var grazing = touch.path(tangent)
    assert grazing.count() <= 3
    assert abs(grazing.segment(0).p3.y-50) < 1e-8
    print("Protected ends, narrow caps, reversals, variable ink widths and repeated crossings passed")

    var loop = BezierPath()
    for i in range(2):
        var inset = Float64(i)*5
        loop.append_line(inset,inset)
        loop.append_line(100-inset,inset)
        loop.append_line(100-inset,20-inset)
        loop.append_line(inset,20-inset)
        loop.close_loop(i*4)
    loop.set_closed(True)
    loop.even_odd = True
    var book = Studio()
    book.append_curve(loop^,0xCC3311AA,2,0,filled=True,outline=0x112233FF)
    book.append_mark(Mark(stroke^,0x771122FF))
    assert book.move_marks([0,1],21,52)
    var motif = Stamp(capture(book,[0,1]))
    assert art_brush.art_bounds(motif) == InkBounds(21,52,121,82)
    var trail = Spray()
    trail.point(0,40,2,True,True,False,False)
    trail.point(120,100,2,True,False,False,False)
    trail.point(240,40,2,True,False,False,False)
    trail.point(360,-20,2,True,False,False,False)
    trail.point(480,40,2,True,False,True,False)
    var art = art_brush.stage(motif,trail,1,1,False,False)
    assert art.curves[0].even_odd and art.curves[0].compound()
    art.curves[0].validate_loops()
    assert art.path_paint(0).outline == 0x112233FF and art.marks[1].points[0].width == 8
    var high = False
    var low = False
    for k in art.curves[0]._knots:
        high |= k.y < 0
        low |= k.y > 75
    assert high and low
    var curved = art_brush.stage(motif,trail,1,1,False,False,Ends(10,10),TileFit.STRETCH,5)
    assert len(curved.marks) == 10
    for i in range(4):
        ref src = curved.curves[i]
        ref next = curved.curves[i+1]
        # Consecutive edges share one exact position, even on a bend.
        var end_x = next._knots[0].x
        var end_y = next._knots[0].y
        var found = False
        for k in src._knots:
            found |= k.x == end_x and k.y == end_y
        assert found
    var tiles = Tiles(TileFit.STRETCH,0,551,100,64)
    assert tiles.count == 6
    var spaced = Tiles(TileFit.SPACE,0,551,100,64)
    assert spaced.count == 5
    assert abs(spaced.interval(1)[0]*551-112.75) < 1e-9
    assert spaced.interval(4)[1] == 1
    var centered = Tiles(TileFit.SPACE,0,150,100,64)
    assert centered.count == 1 and abs(centered.interval(0)[0]*150-25) < 1e-9
    assert Tiles(TileFit.SPACE,0,50,100,64).span == 1
    for count in [6,65]:
        refused = False
        try:
            _ = Tiles(TileFit.SPACE,count,551,100,64)
        except:
            refused = True
        assert refused
    refused = False
    try:
        _ = Tiles(TileFit.STRETCH,0,1e12,1e-6,64)
    except:
        refused = True
    assert refused
    var frame = BezierPath()
    frame.append_line(0,0)
    frame.append_line(100,0)
    frame.append_line(100,100)
    frame.append_line(0,100)
    frame.set_closed(True)
    var closed = PathMeasure(frame)
    var ring = Ribbon(closed,b,1)
    var seam = Tiles(TileFit.STRETCH,4,400,100,64,True)
    ring.tile(seam,0)
    var start_join = ring.map(p(0,20))
    ring.tile(seam,3)
    var last_join = ring.map(p(100,20))
    assert start_join.x == last_join.x and start_join.y == last_join.y
    assert start_join.x > 7 and start_join.y > 7
    var gaps = Tiles(TileFit.SPACE,4,400,80,64,True)
    assert abs(gaps.interval(0)[0]-0.025) < 1e-9
    assert abs(gaps.interval(3)[1]-0.975) < 1e-9
    print("Closed border shared frame and equal seam gaps passed")
    var data = replica.encode(art,0)
    var dest = Studio()
    replica.decode(dest,data)
    assert replica.encode(dest,0) == data
    dest.undo()
    assert not dest.visible_count()
    dest.redo()
    assert dest.visible_count() == 2 and dest.curves[0].compound()
    var failed = False
    try:
        var limited = Ribbon(trail.guide,b,1)
        _ = limited.path(shape,8)
    except:
        failed = True
    assert failed
    var back = PathMeasure()
    back.push(0,0)
    back.push(80,0)
    back.push(0,0)
    failed = False
    try:
        _ = Ribbon(back,b,1)
    except:
        failed = True
    assert failed
    book.append_curve(shape^,0x110033FF,3,0,filled=True,ramp=Gradient(0x881133FF,0,0,100,0))
    var gradient = Stamp(capture(book,[2]))
    failed = False
    try:
        _ = art_brush.stage(gradient,trail,1,1,False,False)
    except:
        failed = True
    assert failed
    print("Compound S-bend, outline, undo, exact replay, limits and gradient refusal passed")

    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(100,0)
    book.append_curve(line^,0x225588FF,16,0)
    var pen = Stamp(capture(book,[3]))
    trail.point(0,20,2,True,True,False,False,0,True)
    trail.point(300,20,2,True,False,False,False,1,True)
    trail.point(300,20,2,True,False,True,False,0,True)
    trail.pressure = True
    var weighted = art_brush.stage(pen,trail,1,1,False,False)
    ref samples = weighted.marks[0].points
    assert len(samples) >= 2 and samples[0].width == 4 and samples[len(samples)-1].width == 16
    var patterned = art_brush.stage(pen,trail,1,1,False,False,fit=TileFit.STRETCH)
    assert len(patterned.marks) == 3
    for i in range(3):
        ref segment = patterned.marks[i].points
        assert abs(segment[0].x-100*Float64(i)) < 1e-8
        assert abs(segment[0].width-Float64(4+4*i)) < 1e-8
    print("Shared pattern joins, arc length, natural gaps, limits and pressure passed")
    trail.pressure = False
    var uniform = art_brush.stage(pen,trail,1,1,False,False)
    assert uniform.curves[0].count() == 2 and uniform.path_paint(0).width == 16
    print("Pressure Pen strokes expand to ink only when width varies")

    trail.point(0,20,2,True,True,False,False)
    for i in range(1,GUIDE_POINTS):
        var x = 600*Float64(i)/Float64(GUIDE_POINTS-1)
        trail.point(x,20+x*x/600,2,True,False,i == GUIDE_POINTS-1,False)
    var start = perf_counter_ns()
    var dense = art_brush.stage(motif,trail,1,1,False,False)
    var elapsed = perf_counter_ns()-start
    assert len(dense.marks) == 2
    print(GUIDE_POINTS,"sample Art brush ns",elapsed,"knots",dense.curve_knots_used,
          "ink points",len(dense.marks[1].points),"record bytes",len(replica.encode(dense,0)))
