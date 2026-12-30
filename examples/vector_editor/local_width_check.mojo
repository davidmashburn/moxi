"""Check fractional width placement, grip takeover, storage and capacity."""
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark
from moxi_vector.widths import Profile, WidthStamp, WidthGrips, WidthSplit, WIDTH_LIMIT, refine_widths
from moxi_vector.local_width import pick_width, between_widths
from recovery import Recovery
import width_panel as wp
import width_wire


def line() -> List[InkVertex]:
    return [InkVertex(0,10,4),InkVertex(400,10,12)]


def placement() raises:
    var points = line()
    assert pick_width(points,5,10,1) == 0
    assert pick_width(points,395,10,1) == 1
    assert pick_width(points,5,10,2) == 0.0125
    assert pick_width(points,200,32,1) == 0.5
    assert pick_width(points,200,32.1,1) == -1
    assert pick_width(points,200,10,1e-6) == 0
    assert pick_width(points,200,10,1e6) == 0.5
    var splits = List[WidthSplit]()
    var widths = between_widths(points,0.5,25,300,splits)
    var p = refine_widths(points,widths,splits)
    assert len(p) == 5 and p[1].width == 6 and p[2].width == 24 and p[3].width == 10
    for i in range(5):
        assert p[i].x == Float64(100*i) and p[i].y == 10
    var first = points[0]
    points[0] = points[1]
    points[1] = first
    widths = between_widths(points,0.75,25,50,splits)
    p = refine_widths(points,widths,splits)
    assert len(p) == 4 and p[1].width == 8 and p[2].x == 100 and p[2].width == 3
    var grips = WidthGrips(points,0,10,0.75)
    assert grips.ny == -1 and grips.travel == 30
    assert grips.adjust(100,1,50,15) == 50 and grips.pull(100,0,-19) == 150
    assert grips.pull(300,40,4) == 300 and grips.pull(300,0,100) == 400
    # Repeated samples at a reach limit and a later crossing.
    var repeated = List[InkVertex]()
    for x in [0,100,100,300,400]:
        repeated.append(InkVertex(1e10+Float64(x),-1e10,8))
    assert pick_width(repeated,1e10+100,-1e10,2) == 1
    widths = between_widths(repeated,2.5,25,200,splits)
    p = refine_widths(repeated,widths,splits)
    assert len(p) == 6 and p[3].width == 16 and p[3].x == 1e10+200
    assert p[1].width == p[2].width == p[4].width == 8
    var end = repeated[0]
    repeated.append(end)
    assert pick_width(repeated,1e10+200,-1e10,1) == 2.5
    widths = between_widths(repeated,2.5,100,200,splits)
    p = refine_widths(repeated,widths,splits)
    assert len(p) == 7 and p[1].width == p[2].width and p[0].width > p[6].width


def drawing() -> Studio:
    var s = Studio()
    s.append_mark(Mark(line(),0x12345678))
    var selected: List[Int] = [0]
    assert s.move_marks(selected,90,-60)
    return s^


