"""Geometry, history and cold command checks for direct path editing."""
from moxi_vector.bezier import BezierPath, BezierKind, locate_segment
from moxi_vector.reshape import PathPatch, PathChange, Tangent, shape_node, shape_segment, link_handle
from moxi_vector.studio import Studio, Mark, LayerStyle
from moxi_vector.ink import InkSample, InkVertex
from moxi_vector.archive import encode_mark
from recovery import Recovery, LAYER_MARK
from nodes import Nodes
from color_wire import ALL_PAINT_RANGES
import path_wire


def fixture(closed: Bool = False, filled: Bool = False) raises -> Studio:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_line(90,120)
    path.append_line(180,0)
    path.append_line(240,0)
    path.set_closed(closed)
    var book = Studio()
    book.append_curve(path^,0xFF4455FF,4,0,filled=filled)
    return book^


def reject(mut book: Studio, data: List[UInt8]) raises:
    var revision = book.revision
    var failed = False
    try:
        path_wire.decode(book,data)
    except:
        failed = True
    assert failed and book.revision == revision


def insertion() raises:
    var path = BezierPath()
    path.append_line(0,0)
    path.append_cubic(0,0,0,0,800,0)
    path.append_cubic(950,600,350,900,0,400)
    path.set_closed(True)
    var at = locate_segment(path,100,2,14,0.04)
    assert at.segment == 0 and abs(at.t-0.5) < 1e-5
    assert locate_segment(path,100,2,14,0.04,1).segment < 0
    assert locate_segment(path,100,-200,14,0.04).segment < 0
    var seam = locate_segment(path,2,300,14,0.04)
    assert seam.segment == 2 and seam.t == 0.25
    for i in range(1,50):
        var p = path._segment(1).at(Float64(i)/50)
        var edge = locate_segment(path,p.x,p.y,14,0.04)
        assert edge.segment == 1
        var q = path._segment(1).at(edge.t)
        assert abs(p.x-q.x) < 0.1 and abs(p.y-q.y) < 0.1
    var cursor = Nodes()
    var book = Studio()
    book.append_curve(path^,0xAA11CCFF,3,0)
    var slots: List[Int] = [0]
    assert book.move_marks(slots,55,45)
    var before = book.curves[0]._knots.copy()
    cursor.begin(book,InkSample(1,55,345),1)
    assert not cursor.finish(book)
    assert cursor.insertion.segment == 2 and cursor.insertion.t == 0.25
    var journal = Recovery()
    journal.has_header = True
    var command = Recovery.split_command(0,2,seam.t)
    assert len(command)==17
    journal.apply(book,command^)
    assert book.curves[0]._knots[3].y == 300
    book.undo()
    assert book.curves[0]._knots == before
    book.redo()
    assert book.curves[0]._knots[3].y == 300
    book.undo()
    for t in [0.0,1.0,-0.5,2.0]:
        var failed = False
        try:
            journal.apply(book,Recovery.split_command(0,1,t))
        except:
            failed = True
        assert failed and book.can_redo() and book.curves[0]._knots == before
    var old = Recovery.split_command(0,0,0.5)
    assert len(old)==9 and old[0]==12
    journal.apply(book,old^)
    assert book.curves[0]._knots[1].x == 100
    print("Passed projected tap, nonlinear cubic, closing seam, exact replay and previous midpoint records")


