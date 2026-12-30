"""Pressure editing, bounded history and recovery contracts."""
from std.time import perf_counter_ns
from moxi_vector.studio import Studio, Mark
from moxi_vector.bezier import BezierPath
from moxi_vector.guide import PathMeasure
from moxi_vector.ink import InkVertex
from moxi_vector.widths import Profile, WidthStamp, WidthEdit, profile_widths, WIDTH_HISTORY, WIDTH_LIMIT
from recovery import Recovery
from moxi_vector.widths import WidthGrips
import width_panel as wp
import width_wire


def fixture() -> Studio:
    var s = Studio()
    var p = List[InkVertex]()
    for x in [0,1,1,5,10]:
        p.append(InkVertex(Float64(x),0,Float64(x+2)))
    s.append_mark(Mark(p^,0x98765588))
    return s^


def check_bad(mut s: Studio, var record: List[UInt8]) raises:
    var revision = s.revision
    var refused = False
    try:
        width_wire.decode(s,record)
    except:
        refused = True
    assert refused and s.revision == revision


def check_stamp() raises:
    var stamp = WidthStamp()
    var target = List[InkVertex]()
    for x in [0,1,2,2,5,8]:
        target.append(InkVertex(Float64(x),3,10))
    var source = List[InkVertex]()
    source.append(InkVertex(2,0,2))
    source.append(InkVertex(2,3,1))
    source.append(InkVertex(2,3,4))
    source.append(InkVertex(11,3,8))
    var denied = False
    try:
        _ = stamp.fit(target,100,False)
    except:
        denied = True
    assert denied
    stamp.capture(source)
    assert stamp.ready() and len(stamp.levels) == 3
    assert stamp.positions[1] == 0.25 and stamp.levels[1] == 0.5
    var forward = stamp.fit(target,100,False)
    assert forward[0] == 2.5 and forward[1] == 3.75
    assert forward[2] == 5 and forward[3] == 5
    assert forward[4] == 7.5 and forward[5] == 10
    var backward = stamp.fit(target,200,True)
    assert backward[0] == 20 and backward[5] == 5
    assert abs(backward[4]-35.0/3) < 1e-10
    assert backward[2] == backward[3]
    var dot = List[InkVertex]()
    dot.append(InkVertex(0,1,2))
    dot.append(InkVertex(0,1,4))
    for mode in range(4):
        denied = False
        try:
            if mode == 0:
                stamp.capture(dot)
            elif mode == 1:
                _ = stamp.fit(dot,100,False)
            elif mode == 2:
                source[1].width = 0
                stamp.capture(source)
            else:
                source[1].width = 1e6
                _ = stamp.fit(source,200,False)
        except:
            denied = True
        assert denied and stamp.ready() and stamp.levels[0] == 0.25
    var s = fixture()
    var cold = fixture()
    var values = stamp.fit(s.marks[0].points,50,True)
    var command = WidthEdit(0,values.copy())
    var data = width_wire.encode(command)
    assert s.edit_widths(command^)
    stamp = WidthStamp()
    assert not stamp.ready()
    width_wire.decode(cold,data)
    s.undo()
    assert s.marks[0].points[0].width == 2
    s.redo()
    for i in range(len(values)):
        assert cold.marks[0].points[i].width == values[i] and s.marks[0].points[i].width == values[i]


