"""Sparse paint, local handles, covector math, branching and exact replay."""
from moxi_vector.affine import Affine, Axes
from moxi_vector.bezier import BezierPath
from moxi_vector.gradient import Gradient
from moxi_vector.hit_probe import HitProbe
from moxi_vector.studio import Studio, PathPaint
from transform import stage_transform
from recovery import Recovery
import base
import replica
import paint_wire


def fixture() raises -> Studio:
    var book = Studio()
    var p = BezierPath()
    p.append_line(10,10)
    p.append_line(110,10)
    p.append_line(110,110)
    p.append_line(10,110)
    p.set_closed(True)
    book.append_curve(p^,0x00000080,4,0,filled=True)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,25,32)
    return book^


def main() raises:
    fades(False)
    fades(True)
    interior(False)
    interior(True)
    exercise(False)
    exercise(True)
    assert not Gradient(0xFF,1,1,2,3,True,2,4).valid()
    assert not Gradient(0xFF,1,1,2,3,True,0,0).valid()
    assert not Gradient(0xFF,1,1,2,3,False,1,0).valid()


def exercise(radial: Bool) raises:
    var book = fixture()
    var slots: List[Int] = [0]
    var paint = book.path_paint(0)
    assert not len(book.gradients.rows)
    paint.ramp = Gradient(0xFFFFFFFF,40,60,80,60,radial,0,20.0 if radial else 0.0)
    paint.outline = 0xBB0033DD
    book.set_path_paint(0,paint)
    var cold = fixture()
    var data = paint_wire.encode(0,paint)
    var journal = Recovery()
    journal.has_header = True
    journal.apply(cold,data.copy())
    assert cold.path_paint(0) == paint
    var center = HitProbe(book,85,92)
    assert center.advance(book) and center.color == 0x80808080
    if radial:
        assert paint.ramp.sample(paint.color,40,60) == paint.color
        assert paint.ramp.sample(paint.color,40,70) == 0x80808080
        assert paint.ramp.sample(paint.color,20,20) == 0xFFFFFF80
    else:
        assert paint.ramp.sample(paint.color,20,20) == paint.color
    assert paint.ramp.sample(paint.color,100,23) == 0xFFFFFF80
    book.undo()
    assert not len(book.gradients.rows)
    book.redo()
    assert book.path_paint(0) == paint
    var pen = base.pen_record(book,0)
    var reopened = Studio()
    base.read_pen(reopened,pen,False)
    assert reopened.path_paint(0) == paint and reopened.offset(0).x == 25
    assert len(pen) == base.pen_payload_bytes(book.curves[0],paint.outline,True,radial)

    for i in range(4):
        var axes = Axes(-0.5 if i < 2 else 1.25,2,35,i%2 == 1)
        var t = Affine(32,1.5,110,37,axes=axes)
        var stage = stage_transform(book,slots,t,replacing=True)
        var result = stage.path_paint(0)
        for j in range(11):
            var x = Float64(j*9+11)
            var y = Float64(j*7+24)
            var sample = t.point(x+25,y+32)
            assert result.ramp.sample(paint.color,sample.x,sample.y) == paint.ramp.sample(paint.color,x,y)
        var copy = Studio()
        replica.decode(copy,replica.encode(stage,0))
        assert copy.path_paint(0) == result
        book.replace_geometry(slots,stage^,0)
        assert book.path_paint(0) == result
        book.undo()
        assert book.path_paint(0) == paint
        book.redo()
        assert book.path_paint(0) == result
        book.undo()
        copy.undo()
        var fresh = fixture()
        fresh.marks[0].placement = -1
        copy.append_group(fresh^,0)
        assert not len(copy.gradients.rows) and not copy.path_paint(0).ramp.end
    if radial:
        for i in range(len(data)-16,len(data)):
            data[i] = 0
    else:
        data[22] = 0
    var rejected = False
    try:
        paint_wire.decode(book,data)
    except:
        rejected = True
    assert rejected
    assert not Gradient(0xFF,10,10,10,10).valid()
    print("Passed gradient sampling, placement, history branching, transforms and replay")


