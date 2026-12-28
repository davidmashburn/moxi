"""Authored paints across layers, restacks, misses and cache pressure."""
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.appearance import borrow_paint
from moxi_vector.gradient import Gradient
from moxi_vector.shapes import ShapeKind, shape_path
from paint_panel import PaintPanel, Grip
import paint_wire
from moxi_vector.bezier import BezierPath
from moxi_vector.hit_probe import HitProbe
from moxi_vector.ink import InkVertex
from moxi_vector.stacking import Depth
from moxi_vector.studio import Studio, Mark, LayerStyle
from sample_panel import Sampler, RGB, RGBA, STYLE


def put(mut book: Studio, x: Float64, y: Float64, color: UInt32):
    var points: List[InkVertex] = [InkVertex(x,y,10)]
    book.append_mark(Mark(points^,color,book.current_layer))


def color(book: Studio, x: Float64, y: Float64) raises -> UInt32:
    var scan = HitProbe(book,x,y)
    var count = 0
    while not scan.advance(book,1,1):
        count += 1
        assert count <= len(book.marks)+len(book.layers)
    return book.marks[scan.slot].color if scan.slot >= 0 else UInt32(0)


def styles(n: Int, radial: Bool) raises:
    var book = Studio()
    var ramp = Gradient(0xFEE3A0FF,20,40,80,70,radial,-20.0 if radial else 0.0,45.0 if radial else 0.0)
    ramp.stops.insert(0,0.35,0x009977FF,109)
    ramp.stops.set_alpha(0,201)
    var src = shape_path(ShapeKind.RECTANGLE,0,0,100,100)
    book.append_curve(src^,0xAA22DDA0,12,0,filled=True,outline=0x22113391,ramp=ramp)
    var one: List[Int] = [0]
    assert book.move_marks(one,500,90)
    assert book.change_layer(0,LayerStyle(True,True,58))
    assert book.change_layer(1,LayerStyle(True,False,100))
    for i in range(n):
        put(book,2000+Float64(i),25,0x699338FF)
    var dst = shape_path(ShapeKind.RECTANGLE,100,300,400,350)
    book.append_curve(dst^,0x225599FF,5,1,filled=True)
    var target = n+1
    var move: List[Int] = [target]
    assert book.move_marks(move,-20,15)
    var picker = Sampler(True)
    picker.choose(STYLE)
    var t0 = perf_counter_ns()
    picker.begin(book,500,110)
    var slices = 1
    while not picker.advance(book,0):
        slices += 1
        assert picker.probe and slices < 150
    var t1 = perf_counter_ns()
    assert picker.source == 0 and (n < 8192 or slices > 1)
    var panel = PaintPanel(book,target)
    panel.interior = 2
    panel.editing_border = True
    panel.sample_style(book,picker.source)
    var t2 = perf_counter_ns()
    var style = panel.value
    assert panel.interior == -1 and not panel.editing_border and panel.grip == Grip.NONE
    assert style.color == 0xAA22DDA0 and style.outline == 0x22113391 and style.width == 12
    assert style.ramp.stops == ramp.stops and style.ramp.radial == radial
    assert abs(style.ramp.x-160)<1e-8 and abs(style.ramp.y-320)<1e-8
    if radial:
        assert abs(style.ramp.u-340)<1e-8 and abs(style.ramp.v-335)<1e-8
        assert abs(style.ramp.sx+60)<1e-8 and abs(style.ramp.sy-22.5)<1e-8
    # Every corresponding local point samples the same color, including
    # on a diagonal linear gradient under a nonuniform scale.
    for i in range(10):
        var x = Float64(i*9+4)
        var y = Float64(i*7+3)
        assert ramp.sample(style.color,x,y) == style.ramp.sample(style.color,100+3*x,300+y/2)
    var t3 = perf_counter_ns()
    var data = paint_wire.encode(target,style)
    book.set_path_paint(target,style)
    var t4 = perf_counter_ns()
    assert book.path_paint(target) == style and book.path_paint(0).ramp == ramp
    book.undo()
    assert book.path_paint(target) == panel.original and book.can_redo()
    paint_wire.decode(book,data)
    assert book.path_paint(target) == style and not book.can_redo()
    assert borrow_paint(book,target,target) == style
    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(0,100)
    book.append_curve(line^,0x125588FF,13,1)
    var open_panel = PaintPanel(book,target+1)
    var refused = False
    try:
        open_panel.sample_style(book,0)
    except:
        refused = True
    assert refused and open_panel.original == open_panel.value
    panel.sample_style(book,target+1)
    assert panel.value == book.path_paint(target+1) and panel.value.width == 13
    if n:
        refused = False
        try:
            panel.sample_style(book,1)
        except:
            refused = True
        assert refused and panel.value == book.path_paint(target+1)
    print(n,"covering slots. Hit / fit / encode and apply ns",t1-t0,t2-t1,t4-t3,
          "slices",slices,"radial",radial,"bytes",len(data))


def main() raises:
    styles(1000000 if len(argv()) > 1 and argv()[1] == "--million" else 10000,True)
    styles(0,False)
    var book = Studio()
    assert color(book,0,0) == 0
    put(book,15,15,0xFAE457FF)
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(40,0)
    path.append_line(0,40)
    path.set_closed(True)
    book.append_curve(path^,0x99112288,2,0,filled=True)
    assert color(book,15,15) == 0x99112288 and color(book,39,39) == 0
    var selected: List[Int] = [0]
    assert book.restack(selected,Depth.FRONT)
    assert color(book,15,15) == 0xFAE457FF
    book.undo()
    var moving: List[Int] = [1]
    assert book.move_marks(moving,10,10)
    assert color(book,8,8) == 0 and color(book,25,25) == 0x99112288
    assert book.change_layer(1,LayerStyle(True,False,100))
    put(book,25,25,0x12345678)
    put(book,25,25,0xFFFFEE00)
    assert book.change_layer(1,LayerStyle(True,True,25))
    assert color(book,25,25) == 0x12345678
    var picker = Sampler()
    picker.begin(book,25,25)
    assert picker.advance(book,0xFEDCBAFF).value() == 0x123456FF
    picker.choose(STYLE)
    assert picker.mode == RGB
    picker.choose(RGBA)
    picker.begin(book,25,25)
    assert picker.advance(book,0xFEDCBAFF).value() == 0x12345678
    picker.begin(book,65,65)
    assert not picker.advance(book,0xFFFFFFFF) and picker.missed
    book.marks[2].hidden = True
    assert color(book,25,25) == 0x99112288
    book.marks[2].hidden = False
    var stale = HitProbe(book,25,25)
    assert not stale.advance(book,1,1)
    assert book.change_layer(1,LayerStyle(False,True,25))
    assert color(book,25,25) == 0x99112288
    var failed = False
    try:
        _ = stale.advance(book)
    except:
        failed = True
    assert failed
    assert book.change_layer(1,LayerStyle(True,False,100))
    for i in range(65536):
        put(book,80+Float64(i),30,0x443322FF)
    var scan = HitProbe(book,25,25)
    var before = perf_counter_ns()
    assert not scan.advance(book,8,1)
    book.release_visibility()
    var slices = 1
    while not scan.advance(book,8192,8192):
        slices += 1
        assert slices < 12
    assert scan.slot == 2 and slices >= 7
    print("Eyedropper cache eviction and 65536 positions ns",perf_counter_ns()-before,"slices",slices)