def gesture() raises:
    var points = line()
    var p = wp.WidthPanel(0,points)
    var stamp = WidthStamp()
    p.action(wp.LOCAL,0,points,stamp)
    _ = p.point(200,10,1,1,False,True,True,False,points,stamp)
    assert p.center == 0.5 and not p.changed and not len(p.splits)
    _ = p.point(200,10,1,1,False,True,False,False,points,stamp)
    _ = p.point(200,46,1,1,False,False,True,False,points,stamp)
    assert p.percent == 300 and len(p.splits) == 3
    for x in [300,500]:
        _ = p.point(100,10,1,2,False,True,False,False,points,stamp)
        _ = p.point(100,70,1,2,False,False,False,False,points,stamp)
        assert p.center == 0.25 and p.percent == 400
        _ = p.point(Float64(x),10,1,3,True,True,False,False,points,stamp)
        if x == 300:
            assert p.center == 0.75 and p.percent == 300
            _ = p.point(300,90,1,3,True,False,True,True,points,stamp)
        _ = p.point(100,70,1,2,False,False,True,False,points,stamp)
        assert not p.drag and p.center == 0.5 and p.percent == 300
        assert len(p.splits) == 3 and p.preview[2].width == 24
    _ = p.point(200,82,1,4,True,True,False,False,points,stamp)
    _ = p.point(200,42,1,4,True,False,True,False,points,stamp)
    assert p.percent == 50 and p.preview[2].width == 4
    var s = drawing()
    var cold = drawing()
    var journal = Recovery()
    journal.has_header = True
    journal.apply(cold,width_wire.detail(p.edit,p.splits))
    s.detail_stroke(p.edit,p.splits)
    s.undo()
    assert len(s.marks[0].points) == 2 and s.marks[0].points[1].width == 12
    s.redo()
    assert s.offset(0).x == cold.offset(0).x == 90 and cold.offset(0).y == -60
    for i in range(5):
        var a = s.marks[0].points[i]
        var b = cold.marks[0].points[i]
        assert a.x == b.x == p.preview[i].x and a.width == b.width == p.preview[i].width
    p.action(wp.FIRST,0,points,stamp)
    assert p.available and not len(p.splits) and len(p.preview) == 2


def shoulders() raises:
    var points = line()
    var panel = wp.WidthPanel(0,points)
    var stamp = WidthStamp()
    var both = wp.FIRST+Profile.BOTH.value
    panel.action(both,0,points,stamp)
    assert panel.available and panel.changed and panel.needs_detail() and len(panel.splits) == 2
    assert len(width_wire.detail(panel.edit,panel.splits)) == 63
    for i in range(4):
        var expected: List[Float64] = [0.4,6,10,1.2]
        assert panel.preview[i].x == 100*Float64(i+Int(i>=2))
        assert abs(panel.preview[i].width-expected[i]) < 1e-12
    panel.action(wp.DETAIL,0,points,stamp)
    assert panel.uses_detail() and len(panel.splits) == 2
    stamp.capture(panel.preview)
    panel.action(wp.RECALL,0,points,stamp)
    assert not panel.uses_detail() and len(panel.preview) == 2
    panel.action(both,0,points,stamp)
    panel.action(wp.TIP,1,points,stamp)
    assert not panel.changed and panel.available and len(panel.preview) == 2
    panel.action(wp.SCALE,0.6,points,stamp)
    assert panel.changed and panel.preview[1].width == 30 and not len(panel.splits)
    panel.action(wp.LOCAL,0,points,stamp)
    assert not panel.uses_detail() and len(panel.preview) == 2
    panel.action(wp.DETAIL,0,points,stamp)
    assert len(panel.splits) == 1 and panel.preview[0].width == 10 and panel.preview[1].width == 6
    assert len(width_wire.detail(panel.edit,panel.splits)) == 45
    _ = panel.point(200,10,1,1,True,True,False,False,points,stamp)
    assert panel.needs_detail() and len(panel.splits) == 3
    _ = panel.point(200,20,1,1,True,False,True,True,points,stamp)
    assert panel.center == 0 and panel.detail and len(panel.splits) == 1
    _ = panel.point(400,10,1,2,True,True,True,False,points,stamp)
    assert panel.detail and panel.preview[1].x == 300 and panel.preview[2].width == 30
    panel.action(wp.SCALE,0.2,points,stamp)
    assert panel.detail and not panel.changed and not len(panel.splits)
    panel.action(wp.FIRST,0,points,stamp)
    assert not panel.has_detail() and not panel.detail
    var bend: List[InkVertex] = [InkVertex(50,50,8),InkVertex(50,0,4),InkVertex(50,0,12),InkVertex(-100,0,6)]
    panel = wp.WidthPanel(0,bend,2)
    panel.action(both,0,bend,stamp)
    assert not panel.uses_detail() and len(panel.preview) == 4
    panel.action(wp.DETAIL,0,bend,stamp)
    assert len(panel.splits) == 1 and abs(panel.preview[3].x+50) < 1e-12 and abs(panel.preview[3].width-8) < 1e-12
    assert panel.preview[1].width == 4 and panel.preview[2].width == 12
    panel.action(wp.LOCAL,0,bend,stamp)
    panel.action(wp.SCALE,0.6,bend,stamp)
    panel.action(wp.DETAIL,0,bend,stamp)
    assert len(panel.splits) == 1 and abs(panel.preview[3].x) < 1e-12 and abs(panel.preview[3].width-10) < 1e-12
    assert panel.preview[1].width == 10 and panel.preview[2].width == 30
    bend[0].y += 1e-13
    panel = wp.WidthPanel(0,bend)
    panel.action(both,0,bend,stamp)
    panel.action(wp.DETAIL,0,bend,stamp)
    assert len(panel.splits) == 1
    bend[2].width = 1e6
    panel.action(wp.SCALE,1,bend,stamp)
    assert not panel.available and not panel.changed and len(panel.preview) == 4