def interior(radial: Bool) raises:
    var book = fixture()
    var paint = book.path_paint(0)
    paint.ramp = Gradient(0xFFFFFFFF,40,60,80,60,radial,0,20.0 if radial else 0.0)
    paint.ramp.stops.insert(0,0.75,0x0000FFFF)
    paint.ramp.stops.insert(0,0.25,0xFF0000FF)
    assert paint.ramp.sample(paint.color,50,60) == 0xFF000080
    assert paint.ramp.sample(paint.color,60,60) == 0x80008080
    assert paint.ramp.sample(paint.color,70,60) == 0x0000FF80
    assert paint.ramp.stops.reversed().colors[0] == 0x0000FFFF
    assert paint.ramp.stops.reversed().reversed() == paint.ramp.stops
    paint.ramp.stops.insert(1,0.5,0xFFFF00FF)
    paint.ramp.stops.insert(3,0.9,0xFF00FFFF)
    assert paint.ramp.valid()
    var invalid = paint.ramp
    invalid.stops.offsets[3] = 0.7500002
    assert not invalid.valid()
    var journal = Recovery()
    journal.has_header = True
    paint.outline = 0x334455FF
    var data = paint_wire.encode(0,paint)
    journal.apply(book,data.copy())
    assert book.path_paint(0) == paint
    var pen = base.pen_record(book,0)
    var reopened = Studio()
    base.read_pen(reopened,pen,False)
    assert reopened.path_paint(0) == paint
    assert len(pen) == base.pen_payload_bytes(book.curves[0],paint.outline,True,radial,4)
    var where = len(data)-49
    for i in range(5):
        var bad = data.copy()
        if i < 2:
            bad[where] = UInt8(5*i)
        elif i == 2:
            _ = bad.pop()
        elif i == 3:
            bad.append(0)
        else:
            bad[where+9] = 0
        var rejected = False
        try:
            journal.apply(book,bad^)
        except:
            rejected = True
        assert rejected and book.path_paint(0) == paint
    var slots: List[Int] = [0]
    var t = Affine(32,1.5,110,37,axes=Axes(-0.5,2,35,True))
    var stage = stage_transform(book,slots,t,replacing=True)
    assert stage.path_paint(0).ramp.stops == paint.ramp.stops
    var copy = Studio()
    replica.decode(copy,replica.encode(stage,0))
    assert copy.path_paint(0) == stage.path_paint(0)
    book.undo()
    assert not len(book.gradients.rows)
    book.redo()
    assert book.path_paint(0) == paint
    print("Passed interior colors, transform, repeat, replay, invalid counts and records")


def fades(radial: Bool) raises:
    var book = fixture()
    var paint = book.path_paint(0)
    paint.ramp = Gradient(0xFFFFFFFF,40,60,80,60,radial,0,20.0 if radial else 0.0)
    paint.ramp.stops.set_alpha(0,0)
    assert paint.ramp.sample(paint.color,40,60) == 0
    assert paint.ramp.sample(paint.color,60,60) == 0x80808040
    assert paint.ramp.sample(paint.color,80,60) == 0xFFFFFF80
    for n in range(5):
        var data = paint_wire.encode(0,paint)
        var journal = Recovery()
        journal.has_header = True
        journal.apply(book,data.copy())
        assert book.path_paint(0) == paint
        var pen = base.pen_record(book,0)
        assert len(pen) == base.pen_payload_bytes(book.curves[0],0,True,radial,n,True)
        var cold = Studio()
        base.read_pen(cold,pen,False)
        assert cold.path_paint(0) == paint
        var twice = paint.ramp.stops.reversed().reversed()
        assert twice.fades == paint.ramp.stops.fades and twice.count() == n
        for k in range(n):
            assert twice.colors[k] == paint.ramp.stops.colors[k]
            assert abs(twice.at(k)-paint.ramp.stops.at(k)) < 1e-14
        assert paint.ramp.stops.reversed().alpha(n+1) == 0
        var snapshot = paint.ramp.stops
        var bad = snapshot
        bad.set_alpha(n+2,0)
        assert not bad.valid()
        for i in range(2):
            var invalid = data.copy()
            if i == 0:
                _ = invalid.pop()
            else:
                for k in range(n+2):
                    invalid[len(invalid)-1-k] = 0
            var rejected = False
            try:
                journal.apply(book,invalid^)
            except:
                rejected = True
            assert rejected and book.path_paint(0) == paint
        if n < 4:
            paint.ramp.stops.insert(0,0.8-0.2*Float64(n),0x000000FF,UInt32(32*n))
            var check = paint.ramp.stops
            check.remove(0)
            assert check == snapshot
    book.undo()
    assert book.path_paint(0).ramp.stops.count() == 3
    book.redo()
    assert book.path_paint(0) == paint
    var slots: List[Int] = [0]
    var t = Affine(15,1.2,100,70,axes=Axes(-0.5,2,35,True))
    var stage = stage_transform(book,slots,t,replacing=True)
    assert stage.path_paint(0).ramp.stops == paint.ramp.stops
    var copy = Studio()
    replica.decode(copy,replica.encode(stage,0))
    assert copy.path_paint(0) == stage.path_paint(0)
    print("Passed transparent stops, insertion, removal, transforms, reversal, undo, compact and cold records")
