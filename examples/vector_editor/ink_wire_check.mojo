"""Exact pressure journal bytes, mixed replay, malformed tails and storage cost."""
from std.memory import bitcast
from std.sys import argv
from std.time import perf_counter_ns
import ink_wire as wire
import recovery as log
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float
from moxi_vector.archive import encode_mark, decode_mark
from moxi_vector.studio import Mark, Studio, LayerStyle
from moxi_vector.ink import InkVertex
from moxi_vector.drawing_svg import DRAWING_SVG_MAX_MARK_POINTS

comptime PAINT = UInt32(0xe4057b6f)


def encode(mark: Mark) raises -> List[UInt8]:
    var flags = wire.measure(mark.points,mark.filled)
    var data = List[UInt8](capacity=wire.size(len(mark.points),flags))
    wire._append(data,mark.points,mark.layer,mark.color,flags)
    return data^


def compare(a: Mark, b: Mark):
    assert a.color == b.color and a.filled == b.filled and a.layer == b.layer
    assert len(a.points) == len(b.points)
    for i in range(len(a.points)):
        ref p = a.points[i]
        ref q = b.points[i]
        assert wire._bits(p.x) == wire._bits(q.x)
        assert wire._bits(p.y) == wire._bits(q.y)
        assert wire._bits(p.width) == wire._bits(q.width)


def layouts() raises:
    var minus = bitcast[DType.float64](UInt64(1)<<63)
    for mask in range(32):
        var flags = UInt8(mask)
        var x: Float64 = 42 if flags & wire.X32 else 42.00000001
        var y: Float64 = 56 if flags & wire.Y32 else 56.00000001
        var w: Float64 = 4 if flags & wire.WIDTH32 else 4.00000001
        var last = w if flags & wire.FLAT else w+2
        var points: List[InkVertex] = [InkVertex(minus,3,w),InkVertex(6,minus,w),InkVertex(x,y,last)]
        var mark = Mark(points^,PAINT,63,Bool(flags & wire.FILLED))
        var data = encode(mark)
        assert data[2] == flags and len(data) == wire.size(3,flags)
        compare(mark,wire.decode(data))
    var tiny = bitcast[DType.float64](UInt64(1))
    var edge: List[InkVertex] = [InkVertex(tiny,-1e12,minus),InkVertex(1e-40,1e12,0)]
    var signed = Mark(edge^,PAINT)
    var data = encode(signed)
    assert not (data[2] & (wire.FLAT | wire.X32))
    compare(signed,wire.decode(data))


def reject(mut journal: log.Recovery, mut studio: Studio, var bad: List[UInt8]) raises:
    var rev = studio.revision
    var cursor = studio.cursor
    var count = len(studio.marks)
    var layer = studio.current_layer
    var redo = studio.can_redo()
    var refused = False
    try:
        journal.apply(studio,bad^)
    except:
        refused = True
    assert refused and rev == studio.revision and cursor == studio.cursor
    assert count == len(studio.marks) and studio.current_layer == layer and redo == studio.can_redo()


