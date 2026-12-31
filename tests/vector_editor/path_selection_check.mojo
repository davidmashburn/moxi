"""A path can constrain paint without changing the drawing or allocating a page mask."""
from moxi.pixel_brush import PixelBrush
from moxi.pixel_lasso import MAX_LASSO_POINTS
from moxi.pixel_marquee import PixelMarquee, SUBTRACT, ADD
from moxi.pixel_tiles import MAX_SIDE, TILE_BYTES, PixelPlane
from moxi_vector.bezier import BezierPath
from moxi_vector.path_selection import path_selection
from moxi_vector.selection_trace import SelectionTrace


def reject(path: BezierPath):
    var failed = False
    try:
        _ = path_selection(path)
    except:
        failed = True
    assert failed


def square(mut path: BezierPath, lo: Float64, hi: Float64) raises:
    var start = path.count()
    path.append_line(lo,lo)
    path.append_line(hi,lo)
    path.append_line(hi,hi)
    path.append_line(lo,hi)
    path.close_loop(start)


def main() raises:
    var open = BezierPath()
    reject(open)
    open.append_line(0,0)
    open.append_line(16,0)
    reject(open)
    open.append_line(0,16)
    var revision = open.revision
    var triangle = path_selection(open,63.25,4)
    assert not open.closed and open.revision == revision
    assert triangle.coverage(63,5) == 191 and triangle.coverage(64,5) == 255
    assert triangle.coverage(63,20) == 0 and triangle.coverage(76,17) == 0
    assert path_selection(open).coverage(8,7) == 128
    open.set_closed(True)
    assert path_selection(open,63.25,4) == triangle
    var arc = open_arc()
    var arch = path_selection(arc)
    assert arch.lasso.count() > 4 and arch.coverage(15,22) == 255
    assert arch.coverage(15,24) == 0 and arch.coverage(0,21) == 0
    arc.append_line(32,32)
    assert arch == path_selection(open_arc())
    var compound = BezierPath()
    square(compound,0,128)
    reject(compound)
    square(compound,32,96)
    compound.set_closed(True)
    var solid = path_selection(compound)
    assert solid.coverage(64,64) == 255
    compound.even_odd = True
    var ring = path_selection(compound,-8,8)
    assert ring.coverage(80,80) == 0 and ring.coverage(88,80) == 255
    assert solid.coverage(64,64) == 255
    var area = PixelMarquee(0,0,128,128,False,False)
    area = area.combined(PixelMarquee(32,32,96,96,False,False),SUBTRACT)
    area = area.combined(PixelMarquee(60,60,68,68,False,False),ADD)
    var trace = SelectionTrace(area,128,128)
    while not trace.advance(512):
        pass
    var outline = trace^.finish()
    var restored = path_selection(outline)
    assert restored.lasso.contour_count() == 3
    for y in range(128):
        for x in range(128):
            assert restored.coverage(x,y) == area.coverage(x,y)
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    var brush = PixelBrush.start(8,0xFFFFFFFF,pencil=True)
    plane.begin(selection=restored)
    brush.draw(plane,68,64)
    assert plane.commit() and plane.tile_count() <= 4
    assert plane.sample(67,64) == 0xFFFFFFFF and plane.sample(68,64) == 0
    assert plane.undo() and plane.sample(67,64) == 0
    assert plane.redo() and plane.sample(67,64) == 0xFFFFFFFF
    var many = BezierPath()
    for i in range(MAX_LASSO_POINTS+1):
        many.append_line(Float64(i),Float64(i%2))
    reject(many)
    var fine = BezierPath()
    fine.append_line(0,0)
    for i in range(100):
        var x = Float64(i*64)
        fine.append_cubic(x,256,x+64,256,x+64,0)
    reject(fine)
    print("path selection checks passed")


def open_arc() raises -> BezierPath:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_cubic(0,32,32,32,32,0)
    return path^
