"""Studio and journal checks for affine edits, copies and repeats."""
from std.collections import List
from std.ffi import external_call
from std.math import sin, cos
from std.memory import bitcast
from std.sys import argv, size_of
from std.time import perf_counter_ns
from moxi_vector.symmetry import Mirror
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath, BezierKnot, BezierKind, encode_bezier
from moxi_vector.studio import Studio, Mark, LayerStyle, Translation, Placement
from moxi_vector.svg_stream import SvgByteSink, SvgStream, SvgMarkCursor
from moxi_vector.bezier import BezierSvgCursor
from moxi_vector.affine import Affine, WidthPolicy, Axes, Pivot
from transform import TransformLimits, measure_selection, selection_bounds, selection_transform, stage_transform, encode_transform, apply_transform
import transform_wire
from recovery import Recovery
from moxi_vector.studio import GEOMETRY_HISTORY_BYTES, MAX_DOCUMENT_KNOTS
import replica


def ticks() -> Int:
    return external_call["clock",Int]()


def close(a: Float64, b: Float64, eps: Float64 = 1e-9):
    assert abs(a-b)<=eps*(1+max(abs(a),abs(b)))


def mix(mut hash: UInt64, value: Float64):
    hash = (hash^bitcast[DType.uint64](value))*1099511628211


def digest(source: Studio, count: Int) -> UInt64:
    var hash = UInt64(14695981039346656037)
    for i in range(count):
        ref mark = source.marks[i]
        hash = (hash^UInt64(mark.color))*1099511628211
        hash = (hash^UInt64(mark.filled))*1099511628211
        var offset = source.offset(i)
        mix(hash,offset.x)
        mix(hash,offset.y)
        for p in mark.points:
            mix(hash,p.x)
            mix(hash,p.y)
            mix(hash,p.width)
        if mark.curve>=0:
            var row = Int(mark.curve)
            mix(hash,source.curve_info[row].width)
            hash = (hash^UInt64(source.curves[row].closed))*1099511628211
            for k in source.curves[row]._knots:
                mix(hash,k.x)
                mix(hash,k.y)
                mix(hash,k.in_x)
                mix(hash,k.in_y)
                mix(hash,k.out_x)
                mix(hash,k.out_y)
                hash = (hash^UInt64(k.outgoing.value))*1099511628211
    return hash


def fixture() raises -> Studio:
    var book = Studio()
    assert book.change_layer(1,LayerStyle(True,False,63))
    var pressure: List[InkVertex] = [InkVertex(15,35,2),InkVertex(45,40,9),
                                    InkVertex(44,40,15),InkVertex(18,70,4)]
    book.append_mark(Mark(pressure^,0xEF7F2299,1))
    var polygon: List[InkVertex] = [InkVertex(75,30,0),InkVertex(110,30,0),
                                   InkVertex(90,45,0),InkVertex(110,70,0),InkVertex(75,70,0)]
    book.append_mark(Mark(polygon^,0x3172F180,1,True))
    var pen = BezierPath()
    pen.append_line(30,100)
    pen.append_cubic(60,60,90,145,120,90)
    book.append_curve(pen^,0x8844DDC0,3,1)
    var filled = BezierPath()
    filled.append_line(135,35)
    filled.append_cubic(155,5,185,15,180,55)
    filled.append_line(145,75)
    filled.set_closed(True)
    book.append_curve(filled^,0x224466FF,2,1,filled=True)
    var dot: List[InkVertex] = [InkVertex(160,110,11)]
    book.append_mark(Mark(dot^,0xFF004488,1))
    var all: List[Int] = [0,1,2,3,4]
    assert book.move_marks(all,13,-4)
    return book^