def pressure_curve() raises:
    var book = Studio()
    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(512,0)
    var points = PathMeasure(line).stroke(12)
    assert len(points) == 129 and points[64].x == 256
    var widths = profile_widths(points,Profile.BOTH,100)
    assert abs(widths[0]-1.2) < 1e-8 and widths[64] == 12 and widths[128] == widths[0]
    book.append_curve(line^,0x10203088,12,0)
    var path = BezierPath()
    path.append_line(10,50)
    path.append_line(17,55)
    path.append_cubic(65,350,340,100,500,200)
    book.append_curve(path^,0x115577CC,14,0)
    var selected: List[Int] = [1]
    assert book.move_marks(selected,9,23)
    var t = perf_counter_ns()
    var arch = PathMeasure(book.curves[1]).stroke(14)
    var weights = profile_widths(arch,Profile.GROW,200)
    var corner = False
    for i in range(len(arch)):
        arch[i].width = weights[i]
        corner = corner or (arch[i].x == 17 and arch[i].y == 55)
    assert corner and len(arch) > 129
    var data = width_wire.ink(1,arch)
    print("Pressure curve",len(arch),"points, sampling, taper and journal ns",perf_counter_ns()-t)
    var journal = Recovery()
    journal.has_header = True
    var revision = book.revision
    for i in range(5):
        var bad = data.copy()
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad[1] = 0
        elif i == 2:
            for j in range(8):
                bad[width_wire.HEADER+16+j] = 0
        elif i == 3:
            bad[width_wire.HEADER] ^= 1
        else:
            book.layers[0].style.locked = True
        var refused = False
        try:
            journal.apply(book,bad^)
        except:
            refused = True
        assert refused and book.revision == revision
    book.layers[0].style.locked = False
    var samples = book.curve_samples_used
    journal.apply(book,data.copy())
    assert book.marks[1].curve < 0 and book.curve_knots_used == 2 and book.offset(1).x == 9
    assert book.marks[1].color == 0x115577CC
    assert book.curve_samples_used < samples and book.layers[0].slots[1] == 1
    for i in range(len(arch)):
        var p = book.marks[1].points[i]
        assert p.x == arch[i].x and p.y == arch[i].y and p.width == weights[i]
    book.undo()
    assert book.marks[1].curve == 1 and book.curve_knots_used == 5 and book.curve_samples_used == samples
    assert book.curves[1]._knots[1].out_y == 350 and book.contour_cost == 0
    book.redo()
    assert len(book.marks[1].points) == len(arch)
    book.undo()
    # A conversion borrows the original row. Branching must not retire it.
    assert book.move_marks(selected,10,0)
    assert len(book.curves) == 2 and not book.can_redo()
    journal.apply(book,data^)
    book.expand_stroke(0,book.outline_stroke(0))
    book.undo()
    book.undo()
    assert book.marks[0].curve == 0 and book.marks[1].curve == 1


def handle_check():
    var points: List[InkVertex] = [InkVertex(0,0,12),InkVertex(40,0,12),
                                   InkVertex(40,0,16),InkVertex(40,5,32)]
    var a = WidthGrips(points,0,2)
    assert a.nx == 0 and a.ny == 1 and a.reach(100) == 40
    assert a.hit(0,40,100) == 1 and a.hit(0,-40,100) == -1
    assert a.hit(0,0,25) == 0 and a.hit(25,40,100) == 0
    assert a.adjust(100,1,90,16) == 200 and a.adjust(100,-1,-90,16) == 25
    var b = WidthGrips(points,1,1)
    var c = WidthGrips(points,2,1)
    assert b.nx == c.nx and b.ny == c.ny and b.nx == -b.ny and b.ny > 0.7
    var d = WidthGrips(points,3,4)
    assert d.nx == -1 and d.ny == 0 and d.reach(100) == 88
    assert d.adjust(100,1,-64,0) == 200 and d.adjust(400,-1,64,0) == 400
    points[3].x = 0
    points[3].y = 0
    assert WidthGrips(points,1,1).ny == -1


