"""Automatic handles interpolate the current anchors, independently per contour."""
from moxi_vector.anchor_set import AnchorSet
from moxi_vector.bezier import BezierKind
from moxi_vector.point_shape import PointShape, shape_points
from moxi_vector.studio import Studio
from moxi_vector.svg_import import import_svg_path


def main() raises:
    var book = Studio()
    var p = import_svg_path("M0 0C11 12 83 -50 90 0V360")
    p._knots[2].in_x = 190  # Dormant on the straight edge.
    p._knots[2].out_y = 460  # Outside the open path.
    book.append_curve(p^,0x445599FF,2,0)
    var d = AnchorSet(book.curves[0],1)
    assert shape_points(d,book,0,PointShape.AUTO) == 2
    assert d.path._knots[0] == book.curves[0]._knots[0]
    var k = d.path._knots[1]
    assert abs(k.in_x-70) < 1e-10 and abs(k.in_y+20) < 1e-10
    assert abs(k.out_x-130) < 1e-10 and abs(k.out_y-40) < 1e-10
    assert k.outgoing == BezierKind.CUBIC and d.path._knots[2].in_x == 90
    assert d.count == 1 and d.focus == 1 and d.changed == 2
    assert d.basis(book.curves[0],1) == k
    d.select(True)
    assert shape_points(d,book,0,PointShape.AUTO) == 2
    assert d.path._knots[0].out_x == 30 and d.path._knots[0].out_y == 0
    assert d.path._knots[2].in_y == 240 and d.path._knots[2].out_y == 460
    assert d.path._knots[1] == k
    var rev = d.path.revision
    assert shape_points(d,book,0,PointShape.AUTO) == 0 and d.path.revision == rev

    var loops = import_svg_path("M0 0H120V120H0Z M30 30V90H90V30Z",filled=True)
    loops.even_odd = True
    book.append_curve(loops^,0x445599FF,2,0,filled=True)
    var ring = AnchorSet(book.curves[1],4)
    ring.select(True)
    assert shape_points(ring,book,1,PointShape.AUTO) == 8
    assert ring.path.even_odd and ring.path.closed and ring.path.compound()
    for i in range(8):
        assert ring.path._knots[i].outgoing == BezierKind.CUBIC
        assert ring.path._knots[i].loop == book.curves[1]._knots[i].loop
    var seam = ring.path._knots[4]
    assert abs(seam.in_x-40) < 1e-10 and abs(seam.in_y-20) < 1e-10
    assert abs(seam.out_x-20) < 1e-10 and abs(seam.out_y-40) < 1e-10
    assert abs(ring.path._knots[7].out_y-20) < 1e-10

    var folded = import_svg_path("M0 0L90 0L90 0L180 0L120 0")
    book.append_curve(folded^,0x445599FF,2,0)
    var cusp = AnchorSet(book.curves[2],2)
    cusp.select(True)
    _ = shape_points(cusp,book,2,PointShape.AUTO)
    for i in range(1,4):
        var q = cusp.path._knots[i]
        assert q.in_x == q.x and q.out_x == q.x and q.valid()

    # Retracting both ends would erase the filled area. Reject the whole edit.
    var lens = import_svg_path("M0 0C30 40 60 40 90 0Z",filled=True)
    book.append_curve(lens^,0x445599FF,2,0,filled=True)
    var area = AnchorSet(book.curves[3],0)
    area.select(True)
    var rejected = False
    try:
        _ = shape_points(area,book,3,PointShape.AUTO)
    except:
        rejected = True
    assert rejected and area.path._knots == book.curves[3]._knots
    assert area.changed == 0 and area.count == 2
    print("Automatic point handles passed")
