"""Path appearance does not alter author geometry, layer or placement."""
from moxi_vector.studio import Studio, PathPaint, MAX_PAINT_EDITS
from moxi_vector.bezier import BezierPath
from recovery import Recovery
from std.sys import size_of
from moxi_vector.studio import CurveInfo
from moxi_vector.arrange import pick_key
from moxi_vector.pick import InkSweep, checked_mark_hit
from moxi_vector.hit_probe import HitProbe
from moxi_vector.lasso import Lasso, select_lasso
from moxi_vector.blend import blend
from transform import selection_transform, stage_transform
import base
import replica
import paint_panel as ui
import paint_wire


def fixture(closed: Bool = True) raises -> Studio:
    var book = Studio()
    var path = BezierPath()
    path.append_line(10,10)
    path.append_line(100,10)
    path.append_line(100,200)
    path.set_closed(closed)
    book.append_curve(path^,0xFEEFA551,1.23456,0)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,25,32)
    return book^


def refuse(mut book: Studio, data: List[UInt8]) raises:
    var revision = book.revision
    var rejected = False
    try:
        paint_wire.decode(book,data)
    except:
        rejected = True
    assert rejected and revision == book.revision


def both() raises:
    var book = fixture()
    var cold = fixture()
    var both = PathPaint(0x33669980,40,True,0xFFEEDD81)
    var initial = book.path_paint(0)
    var journal = Recovery()
    journal.has_header = True
    var data = paint_wire.encode(0,both)
    assert len(data) == paint_wire.SIZE+4
    journal.apply(cold,data.copy())
    book.set_path_paint(0,both)
    assert book.path_paint(0) == cold.path_paint(0) == both
    assert abs(book.bounds(0).x0-15)<0.0001
    var slots: List[Int] = [0]
    var border = InkSweep(143,86,143,86,0)
    assert checked_mark_hit(book,0,border) and pick_key(book,slots,border) == 0
    assert not checked_mark_hit(book,0,InkSweep(146,86,146,86,0))
    var sample = HitProbe(book,118,90)
    assert sample.advance(book) and sample.color == both.outline
    var center = HitProbe(book,90,90)
    assert center.advance(book) and center.color == both.color
    var box = Lasso()
    assert box.append(140,85) and box.append(144,85) and box.append(144,95) and box.append(140,95)
    assert len(select_lasso(book,box).slots) == 1
    book.undo()
    assert book.path_paint(0) == initial and not checked_mark_hit(book,0,border)
    book.redo()
    assert book.path_paint(0) == both
    var record = base.pen_record(book,0)
    assert len(record) == base.pen_payload_bytes(book.curves[0],both.outline) and len(record)%8 == 3
    var restored = Studio()
    base.read_pen(restored,record,False)
    assert restored.path_paint(0) == both and checked_mark_hit(restored,0,border)
    var batch = replica.stage_copies(book,slots,replica.Repeat.DUPLICATE,500,500,70)
    replica.decode(book,replica.encode(batch,0))
    assert book.path_paint(1) == both
    book.set_path_paint(1,PathPaint(0x55889944,12,True,0xBBAAFF61))
    var middle = blend(book,0,1,1)
    assert middle.path_paint(0) == PathPaint(0x44779962,26,True,0xDDCCEE71)
    var transform = selection_transform(book,slots,45,2)
    var rotated = stage_transform(book,slots,transform)
    assert rotated.path_paint(0).outline == both.outline and rotated.path_paint(0).width == 80
    book.set_path_paint(0,PathPaint(0,20,True,0x112233FF))
    var clear = HitProbe(book,130,70)
    assert clear.advance(book) and clear.color == 0x112233FF
    var panel = ui.PaintPanel(book,0)
    panel.action(ui.SWAP,0)
    assert panel.value == panel.original and not panel.can_swap()
    panel.action(ui.STROKE,0)
    panel.action(ui.BOTH,0)
    panel.action(ui.FILL,0)
    panel.action(ui.BOTH,0)
    assert (panel.value.outline & 255) != 0
    book.set_path_paint(1,PathPaint(0x11223300,20,False))
    panel = ui.PaintPanel(book,1)
    panel.action(ui.BOTH,0)
    assert not panel.can_both() and panel.value == panel.original
    var skip = HitProbe(book,140,120)
    assert skip.advance(book,samples=1) and skip.slot == -1
    refuse(book,paint_wire.encode(0,PathPaint(0xFFFFFFFF,12,True,0x11223300)))
    refuse(book,paint_wire.encode(0,PathPaint(0xFFFFFFFF,12,False,0x112233FF)))
    data[1] = 0
    refuse(book,data)
    data[1] = 1
    for i in range(paint_wire.SIZE,len(data)):
        data[i] = 0
    refuse(book,data)
    _ = data.pop()
    refuse(book,data)
    for i in range(base.PEN_HEADER,base.PEN_HEADER+4):
        record[i] = 0
    var failed = False
    try:
        base.read_pen(restored,record,False)
    except:
        failed = True
    assert failed and len(restored.marks) == 1
    print("Passed dual paint transfer, border selection, sampler, blend and copies. CurveInfo bytes",size_of[CurveInfo]())


def main() raises:
    var book = fixture()
    var cold = fixture()
    var journal = Recovery()
    journal.has_header = True
    both()
    var initial = book.path_paint(0)
    var before = book.bounds(0)
    var knots = book.curves[0]._knots.copy()
    var fill = PathPaint(initial.color,initial.width,True)
    var stroke = PathPaint(0xCA461880,40,False)
    var data = paint_wire.encode(0,fill)
    assert len(data) == 18
    book.set_path_paint(0,fill)
    assert abs(book.bounds(0).x0-35)<0.0001
    journal.apply(cold,data.copy())
    assert cold.path_paint(0) == fill
    book.set_path_paint(0,stroke)
    journal.apply(cold,paint_wire.encode(0,stroke))
    assert cold.path_paint(0) == stroke
    assert abs(book.bounds(0).x0-15)<0.0001 and abs(book.bounds(0).y1-252)<0.0001
    assert book.curves[0]._knots == knots
    book.undo()
    assert book.path_paint(0) == fill
    book.undo()
    assert book.path_paint(0) == initial and book.bounds(0).x0 == before.x0
    book.redo()
    book.redo()
    assert book.path_paint(0) == stroke
    book.undo()
    refuse(book,data)
    refuse(book,paint_wire.encode(1,stroke))
    refuse(book,paint_wire.encode(0,PathPaint(0,0,False)))
    data[1] = 2
    refuse(book,data)
    _ = data.pop()
    refuse(book,data)
    assert book.can_redo()
    book.set_path_paint(0,initial)
    assert not book.can_redo() and len(book.paints) == 2
    var line = fixture(False)
    refuse(line,paint_wire.encode(0,fill))
    line.paint_cursor = MAX_PAINT_EDITS
    refuse(line,paint_wire.encode(0,stroke))
    print("Passed path paint bounds, fractional width, exact history, admission and 18-byte replay")