def verify_copy(source: Studio, stage: Studio, slots: List[Int], base: Affine,
                pivots: List[Pivot] = List[Pivot]()) raises:
    assert len(stage.marks) == len(slots)
    for i in range(len(slots)):
        var slot = slots[i]
        var t = base.around(pivots[i]) if len(pivots) else base
        ref a = source.marks[slot]
        ref b = stage.marks[i]
        assert a.color == b.color and a.filled == b.filled
        assert b.layer == 0 and b.placement == -1 and not b.hidden
        var offset = source.offset(slot)
        if a.curve>=0:
            var ar = Int(a.curve)
            var br = Int(b.curve)
            ref ap = source.curves[ar]
            ref bp = stage.curves[br]
            assert ap.closed == bp.closed and ap.count() == bp.count()
            assert len(b.points) == 0
            close(stage.curve_info[br].width,t.width(source.curve_info[ar].width))
            for segment in range(ap.segment_count()):
                var sa = ap.segment(segment)
                var sb = bp.segment(segment)
                assert sa.kind == sb.kind
                for sample in range(17):
                    var u = Float64(sample)/16
                    var pa = sa.at(u)
                    var pb = sb.at(u)
                    var expected = t.point(pa.x+offset.x,pa.y+offset.y)
                    close(expected.x,pb.x)
                    close(expected.y,pb.y)
            for j in range(ap.count()):
                var ka = ap.knot(j)
                var kb = bp.knot(j)
                assert ka.outgoing == kb.outgoing
                var p = t.point(ka.x+offset.x,ka.y+offset.y)
                close(p.x,kb.x)
                close(p.y,kb.y)
                p = t.point(ka.in_x+offset.x,ka.in_y+offset.y)
                close(p.x,kb.in_x)
                close(p.y,kb.in_y)
                p = t.point(ka.out_x+offset.x,ka.out_y+offset.y)
                close(p.x,kb.out_x)
                close(p.y,kb.out_y)
        else:
            assert len(a.points) == len(b.points) and b.curve == -1
            for j in range(len(a.points)):
                var pa = a.points[j]
                var pb = b.points[j]
                var expected = t.point(pa.x+offset.x,pa.y+offset.y)
                close(expected.x,pb.x)
                close(expected.y,pb.y)
                assert pb.width == t.width(pa.width)
                var inverse = t.inverse(pb.x,pb.y)
                close(inverse.x,pa.x+offset.x)
                close(inverse.y,pa.y+offset.y)


def contracts() raises:
    var all: List[Int] = [0,1,2,3,4]
    for policy in range(2):
        for mode in range(6):
            var source = fixture()
            var before = digest(source,5)
            var angle = Float64(37)
            var scale = Float64(1.4)
            if mode<4:
                angle = Float64(90*(mode+1))
                scale = 1.25
            elif mode == 4:
                angle = -90
                scale = 0.5
            var t = selection_transform(source,all,angle,scale,WidthPolicy(policy))
            var stage = stage_transform(source,all,t)
            verify_copy(source,stage,all,t)
            var frame = encode_transform(stage,source.current_layer)
            var cursor = source.cursor
            source.append_group(stage^,source.current_layer)
            var copied = digest(source,10)
            assert source.cursor == cursor+1 and digest(source,5) == before
            assert source.layers[1].style.opacity == 63
            source.undo()
            assert source.cursor == cursor and len(source.marks) == 5
            assert digest(source,5) == before and source.can_redo()
            source.redo()
            assert digest(source,10) == copied
            source.undo()
            replica.decode(source,frame)
            assert digest(source,10) == copied and not source.can_redo()
            # Copied author geometry is ordinary editable Studio storage.
            var p = source.marks[5].points[1]
            p.x += 3
            assert source.edit_point(5,1,p)
            source.undo()
            assert digest(source,10) == copied
            source.redo()
            assert source.marks[5].points[1].x == p.x
            source.undo()
            var corner = source.marks[6].points[0]
            assert corner.width == 0
            corner.x += 1
            assert source.edit_point(6,0,corner)
            source.undo()
            assert digest(source,10) == copied
            corner.width = -1
            assert not source.edit_point(6,0,corner)
            p.width = 0
            assert not source.edit_point(5,1,p)
            var k = source.curves[2].knot(1)
            k.out_x += 2
            k.in_y -= 1
            assert source.edit_knot(7,1,k)
            source.undo()
            assert digest(source,10) == copied
            source.redo()
            assert source.curves[2].knot(1) == k
            source.undo()
            var fill_knot = source.curves[3].knot(1)
            fill_knot.in_y -= 1
            assert source.edit_knot(8,1,fill_knot)
            source.undo()
            assert digest(source,10) == copied
            var copies: List[Int] = [5,6,7,8,9]
            assert source.move_marks(copies,7,3)
            source.undo()
            assert digest(source,10) == copied
    var quarter = Affine(90,1,0,0)
    var p = quarter.point(13,17)
    assert p.x == -17 and p.y == 13
    p = Affine(-90,2,0,0).point(13,17)
    assert p.x == 34 and p.y == -26
    assert Affine(360).identity() and Affine(-720).identity()
    var centered = Studio()
    var dots: List[InkVertex] = [InkVertex(0,0,2),InkVertex(20,10,6)]
    centered.append_mark(Mark(dots^,0x112233FF))
    var one: List[Int] = [0]
    assert centered.move_marks(one,10,-4)
    var around = selection_transform(centered,one,90)
    close(around.pivot_x,21)
    close(around.pivot_y,2)
    var rotated = stage_transform(centered,one,around)
    close(rotated.marks[0].points[0].x,27)
    close(rotated.marks[0].points[0].y,-9)
    print("CONTRACTS mixed pressure/fills/Pen/dots/placement/style/group-undo/replay/node-edit PASS")