def replay() raises:
    var journal = log.Recovery()
    journal.has_header = True
    var doc = Studio()
    assert doc.change_layer(1,LayerStyle(True,False,100))
    assert doc.change_layer(2,LayerStyle(True,True,100))
    var seed: List[InkVertex] = [InkVertex(15,10,1),InkVertex(25,20,2)]
    var old = Mark(seed^,PAINT)
    journal.apply(doc,encode_mark(old))
    var stroke: List[InkVertex] = [InkVertex(0,4,3),InkVertex(6,15,3)]
    var mark = Mark(stroke^,PAINT,1)
    var data = encode(mark)
    assert len(data) == 31 and data[0] == 81 and data[2] == 30
    journal.apply(doc,data.copy())
    assert doc.current_layer == 1
    compare(mark,doc.marks[1])
    var edit: List[UInt8] = [log.POINT_RECORD]
    _put(edit,1,4)
    _put(edit,0,4)
    _put_float(edit,3.25)
    _put_float(edit,16)
    _put_float(edit,4)
    journal.apply(doc,edit^)
    assert doc.marks[1].points[0].x == 3.25
    journal.apply(doc,[log.UNDO_RECORD])
    compare(mark,doc.marks[1])
    journal.apply(doc,[log.UNDO_RECORD])
    assert len(doc.marks) == 1
    doc.current_layer = 0
    for n in range(len(data)):
        var short = data.copy()
        while len(short) > n:
            _ = short.pop()
        reject(journal,doc,short^)
    var extra = data.copy()
    extra.append(1)
    reject(journal,doc,extra^)
    for value in [2,3,64]:
        var bad = data.copy()
        bad[1] = UInt8(value)
        reject(journal,doc,bad^)
    for value in [31,62,94,158]:
        var bad = data.copy()
        bad[2] = UInt8(value)
        reject(journal,doc,bad^)
    for value in [0,1,3,255]:
        var bad = data.copy()
        bad[7] = UInt8(value)
        reject(journal,doc,bad^)
    for pair in [(11,0x7f800000),(15,0x7fc00000),(19,0xbf800000),(23,1),(27,0x7f000000)]:
        var bad = data.copy()
        for i in range(4):
            bad[pair[0]+i] = UInt8((pair[1]>>(8*i)) & 255)
        reject(journal,doc,bad^)
    var outline: List[InkVertex] = [InkVertex(0,0,2),InkVertex(1,0,2),InkVertex(2,0,2)]
    var flat = encode(Mark(outline^,PAINT,1))
    flat[2] |= wire.FILLED
    reject(journal,doc,flat^)
    var too_many = data.copy()
    for i in range(4):
        too_many[7+i] = UInt8(((DRAWING_SVG_MAX_MARK_POINTS+1)>>(8*i)) & 255)
    reject(journal,doc,too_many^)
    var full: List[InkVertex] = [InkVertex(1.1,2.2,3.3)]
    var infinity = encode(Mark(full^,PAINT,1))
    for i in range(8):
        infinity[wire.HEADER+i] = UInt8((UInt64(0x7ff0000000000000)>>UInt64(8*i)) & 255)
    reject(journal,doc,infinity^)
    journal.apply(doc,[log.REDO_RECORD])
    compare(mark,doc.marks[1])
    journal.apply(doc,[log.REDO_RECORD])
    assert doc.marks[1].points[0].width == 4
    var legacy = encode_mark(old)
    legacy.append(log.LAYER_MARK)
    legacy.append(1)
    journal.apply(doc,legacy^)
    assert doc.current_layer == 1 and doc.marks[2].layer == 1
    compare(old,doc.marks[0])


def bench(n: Int, flat: Bool, wide: Bool, loops: Int, filled: Bool = False) raises:
    var points = List[InkVertex](capacity=n)
    for i in range(n):
        var v = Float64(i%1024)
        var width = Float64(6) if flat else 1+v/1024
        var shift = Float64(0.00000001) if wide else Float64(0)
        points.append(InkVertex(shift+v,shift+(v*v if filled else v*2),width+shift))
    var source = Mark(points^,PAINT,0,filled)
    var legacy = encode_mark(source)
    var packed = encode(source)
    assert len(packed) < len(legacy)
    compare(source,wire.decode(packed))
    var check = 0
    var start = perf_counter_ns()
    for _ in range(loops):
        var a = encode_mark(source)
        check += len(a)
    var a_ns = perf_counter_ns()-start
    start = perf_counter_ns()
    for _ in range(loops):
        var b = encode(source)
        check += len(b)
    var b_ns = perf_counter_ns()-start
    start = perf_counter_ns()
    for _ in range(loops):
        var c = decode_mark(legacy)
        check += len(c.points)
    var c_ns = perf_counter_ns()-start
    start = perf_counter_ns()
    for _ in range(loops):
        var d = wire.decode(packed)
        check += len(d.points)
    var d_ns = perf_counter_ns()-start
    assert check == loops*(len(legacy)+len(packed)+2*n)
    print("samples / repeats / flags",n,loops,packed[2],"legacy / packed bytes",len(legacy),len(packed),
          "encode ns",a_ns//loops,b_ns//loops,"decode ns",c_ns//loops,d_ns//loops)


def main() raises:
    layouts()
    replay()
    var full = len(argv()) > 1 and argv()[1] == "--million"
    bench(1,True,False,1000)
    bench(2,True,False,1000000 if full else 1000)
    bench(32,False,False,1000)
    bench(32,False,True,1000)
    bench(32,True,False,10000,True)
    bench(DRAWING_SVG_MAX_MARK_POINTS,False,False,5 if full else 1)
    print("All pressure layouts, exact bits, legacy and compact replay, point history and malformed records passed")
