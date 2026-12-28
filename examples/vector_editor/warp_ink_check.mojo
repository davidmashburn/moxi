"""Sparse and saturated pressure centerlines, bounds and replay."""
from std.time import perf_counter_ns
from std.math import sqrt
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, GEOMETRY_HISTORY_BYTES
from moxi_vector.warp import WarpBrush, WarpMode, MAX_TWIST, MAX_RADIAL
from moxi_vector.warp_ink import warp_ink
from moxi_vector.widths import WIDTH_LIMIT
from recovery import Recovery
import width_wire


def denied(mut book: Studio, var record: List[UInt8]) raises:
    var revision = book.revision
    var redo = book.can_redo()
    var failed = False
    var cold = Recovery()
    cold.has_header = True
    try:
        cold.apply(book,record^)
    except:
        failed = True
    assert failed and revision == book.revision and redo == book.can_redo()


def compare(field: WarpBrush) raises -> Float64:
    # Interpolated width recovers the original parameter, even on a loop.
    var line: List[InkVertex] = [InkVertex(0,12,1),InkVertex(1024,12,17)]
    var bent = warp_ink(line,field,2)
    assert len(bent) > 2 and bent[0].x == 0 and bent[len(bent)-1].x == 1024
    var j = 1
    var peak = Float64(0)
    for i in range(16385):
        var width = 1+Float64(i)/1024
        while bent[j].width < width:
            j += 1
        var a = bent[j-1]
        var b = bent[j]
        var t = (width-a.width)/(b.width-a.width)
        var expected = field.move(InkVertex(Float64(i)/16,12,width))
        var dx = a.x+t*(b.x-a.x)-expected.x
        var dy = a.y+t*(b.y-a.y)-expected.y
        peak = max(peak,2*sqrt(dx*dx+dy*dy))
    return peak


def main() raises:
    var field = WarpBrush(90,0,64,0,250)
    var peak = compare(field)
    peak = max(peak,compare(WarpBrush(90,0,64,0,0,WarpMode.TWIRL,-MAX_TWIST)))
    peak = max(peak,compare(WarpBrush(90,0,64,0,0,WarpMode.SWELL,MAX_RADIAL)))
    peak = max(peak,compare(WarpBrush(90,0,64,0,0,WarpMode.PINCH,-MAX_RADIAL)))
    print("Peak deviation at 2x, points",peak)
    assert peak <= 0.11
    var dot: List[InkVertex] = [InkVertex(90,0,4)]
    var moved = warp_ink(dot,field,1)
    assert len(moved) == 1 and moved[0].y == 250 and moved[0].width == 4
    var samples: List[InkVertex] = [InkVertex(0,0,2),InkVertex(40,0,2),
        InkVertex(100,0,8),InkVertex(240,0,1),InkVertex(240,0,1)]
    var refused = False
    try:
        _ = warp_ink(samples,field,1,len(samples))
    except:
        refused = True
    assert refused
    refused = False
    try:
        _ = warp_ink(samples,WarpBrush(100,70,64,0,100),1)
    except:
        refused = True
    assert refused
    var book = Studio()
    book.append_mark(Mark(samples^,0xAABBCC88))
    var slots: List[Int] = [0]
    assert book.move_marks(slots,32000,150)
    var original = Int(book.marks[0].points.unsafe_ptr())
    var bent = warp_ink(book.marks[0].points,field,1)
    var n = len(bent)
    var record = width_wire.ink(0,bent,width_wire.WARP_INK)
    var bad = record.copy()
    _ = bad.pop()
    denied(book,bad^)
    denied(book,width_wire.ink(1,bent,width_wire.WARP_INK))
    denied(book,width_wire.ink(0,book.marks[0].points,width_wire.WARP_INK))
    var broken = bent.copy()
    broken[1].width = 12
    denied(book,width_wire.ink(0,broken,width_wire.WARP_INK))
    broken = bent.copy()
    for i in range(len(broken)):
        if broken[i].width == 8:
            broken[i].width = 7.99
    denied(book,width_wire.ink(0,broken,width_wire.WARP_INK))
    broken = bent.copy()
    broken[1].x = 2e12
    denied(book,width_wire.ink(0,broken,width_wire.WARP_INK))
    book.layers[0].style.locked = True
    denied(book,record.copy())
    book.layers[0].style.locked = False
    book.geometry_bytes = GEOMETRY_HISTORY_BYTES
    denied(book,record.copy())
    book.geometry_bytes = 0
    book.warp_stroke(0,bent^)
    var cost = book.geometry_bytes
    assert book.marks[0].points.capacity() == n
    assert cost == 512+24*n and book.marks[0].color == 0xAABBCC88
    assert book.offset(0).x == 32000 and book.bounds(0).y1 > 390
    assert book.layers[0].visibility.cached_bounds(0).y1 == book.bounds(0).y1
    book.undo()
    assert book.bounds(0).y1 < 160 and Int(book.marks[0].points.unsafe_ptr()) == original
    denied(book,width_wire.ink(0,broken,width_wire.WARP_INK))
    book.redo()
    assert width_wire.ink(0,book.marks[0].points,width_wire.WARP_INK) == record
    book.undo()
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,record.copy())
    assert width_wire.ink(0,book.marks[0].points,width_wire.WARP_INK) == record
    assert book.geometry_bytes == cost
    var full = Studio()
    var vertices = List[InkVertex](capacity=WIDTH_LIMIT)
    for i in range(WIDTH_LIMIT):
        vertices.append(InkVertex(Float64(i),10,Float64(1+i%10)))
    full.append_mark(Mark(vertices^,0xFF220088))
    var start = perf_counter_ns()
    full.warp_stroke(0,warp_ink(full.marks[0].points,WarpBrush(15000,10,96,0,60),1))
    var elapsed = perf_counter_ns()-start
    assert len(full.marks[0].points) == WIDTH_LIMIT and full.marks[0].points[15000].y == 70
    print("32768 samples, Warp and publish ns",elapsed,"history bytes",full.geometry_bytes)