def reject_stage(mut source: Studio, slots: List[Int], t: Affine,
                 limits: TransformLimits = TransformLimits()) raises:
    var revision = source.revision
    var count = len(source.marks)
    var cursor = source.cursor
    var redo = source.can_redo()
    var before = digest(source,count)
    var caught = False
    try:
        var stage = stage_transform(source,slots,t,limits)
    except:
        caught = True
    assert caught and source.revision == revision and len(source.marks) == count
    assert source.cursor == cursor and source.can_redo() == redo
    assert digest(source,count) == before


def safety() raises:
    var source = fixture()
    var all: List[Int] = [0,1,2,3,4]
    var t = Affine(45)
    source.undo()  # Keep existing redo while testing rejected actions.
    var cancel_revision = source.revision
    var cancel_digest = digest(source,5)
    var cancelled = stage_transform(source,all,t)
    var cancelled_frame = encode_transform(cancelled,source.current_layer)
    assert len(cancelled_frame)>0 and source.revision == cancel_revision
    assert source.can_redo() and digest(source,5) == cancel_digest
    reject_stage(source,all,Affine(0))
    reject_stage(source,all,Affine(360))
    var invalid: List[Int] = [0,0]
    reject_stage(source,invalid,t)
    invalid = [2,1]
    reject_stage(source,invalid,t)
    invalid = [-1]
    reject_stage(source,invalid,t)
    invalid = [5]
    reject_stage(source,invalid,t)
    invalid = []
    reject_stage(source,invalid,t)
    reject_stage(source,all,t,TransformLimits(max_marks=4))
    reject_stage(source,all,t,TransformLimits(max_geometry=5))
    reject_stage(source,all,t,TransformLimits(max_bytes=64))
    reject_stage(source,all,t,TransformLimits(max_marks=5000))
    source.active = True
    reject_stage(source,all,t)
    source.active = False
    source.marks[0].hidden = True
    reject_stage(source,all,t)
    source.marks[0].hidden = False
    source.layers[1].style.locked = True
    reject_stage(source,all,t)
    source.layers[1].style.locked = False
    source.layers[1].style.visible = False
    reject_stage(source,all,t)
    source.layers[1].style.visible = True
    source.current_layer = 0
    reject_stage(source,all,t)
    source.current_layer = 1
    var nan = Float64(0)/Float64(0)
    var old = source.marks[0].points[0]
    source.marks[0].points[0].x = nan
    reject_stage(source,all,t)
    source.marks[0].points[0] = old
    source.marks[0].points[0].width = nan
    reject_stage(source,all,t)
    source.marks[0].points[0] = old
    reject_stage(source,all,Affine(1,1e6)) # Width exceeds width limit.
    t.scale = nan
    reject_stage(source,all,t)
    for i in range(7):
        var caught = False
        try:
            var s = Affine(nan if i == 0 else 10,
                Float64(0) if i == 1 else (Float64(-1) if i == 2 else (Float64(1e7) if i == 3 else Float64(1))),
                nan if i == 4 else 0,Float64(1e13) if i == 5 else Float64(0),
                WidthPolicy(7) if i == 6 else WidthPolicy.SCALE)
        except:
            caught = True
        assert caught
    # Inverse transform cannot repair invalid/collapsed author geometry.
    var flat = Studio()
    var vertices: List[InkVertex] = [InkVertex(0,0,0),InkVertex(1,0,0),InkVertex(2,0,0)]
    flat.append_mark(Mark(vertices^,0xFFFFFFFF,0,True))
    var one: List[Int] = [0]
    reject_stage(flat,one,Affine(90))
    # Tiny ordinary geometry remains editable; translated huge coordinates
    # that lose a fill's area are rejected, never silently flattened.
    var tiny = Studio()
    var tiny_points: List[InkVertex] = [InkVertex(0,0,.001),InkVertex(.002,0,.002)]
    tiny.append_mark(Mark(tiny_points^,0x11335577))
    var frame = apply_transform(tiny,one,Affine(37,.001))
    assert len(tiny.marks) == 2 and len(frame)>0
    tiny.undo()
    assert len(tiny.marks) == 1
    var huge = Studio()
    var huge_points: List[InkVertex] = [InkVertex(1e12-1,0,1),InkVertex(1e12,1,2)]
    huge.append_mark(Mark(huge_points^,0x123456FF))
    reject_stage(huge,one,Affine(0,2,0,0))
    var zero_fill = Studio()
    var zero_points: List[InkVertex] = [InkVertex(0,0,0),InkVertex(10,0,0),InkVertex(0,10,0)]
    zero_fill.append_mark(Mark(zero_points^,0x223344FF,0,True))
    var zero_copy = stage_transform(zero_fill,one,Affine(90))
    assert zero_copy.marks[0].filled and zero_copy.marks[0].points[0].width == 0
    print("SAFETY no-op/selection/caps/hidden/locked/layer/active/nonfinite/overflow/degenerate PASS")


