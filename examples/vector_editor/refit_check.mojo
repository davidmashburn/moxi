"""Smart node removal, bounded shape change and exact cold recovery."""
from moxi_vector.bezier import BezierPath, BezierKind
from moxi_vector.studio import Studio
from moxi_vector.refit import smart_delete
import path_wire


def reject(path: BezierPath, index: Int, tolerance: Float64 = 0.5) raises:
    var refused = False
    try:
        _ = smart_delete(path,index,tolerance)
    except:
        refused = True
    assert refused


def split_join(t: Float64, still: Bool, shift: Float64) raises:
    var path = BezierPath()
    path.append_line(shift,0)
    path.append_cubic(shift if still else shift+70,0.0 if still else 230.0,shift+130,-160,shift+180,45)
    var original = path.segment(0)
    _ = path.split(0,t)
    var before = path._knots.copy()
    var res = smart_delete(path,1,0.0001)
    var data = path_wire.encode(0,res)
    var art = Studio()
    art.append_curve(path^,0xFF6622FF,2,0)
    assert art.patch_path(0,res)
    var after = art.curves[0]._knots.copy()
    assert len(after) == 2
    for i in range(101):
        var u = Float64(i)/100
        var p = original.at(u)
        var q = art.curves[0]._segment(0).at(u)
        assert abs(q.x-p.x) < 0.0001 and abs(q.y-p.y) < 0.0001
    art.undo()
    assert art.curves[0]._knots == before
    art.redo()
    assert art.curves[0]._knots == after
    art.undo()
    path_wire.decode(art,data)
    assert art.curves[0]._knots == after
    art.undo()
    _ = data.pop()
    var bad = False
    try:
        path_wire.decode(art,data)
    except:
        bad = True
    assert bad and art.curves[0]._knots == before and art.can_redo()


def main() raises:
    for t in [0.01,0.1,0.27,0.5,0.93,0.999]:
        split_join(t,False,0)
        split_join(t,True,0)
        split_join(t,False,1e7)
    var cusp = BezierPath()
    cusp.append_line(0,0)
    cusp.append_cubic(1000,0,0,1000,-3000,-5000)
    _ = cusp.split(0,0.25)
    var merged = smart_delete(cusp,1,0.0001)
    assert abs(merged.b.out_x-1000)<1e-6 and abs(merged.b.in_y-1000)<1e-6
    # x = (4t-1)^3. Both first and second derivatives vanish at the join.
    var flat = BezierPath()
    flat.append_line(-1,0)
    flat.append_cubic(3,0,-9,0,27,0)
    _ = flat.split(0,0.25)
    var recovered = smart_delete(flat,1,1e-6)
    assert abs(recovered.b.out_x-3)<1e-6 and abs(recovered.b.in_x+9)<1e-6
    var loop = BezierPath()
    loop.append_line(100,0)
    loop.append_line(200,0)
    loop.append_line(200,100)
    loop.append_line(0,0)
    loop.set_closed(True)
    reject(loop,1)
    var before = loop._knots.copy()
    var res = smart_delete(loop,0,0.5)
    var art = Studio()
    art.append_curve(loop^,0xFF6622FF,2,0,filled=True)
    assert art.patch_path(0,res)
    assert art.curves[0].count() == 3 and art.curves[0].closed
    art.undo()
    assert art.curves[0]._knots == before
    var line = BezierPath()
    line.append_line(0,0)
    line.append_line(50,0.25)
    line.append_line(100,0)
    reject(line,0)
    reject(line,2)
    reject(line,1,0.1)
    reject(line,1,0)
    assert smart_delete(line,1,0.5).b.outgoing == BezierKind.LINE
    line.append_line(100,0)
    reject(line,2)
    print("Passed 18 cubic refits, seam, sharp corner, zoom, malformed record, exact history")
