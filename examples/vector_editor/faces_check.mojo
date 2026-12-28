"""A region sweep must publish a single outline or leave both sources intact."""
from moxi_vector.faces import Faces
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath
from moxi_vector.studio import Studio
from boolean_check import rect, contains, fixture, refused_record
from recovery import Recovery
import builder_wire


def p(x: Float64, y: Float64) -> InkVertex:
    return InkVertex(x,y,0)


def tap(graph: Faces, x: Float64, y: Float64) -> UInt64:
    return graph.sweep(0,p(x,y),p(x,y),False)


def cross(reverse: Bool) raises:
    var graph = Faces(rect(2,0,2,6,reverse),rect(0,2,6,2,not reverse),0,0)
    assert len(graph.loops) == 5
    var a = tap(graph,1,3)
    var b = tap(graph,3,3)
    var c = tap(graph,5,3)
    assert a and b and c and not (a & b or b & c or a & c)
    assert not tap(graph,2,3) and not tap(graph,4,4)
    assert not graph.sweep(0,p(2,2),p(2,4),False)
    assert graph.sweep(0,p(2,2),p(4,4),False) == b
    assert graph.sweep(0,p(-2,3),p(8,3),False) == a|b|c
    assert graph.sweep(a|b|c,p(5,3),p(5,3),True) == a|b
    var separate = graph.merge(a|c)
    assert separate.compound() and separate.count() == 8
    for i in range(1,32):
        var mask = UInt64(i)
        if not (mask & b) and (mask & (mask-1)) and mask != a|c:
            # Adjacent arms touch at just a point. Opposite arms are disjoint.
            if mask != tap(graph,3,1)|tap(graph,3,5):
                var refused = False
                try:
                    _ = graph.merge(mask)
                except:
                    refused = True
                assert refused
                continue
        var path = graph.merge(mask)
        for x in range(6):
            for y in range(6):
                var hit = tap(graph,Float64(x)+0.5,Float64(y)+0.5)
                assert contains(path,Float64(x)+0.5,Float64(y)+0.5) == ((mask & hit) != 0)


def history(duplicate: Bool) raises:
    var book = fixture()
    var faces = book.regions(1,0,1)
    var path = faces.merge(tap(faces,2,2))
    assert path.count() == 4 and contains(path,2,2)
    var data = builder_wire.encode(1,0,path,duplicate)
    var before = book.curves[1]._knots.copy()
    var slot = book.build_shape(1,0,path^,duplicate)
    assert slot == (2 if duplicate else 1)
    assert book.visible_count() == (3 if duplicate else 1)
    var d = book.offset(slot)
    assert contains(book.curves[slot],57-d.x,36-d.y)
    assert not contains(book.curves[slot],62-d.x,36-d.y)
    var expected = book.curves[slot]._knots.copy()
    book.undo()
    assert book.visible_count() == 2 and before == book.curves[1]._knots
    book.redo()
    assert expected == book.curves[slot]._knots
    var copy = fixture()
    var journal = Recovery()
    journal.has_header = True
    journal.apply(copy,data.copy())
    assert expected == copy.curves[slot]._knots and copy.visible_count() == book.visible_count()
    copy.undo()
    var bad = data.copy()
    bad[1] = 2
    refused_record(copy,bad^)
    data.append(0)
    refused_record(copy,data^)


def comb(n: Int, shorten: Bool = False) raises -> BezierPath:
    var result = BezierPath()
    result.append_line(0,0)
    result.append_line(Float64(2*n),0)
    for i in range(n,0,-1):
        var x = Float64(2*i)
        result.append_line(x,1)
        result.append_line(x-1,1)
        var y: Float64 = 4.0 if shorten and i == 1 else 6.0
        result.append_line(x-1,y)
        result.append_line(x-2,y)
    result.set_closed(True)
    return result^


def limits() raises:
    var strip = rect(-1,3,46,1)
    var graph = Faces(comb(21,True),strip,0,0)
    assert len(graph.loops) == 64
    var failed = False
    try:
        _ = Faces(comb(21),strip,0,0)
    except:
        failed = True
    assert failed
    # Force the input node limit independently of the number of regions.
    for n in range(250,252):
        var path = BezierPath()
        for i in range(n):
            path.append_line(Float64(i),0)
        path.append_line(Float64(n-1),5)
        path.append_line(0,5)
        path.set_closed(True)
        failed = False
        try:
            var graph2 = Faces(path,strip,0,0)
            assert len(graph2.loops) == 3
        except:
            failed = True
        assert failed == (n == 251)


def main() raises:
    limits()
    cross(True)
    cross(False)
    history(True)
    history(False)
    var adjacent = Faces(rect(0,0,2,2),rect(2,0,2,2),0,0)
    assert len(adjacent.loops) == 2 and adjacent.merge(3).count() == 4
    var identical = Faces(rect(0,0,2,2),rect(0,0,2,2,True),0,0)
    assert len(identical.loops) == 1 and identical.merge(1).count() == 4
    for dx in range(0,10,9):
        var failed = False
        try:
            _ = Faces(rect(0,0,5,5),rect(1,1,2,2),Float64(dx),0)
        except:
            failed = True
        assert failed
    print("Region sweeps, masks, seams, winding, recovery and refusal passed")