def wire_safety() raises:
    var source = fixture()
    var all: List[Int] = [0,1,2,3,4]
    var stage = stage_transform(source,all,Affine(90))
    var frame = encode_transform(stage,1)
    var before = digest(source,5)
    var revision = source.revision
    for length in range(len(frame)):
        var cut = List[UInt8](capacity=length)
        for i in range(length):
            cut.append(frame[i])
        var caught = False
        try:
            replica.decode(source,cut)
        except:
            caught = True
        assert caught and source.revision == revision
        assert len(source.marks) == 5 and digest(source,5) == before
    var bad = frame.copy()
    bad.append(0)
    var caught = False
    try:
        replica.decode(source,bad)
    except:
        caught = True
    assert caught and source.revision == revision
    print("WIRE all truncations/trailing-data atomic PASS bytes",len(frame))


def geometry_payload(stage: Studio) -> Int:
    var total = 0
    for i in range(len(stage.marks)):
        total += stage.marks[i].points.capacity()*size_of[InkVertex]()
    for i in range(len(stage.curves)):
        total += stage.curves[i]._knots.capacity()*size_of[BezierKnot]()
    return total


def measure(source: Studio, slots: List[Int], label: String) raises:
    var t = selection_transform(source,slots,37,1.25)
    var begin = ticks()
    var stage = stage_transform(source,slots,t)
    var stage_us = ticks()-begin
    begin = ticks()
    var frame = encode_transform(stage,source.current_layer)
    var encode_us = ticks()-begin
    var bytes = geometry_payload(stage)
    begin = ticks()
    var baseline = replica.stage_copies(source,slots,replica.Repeat.MIRROR_X,4000,4000,16)
    var baseline_us = ticks()-begin
    print("BENCH",label,"marks",len(slots),"stage_us",stage_us,"encode_us",encode_us,
          "mirror_us",baseline_us,"author_B",bytes,"wire_B",len(frame),
          "curve_samples",stage.curve_samples_used)