def main() raises:
    insertion()
    # All possible first bytes of a legacy mark frame, including 48
    # (radial paint), 56 (Pen to pressure) and 80 (palette ranges).
    for layer in range(2):
        var journal = Recovery()
        journal.has_header = True
        var legacy = Studio()
        if layer:
            assert legacy.change_layer(layer,LayerStyle(True,False,100))
        for n in range(1,33):
            var points = List[InkVertex]()
            for i in range(n):
                points.append(InkVertex(Float64(i),10,3))
            var record = encode_mark(Mark(points^,0xFF4455FF))
            assert Int(record[0]) == (16+24*n)%256
            if layer:
                record.append(LAYER_MARK)
                record.append(UInt8(layer))
            journal.apply(legacy,record^)
            assert len(legacy.marks) == n and len(legacy.marks[n-1].points) == n
            assert legacy.marks[n-1].layer == layer
        # Larger marks can also match the layer and low pair-count bytes.
        # 16 + 24*2744 = 65872. Its prefix is [80,1,1,0].
        for filled in range(2):
            var points = List[InkVertex]()
            for i in range(2744):
                points.append(InkVertex(Float64(i),Float64(i%2),3))
            var record = encode_mark(Mark(points^,0xFF4455FF,filled=Bool(filled)))
            assert record[0] == ALL_PAINT_RANGES and record[1] == 1 and record[2] == 1
            if layer:
                record.append(LAYER_MARK)
                record.append(UInt8(layer))
            journal.apply(legacy,record^)
            assert legacy.marks[32+filled].layer == layer
            assert legacy.marks[32+filled].filled == Bool(filled)
            assert len(legacy.marks[32+filled].points) == 2744
    var book = fixture()
    var replay = fixture()
    var before = book.curves[0]._knots.copy()
    var patch = shape_node(book.curves[0],1,Tangent.SYMMETRIC)
    var data = path_wire.encode(0,patch)
    path_wire.decode(replay,data)
    assert book.patch_path(0,patch)
    assert book.curves[0]._knots == replay.curves[0]._knots
    assert book.curves[0]._knots[0].outgoing == BezierKind.CUBIC
    var k = book.curves[0]._knots[1]
    assert k.in_x == 40 and k.out_x == 140 and k.in_y == 120 and k.out_y == 120
    assert k.outgoing == BezierKind.CUBIC and book.cursor == 2
    book.undo()
    assert book.curves[0]._knots == before
    assert not book.patch_path(0,shape_node(book.curves[0],1,Tangent.FREE))
    data[10] = 88
    reject(book,data)
    _ = data.pop()
    reject(book,data)
    data[1] = 66
    reject(book,data)
    assert book.can_redo()
    book.redo()
    assert book.curves[0]._knots == replay.curves[0]._knots
    var n = Nodes()
    n.slot = 0
    n.vertex = 1
    n.tangent = Tangent.SYMMETRIC
    n.begin(book,InkSample(1,140,120),1)
    assert n.drag(book,InkSample(1,130,150))
    assert book.curves[0]._knots[1].in_y == 90
    n.cancel(book)
    assert book.curves[0]._knots[1] == k and book.cursor == 2
    n.tangent = Tangent.SMOOTH
    n.begin(book,InkSample(1,40,120),1)
    assert n.drag(book,InkSample(1,90,100))
    assert n.finish(book)
    assert book.curves[0]._knots[1].out_y == 170
    book.undo()
    assert book.curves[0]._knots[1] == k
    assert book.patch_path(0,shape_segment(book.curves[0],1,False))
    assert not book.curves[0].uses_handle(1,False)
    assert not book.curves[0].uses_handle(2,True)
    assert book.curves[0].uses_handle(1,True)
    assert book.curves[0]._knots[1].out_x == k.out_x
    assert book.patch_path(0,shape_segment(book.curves[0],1,True))
    assert book.curves[0]._knots[1] == k
    assert book.patch_path(0,shape_segment(book.curves[0],3,True))
    assert book.curves[0]._knots[2].out_x == 200 and book.curves[0]._knots[3].in_x == 220
    for i in range(4):
        var original = book.curves[0]._knots.copy()
        var remove = PathPatch.at(book.curves[0],i,PathChange.REMOVE)
        path_wire.decode(book,path_wire.encode(0,remove))
        assert book.curve_knots_used == 3
        book.undo()
        assert book.curves[0]._knots == original and book.curve_knots_used == 4
        book.redo()
        assert book.curve_knots_used == 3
        book.undo()
    assert book.patch_path(0,PathPatch.at(book.curves[0],0,PathChange.CLOSE))
    assert book.curves[0].closed
    assert book.patch_path(0,shape_node(book.curves[0],0,Tangent.SMOOTH))
    assert book.curves[0]._knots[3].outgoing == BezierKind.CUBIC
    assert book.patch_path(0,PathPatch.at(book.curves[0],0,PathChange.OPEN))
    assert not book.curves[0].closed
    book.undo()
    assert book.curves[0].closed
    var fill = fixture(True,True)
    assert not fill.patch_path(0,PathPatch.at(fill.curves[0],0,PathChange.OPEN))
    assert not fill.patch_path(0,PathPatch.at(fill.curves[0],1,PathChange.REMOVE))
    fill.layers[0].style.locked = True
    assert not fill.patch_path(0,patch)
    print("Passed node tangents, cancel, pair replay, segment conversion, deletion and closure")
