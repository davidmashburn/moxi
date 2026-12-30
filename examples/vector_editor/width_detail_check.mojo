"""Pressure knots on an existing centerline. Exercise author and recovery paths."""
from std.time import perf_counter_ns
from moxi_vector.studio import Studio, Mark, GEOMETRY_HISTORY_BYTES
from moxi_vector.ink import InkVertex
from moxi_vector.widths import WidthStamp, WidthSplit, refine_widths, WIDTH_LIMIT
from recovery import Recovery
import width_panel as wp
import width_wire


def book() -> Studio:
    var s = Studio()
    var points = List[InkVertex]()
    for x in [0,0,2,2,8,8]:
        points.append(InkVertex(Float64(x),10,4))
    s.append_mark(Mark(points^,0x12345678))
    var selected: List[Int] = [0]
    assert s.move_marks(selected,40,90)
    return s^


def transfer() raises:
    var source = List[InkVertex]()
    for i in [0,2,3,3,4,7,8]:
        source.append(InkVertex(0,Float64(i),Float64(2+i)))
    source[2].width = 10
    var stamp = WidthStamp()
    stamp.capture(source)
    var s = book()
    var p = wp.WidthPanel(0,s.marks[0].points)
    p.action(wp.RECALL,0,s.marks[0].points,stamp)
    assert p.available and p.changed and len(p.preview) == 6
    p.action(wp.DETAIL,0,s.marks[0].points,stamp)
    assert p.available and p.changed and len(p.splits) == 3
    assert len(p.preview) == 9 and p.preview[4].width == 4
    var xs = [0,0,2,2,3,4,7,8,8]
    for i in range(len(xs)):
        assert p.preview[i].x == Float64(xs[i]) and p.preview[i].y == 10
    p.action(wp.SCALE,1,s.marks[0].points,stamp)
    p.action(wp.REVERSE,0,s.marks[0].points,stamp)
    assert p.available and len(p.splits) == 4 and len(p.preview) == 10
    assert p.preview[6].x == 5 and p.preview[6].width == 16
    p.action(wp.DETAIL,0,s.marks[0].points,stamp)
    assert not len(p.splits) and len(p.preview) == 6 and p.preview[3].x == 2
    p.action(wp.DETAIL,0,s.marks[0].points,stamp)
    p.action(wp.LOCAL,0,s.marks[0].points,stamp)
    assert not p.detail and not len(p.splits) and len(p.preview) == 6
    p.action(wp.RECALL,0,s.marks[0].points,stamp)
    p.action(wp.DETAIL,0,s.marks[0].points,stamp)
    var data = width_wire.detail(p.edit,p.splits)
    assert len(data) == 11+9*8+3*10
    var journal = Recovery()
    journal.has_header = True
    var before = s.revision
    for i in range(11):
        var bad = data.copy()
        var first = width_wire.DETAIL_HEADER+8*len(p.preview)
        if i == 0:
            _ = bad.pop()
        elif i == 1:
            bad[1] = 2
        elif i == 2:
            bad[9] = 2
        elif i == 3:
            bad[first] = 0
        elif i == 4:
            bad[first] = 1  # Stationary edge.
        elif i == 5:
            bad[first+10] = bad[first]
        elif i == 6:
            for j in range(8):
                bad[first+12+j] = bad[first+2+j]
        elif i == 7:
            for j in range(8):
                bad[first+22+j] = 255
        elif i == 8:
            for j in range(8):
                bad[width_wire.DETAIL_HEADER+j] = 0
        elif i == 9:
            s.layers[0].style.locked = True
        else:
            s.geometry_bytes = GEOMETRY_HISTORY_BYTES
        var rejected = False
        try:
            journal.apply(s,bad^)
        except:
            rejected = True
        assert rejected and s.revision == before and len(s.marks[0].points) == 6
        s.layers[0].style.locked = False
        s.geometry_bytes = 0
    var cold = book()
    journal.apply(cold,data^)
    var y = s.bounds(0).y1
    s.detail_stroke(p.edit,p.splits)
    assert s.geometry_bytes == 512+24*9 and s.bounds(0).y1 > y
    assert s.marks[0].color == 0x12345678 and s.offset(0).x == 40 and s.offset(0).y == 90
    s.undo()
    assert len(s.marks[0].points) == 6 and s.bounds(0).y1 == y and s.marks[0].points[0].width == 4
    s.redo()
    for i in range(len(xs)):
        var v = p.preview[i]
        var a = s.marks[0].points[i]
        var b = cold.marks[0].points[i]
        assert v.x == a.x and v.y == a.y and v.width == a.width
        assert b.x == a.x and b.y == a.y and b.width == a.width


def capacity() raises:
    var dense = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT):
        dense.append(InkVertex(Float64(i),0,Float64(1+i%2)))
    var target = List[InkVertex]()
    target.append(InkVertex(0,0,3))
    target.append(InkVertex(0,512,4))
    var stamp = WidthStamp()
    stamp.capture(dense)
    var splits = List[WidthSplit]()
    var start = perf_counter_ns()
    var widths = stamp.detailed(target,100,False,splits)
    var preview = refine_widths(target,widths,splits)
    var elapsed = perf_counter_ns()-start
    assert len(preview) == WIDTH_LIMIT and len(splits) == WIDTH_LIMIT-2
    assert preview[1].width == 4 and preview[2].width == 2
    print("Width detail, 2 to 32768 points, merge and reconstruction ns",elapsed)
    var matched = stamp.detailed(dense,100,False,splits)
    assert len(matched) == WIDTH_LIMIT and not len(splits)
    var reverse = stamp.detailed(dense,100,True,splits)
    assert not len(splits)
    for i in range(WIDTH_LIMIT):
        assert reverse[i] == dense[WIDTH_LIMIT-1-i].width
    # A third target sample at another distance would require 32,769.
    target.append(InkVertex(0,1024,4))
    var p = wp.WidthPanel(0,target)
    p.action(wp.REVERSE,0,target,stamp)
    p.action(wp.DETAIL,0,target,stamp)
    assert not p.available and not p.changed and not len(p.splits)
    assert len(p.preview) == 3 and p.preview[0].width == 3
    p.action(wp.DETAIL,0,target,stamp)
    assert p.available and len(p.preview) == 3
    # The middle knot cannot be represented on this translated segment.
    var pair = List[InkVertex]()
    pair.append(InkVertex(1e12,1,4))
    pair.append(InkVertex(1e12-0.0001220703125,1,4))
    stamp.capture(target)
    p = wp.WidthPanel(0,pair)
    p.action(wp.RECALL,0,pair,stamp)
    p.action(wp.DETAIL,0,pair,stamp)
    assert not p.available and not p.changed and len(p.preview) == 2


def main() raises:
    transfer()
    capacity()
    print("Passed detailed width preview, undo, recovery, malformed records and budgets")