def measure_apply(mut book: Studio, slots: List[Int], matrix: Affine,
                  before: UInt64, each: Bool, trial: Int) raises:
    # Start after opening the panel. Measure the edit without UI refresh or I/O.
    var start = perf_counter_ns()
    var pivots = List[Pivot](capacity=len(slots) if each else 0)
    if each:
        for slot in slots:
            pivots.append(Pivot.center(book.bounds(slot)))
    var stage = stage_transform(book,slots,matrix,TransformLimits.apply(),replacing=True,pivots=pivots)
    var frame = transform_wire.encode(slots,book.current_layer,matrix,pivots)
    book.replace_geometry(slots,stage^,book.current_layer)
    var elapsed = Int(perf_counter_ns()-start)
    assert len(frame) == (48+20*len(slots) if each else 39+4*len(slots))
    var after = digest(book,len(slots))
    assert after != before
    var history = book.geometry_bytes
    book.undo()
    assert digest(book,len(slots)) == before
    book.redo()
    assert digest(book,len(slots)) == after and book.geometry_bytes == history
    book.undo()
    assert digest(book,len(slots)) == before
    start = perf_counter_ns()
    transform_wire.decode(book,frame)
    var replay = Int(perf_counter_ns()-start)
    assert digest(book,len(slots)) == after and book.geometry_bytes == history
    book.undo()
    assert digest(book,len(slots)) == before
    if trial > 0:
        print("BATCH",trial,"marks",len(slots),"each",Int(each),"edit_ns",elapsed,"replay_ns",replay,
              "pivot_B",pivots.capacity()*size_of[Pivot](),"wire_B",len(frame),"history_B",history)