def full_shoulders() raises:
    var dense = List[InkVertex](capacity=WIDTH_LIMIT)
    var stamp = WidthStamp()
    for i in range(WIDTH_LIMIT-2):
        dense.append(InkVertex(Float64(i),0,8))
    for extra in range(3):
        if extra:
            dense.append(InkVertex(Float64(len(dense)),0,8))
        var p = wp.WidthPanel(0,dense)
        p.action(wp.FIRST+Profile.BOTH.value,0,dense,stamp)
        var start = perf_counter_ns()
        p.action(wp.DETAIL,0,dense,stamp)
        var elapsed = perf_counter_ns()-start
        if not extra:
            assert p.available and len(p.splits) == 2 and len(p.preview) == WIDTH_LIMIT
            print("Detailed Both tips 32766 ns",elapsed,"journal bytes",len(width_wire.detail(p.edit,p.splits)))
        else:
            assert not p.available and not p.changed and not len(p.splits)
            p.action(wp.DETAIL,0,dense,stamp)
            assert p.available and not len(p.splits) and p.changed
        if extra == 2:
            # A full stroke may still match both shoulders without any insertion.
            dense[0].x = -1
            p = wp.WidthPanel(0,dense)
            p.action(wp.FIRST+Profile.BOTH.value,0,dense,stamp)
            p.action(wp.DETAIL,0,dense,stamp)
            assert p.available and p.changed and not len(p.splits)


def capacity() raises:
    var dense = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT-3):
        dense.append(InkVertex(Float64(i),0,4))
    var splits = List[WidthSplit]()
    var start = perf_counter_ns()
    var center = pick_width(dense,16382.5,0,32)
    var picked = perf_counter_ns()
    var widths = between_widths(dense,center,25,200,splits)
    var p = refine_widths(dense,widths,splits)
    var elapsed = perf_counter_ns()-picked
    assert center == 16382.5 and len(p) == WIDTH_LIMIT and len(splits) == 3
    assert p[splits[1].index].width == 8
    print("Local width 32765 points, pick and reshape ns",picked-start,elapsed)
    var stamp = WidthStamp()
    for i in range(3):
        dense.append(InkVertex(Float64(len(dense)),0,4))
        var panel = wp.WidthPanel(0,dense)
        panel.action(wp.LOCAL,0,dense,stamp)
        _ = panel.point(16382.5,0,32,1,True,True,False,False,dense,stamp)
        _ = panel.point(16382.5,2,32,1,True,False,True,False,dense,stamp)
        if i == 1:
            # Both reach limits coincide with existing samples.
            assert panel.available and len(panel.splits) == 1
        else:
            assert not panel.available and not panel.changed and not len(panel.splits)
            assert len(panel.preview) == len(dense)
        _ = panel.point(100,0,32,2,True,True,True,False,dense,stamp)
        assert panel.available and panel.changed and not len(panel.splits)


def main() raises:
    placement()
    gesture()
    capacity()
    shoulders()
    full_shoulders()
    print("Passed local widths between samples, takeover, cancel, replay and limits")