def main() raises:
    handle_check()
    pressure_curve()
    var s = fixture()
    check_stamp()
    var original = s.marks[0].points.copy()
    var both = profile_widths(original,Profile.BOTH,100)
    assert abs(both[0]-0.2) < 1e-10 and abs(both[4]-1.2) < 1e-10
    assert both[3] == 7 and both[1] == both[2] and both[1] < 1.3
    var grown = profile_widths(original,Profile.GROW,200)
    assert grown[0] == 0.4 and grown[4] == 24 and abs(grown[3]-7.7) < 1e-10
    var fade = profile_widths(original,Profile.FADE,100)
    assert fade[0] == 2 and abs(fade[4]-1.2) < 1e-10
    var edit = WidthEdit(0,both.copy())
    var data = width_wire.encode(edit)
    assert s.edit_widths(edit^)
    assert s.bounds(0).x1 < 16 and s.profile_cost > 0
    var cold = fixture()
    var journal = Recovery()
    journal.has_header = True
    journal.apply(cold,data.copy())
    for i in range(len(original)):
        var point = cold.marks[0].points[i]
        assert point.x == original[i].x and point.y == original[i].y
        assert point.width == both[i] and point.width == s.marks[0].points[i].width
    assert s.edit_widths(WidthEdit(0,profile_widths(s.marks[0].points,Profile.UNIFORM,100)))
    for point in s.marks[0].points:
        assert point.width == 7
    s.undo()
    s.undo()
    assert s.profile_cost == 0 and s.bounds(0).x1 >= 16
    for i in range(len(original)):
        assert s.marks[0].points[i].width == original[i].width
    assert not s.edit_widths(WidthEdit(0,profile_widths(original,Profile.PRESSURE,100)))
    s.layers[0].style.locked = True
    check_bad(s,data.copy())
    s.layers[0].style.locked = False
    s.profile_cost = WIDTH_HISTORY
    check_bad(s,data.copy())
    s.profile_cost = 0
    var corrupt = data.copy()
    corrupt[5] = 0
    check_bad(s,corrupt^)
    _ = data.pop()
    check_bad(s,data^)
    var invalid = grown.copy()
    invalid[4] = 0
    assert not s.edit_widths(WidthEdit(0,invalid^)) and s.can_redo()
    s.redo()
    s.redo()
    assert s.marks[0].points[0].width == 7
    s.undo()
    assert s.edit_widths(WidthEdit(0,grown^))
    assert not s.can_redo() and len(s.profiles) == 2
    s.undo()
    assert s.marks[0].points[0].width == both[0]
    var local = profile_widths(original,Profile.LOCAL,200,center=1,reach=80)
    assert local[1] == 6 and local[2] == 6 and local[3] == 10.5 and local[4] == 12
    assert local[0] == 2*(1+0.875*0.875*1.25)
    var reverse = profile_widths(original,Profile.LOCAL,25,center=4,reach=50)
    assert reverse[0] == 2 and reverse[3] == 7 and reverse[4] == 3
    var crossing = List[InkVertex]()
    for i in [0,1,2,1,0]:
        crossing.append(InkVertex(Float64(i),0,8))
    var start_only = profile_widths(crossing,Profile.LOCAL,50,center=0,reach=50)
    assert start_only[0] == 4 and start_only[1] == 6 and start_only[4] == 8
    var bad_target = False
    try:
        _ = profile_widths(original,Profile.LOCAL,50,center=len(original))
    except:
        bad_target = True
    assert bad_target
    var large = List[InkVertex](capacity=WIDTH_LIMIT+1)
    for i in range(WIDTH_LIMIT):
        large.append(InkVertex(Float64(i),10,6))
    var start = perf_counter_ns()
    var values = profile_widths(large,Profile.BOTH,150)
    assert len(values) == WIDTH_LIMIT and values[WIDTH_LIMIT//2] == 9
    print("Width profile",WIDTH_LIMIT,"samples us",Float64(perf_counter_ns()-start)/1000)
    var panel = wp.WidthPanel(0,large,WIDTH_LIMIT//2)
    var empty = WidthStamp()
    panel.action(wp.LOCAL,0,large,empty)
    var x = Float64(WIDTH_LIMIT//2)
    _ = panel.point(x,50,1,2,False,True,False,False,large,empty)
    start = perf_counter_ns()
    for i in range(1,33):
        assert panel.point(x,50+Float64(i),1,2,False,False,False,False,large,empty)
    print("32 width previews on",WIDTH_LIMIT,"samples us",Float64(perf_counter_ns()-start)/1000)
    assert panel.preview[WIDTH_LIMIT//2].width == 18
    assert not panel.point(x,10,1,3,False,False,True,False,large,empty)
    assert panel.percent == 300
    # A pen supersedes a finger, cancelling the finger's unconfirmed pull.
    _ = panel.point(x,-30,1,3,True,True,False,False,large,empty)
    assert panel.percent == 100
    _ = panel.point(x,-46,1,3,True,False,False,False,large,empty)
    assert panel.percent == 200
    _ = panel.point(x,0,1,3,True,False,False,True,large,empty)
    assert panel.percent == 100 and not panel.drag and not panel.changed
    var stamp = WidthStamp()
    for i in range(WIDTH_LIMIT):
        large[i].width = Float64(i%5+1)
    start = perf_counter_ns()
    stamp.capture(large)
    var recalled = stamp.fit(large,100,True)
    print("Capture and reverse",WIDTH_LIMIT,"samples us",Float64(perf_counter_ns()-start)/1000)
    for i in range(WIDTH_LIMIT):
        assert abs(recalled[i]-large[WIDTH_LIMIT-1-i].width) < 1e-9
    large.append(InkVertex(1,10,2))
    var refused = False
    try:
        _ = profile_widths(large,Profile.PRESSURE,200)
    except:
        refused = True
    assert refused
    print("Passed pressure, arc-length profiles, repeated points, exact undo/redo, replay and budgets")