def large_edits(samples: Int) raises:
    # Fill the point budget with the most possible small marks. Exercise
    # both the directory of full MarkTable pages and the flat undo buffer.
    var book = Studio()
    var count = replica.COPY_POINTS//samples
    var slots = List[Int](capacity=count+1)
    for i in range(count):
        var points = List[InkVertex](capacity=samples)
        for j in range(samples):
            points.append(InkVertex(Float64(i%256*3+j),Float64(i//256*3+j),1+Float64(j)/2))
        book.append_mark(Mark(points^,0x4070A0CC))
        slots.append(i)
    var bounds = measure_selection(book,slots,TransformLimits.apply(),True)
    assert not bounds.fits_copy
    var matrix = Affine(37,1.25,384,384)
    reject_stage(book,slots,matrix)
    reject_stage(book,slots,matrix,TransformLimits.apply())
    var before = digest(book,count)
    var trials = 10 if len(argv()) > 1 and argv()[1] == "--bench" else 2
    for i in range(trials):
        measure_apply(book,slots,matrix,before,i%2==0,i)
        measure_apply(book,slots,matrix,before,i%2!=0,i)
    # An extra point must not become a valid edit just because the mark
    # count still fits. Refusal must leave all the geometry untouched.
    var points: List[InkVertex] = [InkVertex(0,0,1)]
    book.append_mark(Mark(points^,0x4070A0CC))
    slots.append(count)
    var version = book.revision
    var failed = False
    try:
        _ = stage_transform(book,slots,matrix,TransformLimits.apply(),replacing=True)
    except:
        failed = True
    assert failed and book.revision == version and digest(book,count) == before
    if samples == 1:
        failed = False
        try:
            _ = transform_wire.encode(slots,0,matrix)
        except:
            failed = True
        assert failed
    else:
        var frame = transform_wire.encode(slots,0,matrix)
        failed = False
        try:
            transform_wire.decode(book,frame)
        except:
            failed = True
        assert failed and book.revision == version and digest(book,count) == before
    print("LARGE EDITS",count,"marks",samples,"samples per mark, copy rejection and point limit PASS")


def batch_performance() raises:
    var book = Studio()
    var slots = List[Int](capacity=4096)
    for i in range(4096):
        var points = List[InkVertex](capacity=16)
        for j in range(16):
            points.append(InkVertex(Float64(20*(i%64)+j),Float64(20*(i//64)+j%4),1+Float64(j)/8))
        book.append_mark(Mark(points^,0xAABBCC99))
        slots.append(i)
    var matrix = selection_transform(book,slots,37,1.25)
    var before = digest(book,len(slots))
    for i in range(10):
        measure_apply(book,slots,matrix,before,i%2==0,i)
        measure_apply(book,slots,matrix,before,i%2!=0,i)


def performance() raises:
    var dots = Studio()
    var slots = List[Int]()
    for i in range(4096):
        var points: List[InkVertex] = [InkVertex(Float64(i%64)*10,Float64(i//64)*10,2)]
        dots.append_mark(Mark(points^,0xAABBCC99))
        slots.append(i)
    measure(dots,slots,"4096dots")
    var pen = BezierPath()
    for i in range(4096):
        pen.append_line(Float64(i),10*sin(Float64(i)*0.01))
    var paths = Studio()
    paths.append_curve(pen^,0x4433AAFF,2,0)
    var one: List[Int] = [0]
    measure(paths,one,"4096knots")
    var dense = Studio()
    var points = List[InkVertex](capacity=65536)
    for i in range(65536):
        points.append(InkVertex(Float64(i)*.01,sin(Float64(i)*.01),1+Float64(i%11)/10))
    dense.append_mark(Mark(points^,0xFFCC3377))
    measure(dense,one,"65536pressure")
    # Beyond the existing replica cap rejects before output geometry allocation.
    dense.marks[0].points.append(InkVertex(0,0,1))
    reject_stage(dense,one,Affine(90))
    print("PERFORMANCE cap rejection PASS")


struct MemorySink(SvgByteSink):
    var text: String
    def __init__(out self):
        self.text = String()
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        self.text += String(from_utf8_lossy=data)
        return len(data)


def svg(source: Studio) raises -> String:
    var stream = SvgStream[MemorySink](MemorySink())
    stream.begin_page(256,256)
    for layer in range(len(source.layers)):
        if not source.layers[layer].style.visible:
            continue
        stream.begin_layer(layer,source.layers[layer].style.opacity)
        for position in range(len(source.layers[layer].slots)):
            var slot = source.layers[layer].slots[position]
            ref mark = source.marks[slot]
            if mark.hidden:
                continue
            var offset = source.offset(slot)
            if mark.curve>=0:
                var row = Int(mark.curve)
                var cursor = BezierSvgCursor(source.curves[row],mark.color,
                    source.curve_info[row].width,mark.filled,offset.x,offset.y)
                while not cursor.advance(stream,source.curves[row]):
                    pass
            else:
                var cursor = SvgMarkCursor(len(mark.points),mark.color,offset.x,offset.y,filled=mark.filled)
                while not cursor.advance(stream,mark.points):
                    pass
        stream.end_layer()
    stream.finish_page()
    return stream.sink.text.copy()


def save(var path: String, value: String) raises:
    var fd = external_call["creat",Int32](path.as_c_string_span().ptr(),UInt32(384))
    if fd<0:
        raise Error("Cannot write own fixture")
    var bytes = value.as_bytes()
    var count = external_call["write",Int](Int(fd),bytes.unsafe_ptr(),len(bytes))
    _ = external_call["close",Int32](fd)
    if count != len(bytes):
        raise Error("Short fixture write")


def export_fixtures() raises:
    var source = fixture()
    var all: List[Int] = [0,1,2,3,4]
    save("source.svg",svg(source))
    var parameters = String()
    for i in range(3):
        var angle = Float64(37) if i == 0 else (Float64(90) if i == 1 else Float64(-123))
        var scale = Float64(1.25) if i == 0 else (Float64(1) if i == 1 else Float64(.5))
        var t = selection_transform(source,all,angle,scale)
        var stage = stage_transform(source,all,t)
        stage.layers[0].style.opacity = source.layers[1].style.opacity
        save(String("copy-",i,".svg"),svg(stage))
        parameters += String(i," ",angle," ",scale," ",t.pivot_x," ",t.pivot_y,"\n")
    save("parameters.txt",parameters)
    print("EXPORT 3 independent SVG oracle pairs")


def refuse_edit(mut book: Studio, data: List[UInt8]) raises:
    var version = book.revision
    var before = digest(book,5)
    var failed = False
    try:
        transform_wire.decode(book,data)
    except:
        failed = True
    assert failed and version == book.revision and digest(book,5) == before and book.can_redo()


def originals() raises:
    var book = fixture()
    var replay = fixture()
    var before = digest(book,5)
    var used = book.curve_samples_used
    var first = book.bounds(0)
    var slots: List[Int] = [0,1,2,3,4]
    var t = Affine(37,1.25,50,-70,WidthPolicy.KEEP)
    var staged = stage_transform(book,slots,t,replacing=True)
    var expected = digest(staged,5)
    var data = transform_wire.encode(slots,1,t)
    assert len(data) == 59
    var cursor = book.cursor
    book.replace_geometry(slots,staged^,1)
    assert book.cursor == cursor+1 and len(book.marks)==5 and book.visible_count()==5
    assert book.curve_knots_used == 5 and expected == digest(book,5)
    assert book.offset(0).x == 0 and book.bounds(0) != first
    assert book.marks[0].points[1].width == 9 and book.curve_info[0].width == 3
    var journal = Recovery()
    journal.has_header = True
    replay.current_layer = 0
    journal.apply(replay,data.copy())
    assert digest(replay,5)==expected
    assert book.move_marks(slots,13,29)
    book.undo()
    book.undo()
    assert book.bounds(0)==first and book.curve_samples_used == used
    assert digest(book,5)==before and book.geometry_bytes==0
    book.redo()
    assert digest(book,5)==expected
    book.undo()
    book.geometry_bytes = GEOMETRY_HISTORY_BYTES
    refuse_edit(book,data)
    book.geometry_bytes = 0
    var bad = data.copy()
    bad[2] = 9
    refuse_edit(book,bad)
    bad = data.copy()
    bad[39+4] = 0
    refuse_edit(book,bad)
    bad = data.copy()
    bad[1] = 0
    refuse_edit(book,bad)
    _ = data.pop()
    refuse_edit(book,data)
    book.curve_knots_used = MAX_DOCUMENT_KNOTS
    var subset: List[Int] = [0,2]
    var rotate = Affine(90,2,0,0)
    var change = transform_wire.encode(subset,1,rotate)
    transform_wire.decode(book,change)
    assert book.curve_info[0].width == 6 and book.marks[0].points[1].width == 18
    assert book.offset(1).x == 13 and book.offset(2).x == 0
    assert book.curve_knots_used == MAX_DOCUMENT_KNOTS and not book.can_redo()
    assert len(book.geometry_edits)==1
    book.undo()
    assert digest(book,5)==before
    print("Passed mixed in-place transform, pivot, width policy, move history, layer focus, damage and capacity")


def stretch() raises:
    for vertical in range(2):
        var axes = Axes(-2,0.5,45,Bool(vertical))
        var t = Affine(0,1,10,20,axes=axes)
        var p = t.point(12,26)
        close(p.x,Float64(6 if vertical else 9))
        close(p.y,Float64(19 if vertical else 23))
        close(t.width(7),7)
        var combined = Affine(37,1.25,10,20,WidthPolicy.KEEP,11,7,axes)
        var q = combined.point(-50,230)
        var undo = combined.inverse(q.x,q.y)
        close(undo.x,-50)
        close(undo.y,230)
        close(combined.width(7),7)
    var book = fixture()
    var old = digest(book,5)
    var slots: List[Int] = [0,1,2,3,4]
    var transform = Affine(0,1,15,33,axes=Axes(-0.25,1,0,False))
    var data = transform_wire.encode(slots,1,transform)
    assert len(data) == 84 and data[0] == transform_wire.STRETCH_RECORD
    var stage = stage_transform(book,slots,transform,replacing=True)
    close(stage.curves[0]._knots[0].out_x,15-0.25*(60+13-15))
    close(stage.curves[0]._knots[1].in_y,141)
    close(stage.curve_info[0].width,1.5)
    close(stage.marks[0].points[1].width,4.5)
    var expected = digest(stage,5)
    var cold = Recovery()
    cold.has_header = True
    cold.apply(book,data.copy())
    assert digest(book,5) == expected
    book.undo()
    assert digest(book,5) == old
    var bad = data.copy()
    bad[63] = 2
    refuse_edit(book,bad)
    bad = data.copy()
    for i in range(39,47):
        bad[i] = 0
    refuse_edit(book,bad)
    bad = data.copy()
    bad[0] = transform_wire.RECORD
    refuse_edit(book,bad)
    _ = data.pop()
    refuse_edit(book,data)
    book.redo()
    assert digest(book,5) == expected
    print("Passed independent axes, reflection, both shears, inverse, weights, controls and replay")


def individual() raises:
    var book = fixture()
    var slots: List[Int] = [0,1,2,3,4]
    var pivots = List[Pivot]()
    for slot in slots:
        pivots.append(Pivot.center(book.bounds(slot)))
    assert pivots[4] == Pivot(173,106)
    # A custom fractional offset must survive even if future bounds change.
    pivots[2] = Pivot(50.125,108.375)
    var old = digest(book,5)
    for i in range(2):
        var axes = Axes(1,1,0,False) if i == 0 else Axes(-2,0.5,15,True)
        var matrix = Affine(90,1.5,-10,-20,WidthPolicy.SCALE,axes=axes)
        var copy = stage_transform(book,slots,matrix,pivots=pivots)
        verify_copy(book,copy,slots,matrix,pivots)
        var change = stage_transform(book,slots,matrix,replacing=True,pivots=pivots)
        var expected = digest(copy,5)
        assert digest(change,5) == expected and digest(book,5) == old
        var dot = copy.marks[4].points[0]
        assert dot.x == 173 and dot.y == 106 and dot.width == 16.5
        if axes.identity():
            var a = copy.curves[0]._knots[0]
            close(a.x,50.125-1.5*(96-108.375))
            close(a.y,108.375+1.5*(43-50.125))
        var data = transform_wire.encode(slots,1,matrix,pivots)
        assert data[0] == transform_wire.EACH_RECORD and len(data) == 48+20*len(slots)
        var journal = Recovery()
        journal.has_header = True
        book.current_layer = 0
        journal.apply(book,data.copy())
        assert digest(book,5) == expected
        book.undo()
        assert digest(book,5) == old
        var bad = data.copy()
        bad[47] = 2
        refuse_edit(book,bad)
        bad = data.copy()
        for j in range(len(data)-8,len(data)):
            bad[j] = 255
        refuse_edit(book,bad)
        bad = data.copy()
        bad[52] = 0
        refuse_edit(book,bad)
        _ = data.pop()
        refuse_edit(book,data)
        book.redo()
        assert digest(book,5) == expected
        book.undo()
        book.current_layer = 1
    var matrix = Affine(30)
    for i in range(2):
        if i == 0:
            pivots[4] = Pivot(1e13,0)
        else:
            _ = pivots.pop()
        var rejected = False
        try:
            _ = stage_transform(book,slots,matrix,pivots=pivots)
        except:
            rejected = True
        assert rejected and digest(book,5) == old
        rejected = False
        try:
            _ = transform_wire.encode(slots,1,matrix,pivots)
        except:
            rejected = True
        assert rejected
    print("Passed individual pivots, mixed objects, independent scale, replay, undo and corruption")


def reflections() raises:
    var x = Float64(320)
    var y = Float64(240)
    for angle in range(-90,91):
        var m = Affine.reflection(x,y,Float64(angle))
        var image = Mirror.Y.image(1,x,y,angle)
        var p = m.point(x+70,y-40)
        close(p.x,x+70*image.a-40*image.c)
        close(p.y,y+70*image.b-40*image.d)
        var q = m.point(p.x,p.y)
        close(q.x,x+70)
        close(q.y,y-40)
        var radians = Float64(angle)*3.141592653589793/180
        var a = x+120*cos(radians)
        var b = y+120*sin(radians)
        var fixed = m.point(a,b)
        close(fixed.x,a)
        close(fixed.y,b)
        var dx = p.x-x
        var dy = p.y-y
        close(dx*dx+dy*dy,6500)
        assert m.width(22) == 22
    var vertical = Affine.reflection(x,y,90).point(390,200)
    var diagonal = Affine.reflection(x,y,45).point(390,200)
    assert vertical.x == 250 and vertical.y == 200
    assert diagonal.x == 280 and diagonal.y == 310
    print("PASS reflection, fixed axis, involution, lengths and brush symmetry")


def main() raises:
    reflections()
    individual()
    stretch()
    originals()
    contracts()
    safety()
    wire_safety()
    performance()
    batch_performance()
    large_edits(1)
    large_edits(2)
    if len(argv())>1 and argv()[1] == "--export":
        export_fixtures()
    print("TRANSFORM_CHECK PASS")
