"""Studio comparison of manual rotate copies and atomic radial repeats."""
from std.collections import List
from std.sys import argv
from std.ffi import external_call
from std.math import sin,cos
from std.memory import bitcast
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex
from moxi_vector.bezier import BezierPath,BezierKnot,BezierKind,BezierSvgCursor
from moxi_vector.studio import Studio,Mark,LayerStyle
from moxi_vector.svg_stream import SvgByteSink,SvgStream,SvgMarkCursor
from moxi_vector.affine import Affine, WidthPolicy
from transform import TransformLimits,stage_transform,encode_transform
from moxi_vector.visibility import InkBounds
from moxi_vector.gradient import Gradient
from moxi_vector.radial_layout import RadialLayout
from moxi_vector.repeat_grid import Grid, GridFlip, Stagger
from patterns import RepeatDraft,RepeatPhase,stage_radial
import replica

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
    var polygon: List[InkVertex] = [InkVertex(75,30,3),InkVertex(110,30,3),
                                   InkVertex(90,45,3),InkVertex(110,70,3),InkVertex(75,70,3)]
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



def verify(source:Studio, published:Studio, total:Int) raises:
    assert len(published.marks)==5*total
    assert digest(source,5)==digest(published,5)
    assert len(published.layers[1].slots)==5*total
    for i in range(5*total):assert published.layers[1].slots[i]==i
    # Re-evaluation can round a fused multiply-add differently. Replay below
    # still compares the bitwise digest of all committed coordinates.
    for copy in range(1,total):
        var t=Affine(360*Float64(copy)/Float64(total),1,128,128,WidthPolicy.KEEP)
        for i in range(5):
            var slot=5*copy+i
            ref a=source.marks[i]
            ref b=published.marks[slot]
            assert a.color==b.color and a.filled==b.filled and b.layer==1
            assert b.placement == -1 and not b.hidden
            var d=source.offset(i)
            if a.curve>=0:
                ref ap=source.curves[Int(a.curve)]
                ref bp=published.curves[Int(b.curve)]
                assert ap.count()==bp.count() and ap.closed==bp.closed
                assert bitcast[DType.uint64](source.curve_info[Int(a.curve)].width)==bitcast[DType.uint64](published.curve_info[Int(b.curve)].width)
                assert len(b.points)==0
                for k in range(ap.count()):
                    var aa=ap.knot(k)
                    var bb=bp.knot(k)
                    assert aa.outgoing==bb.outgoing
                    var p=t.point(aa.x+d.x,aa.y+d.y)
                    assert abs(p.x-bb.x) < 1e-12 and abs(p.y-bb.y) < 1e-12
                    p=t.point(aa.in_x+d.x,aa.in_y+d.y)
                    assert abs(p.x-bb.in_x) < 1e-12 and abs(p.y-bb.in_y) < 1e-12
                    p=t.point(aa.out_x+d.x,aa.out_y+d.y)
                    assert abs(p.x-bb.out_x) < 1e-12 and abs(p.y-bb.out_y) < 1e-12
            else:
                assert len(a.points)==len(b.points)
                for k in range(len(a.points)):
                    var p=t.point(a.points[k].x+d.x,a.points[k].y+d.y)
                    assert abs(p.x-b.points[k].x) < 1e-12 and abs(p.y-b.points[k].y) < 1e-12
                    assert bitcast[DType.uint64](a.points[k].width)==bitcast[DType.uint64](b.points[k].width)


def contracts() raises:
    var slots:List[Int]=[0,1,2,3,4]
    for total in range(3,17):
        var source=fixture()
        var original=fixture()
        var original_hash=digest(source,5)
        var revision=source.revision
        var cursor=source.cursor
        var draft=RepeatDraft(source,slots,total,256,256)
        assert draft.new_marks==5*(total-1)
        # Preview matrices do not allocate copied author geometry or mutate.
        for i in range(1,total):
            var matrix=draft.matrix(i)
            assert matrix.width_policy==WidthPolicy.KEEP and matrix.scale==1
            var center=matrix.point(128,128)
            assert center.x==128 and center.y==128
        while not draft.advance(source,2):
            assert source.revision==revision and digest(source,5)==original_hash
        assert source.cursor==cursor and len(source.marks)==5
        assert draft.advance(source)
        var stage=draft.take(source)
        assert draft.phase==RepeatPhase.TAKEN
        var frame=encode_transform(stage,source.current_layer)
        assert len(frame)<=draft.encoded_upper_bytes
        source.append_group(stage^,source.current_layer)
        assert source.cursor==cursor+1
        verify(original,source,total)
        var full=digest(source,len(source.marks))
        var projected=svg(source)
        # Existing replica frame, no new opcode, exact author geometry replay.
        var replay=fixture()
        replica.decode(replay,frame)
        assert digest(replay,len(replay.marks))==full and svg(replay)==projected
        assert replay.cursor==cursor+1
        replay.undo()
        assert len(replay.marks)==5 and digest(replay,5)==original_hash
        replay.redo()
        assert digest(replay,len(replay.marks))==full and svg(replay)==projected
        source.undo()
        assert len(source.marks)==5 and source.cursor==cursor
        assert digest(source,5)==original_hash
        source.redo()
        assert source.cursor==cursor+1 and digest(source,len(source.marks))==full
        # New copies remain independently node-editable; original is unchanged.
        var p=source.marks[5].points[0]
        assert source.edit_point(5,0,InkVertex(p.x+1,p.y+2,p.width))
        assert digest(source,5)==original_hash
        source.undo()
        assert digest(source,len(source.marks))==full
        var row=Int(source.marks[7].curve)
        var knot=source.curves[row].knot(0)
        knot.out_x+=1
        assert source.edit_knot(7,0,knot)
        assert digest(source,5)==original_hash
        source.undo()
        assert digest(source,len(source.marks))==full
    print('PASS counts3..16, exact geometry/width/color/order/placement, one undo, replay, redo, independent point/handle edits')


def reject(source:Studio, slots:List[Int],total:Int,w:Float64=256,h:Float64=256,
           limits:TransformLimits=TransformLimits()) raises:
    var before=digest(source,len(source.marks))
    var revision=source.revision
    var caught=False
    try:
        var draft=RepeatDraft(source,slots,total,w,h,limits)
        while not draft.advance(source):pass
    except:
        caught=True
    assert caught
    assert source.revision==revision and digest(source,len(source.marks))==before


def safety() raises:
    var source=fixture()
    var all:List[Int]=[0,1,2,3,4]
    for n in [-100,0,1,2,17,100000000]:reject(source,all,n)
    var nan=bitcast[DType.float64](UInt64(0x7ff8000000000000))
    for side in [Float64(0),-1.0,100001.0,nan]:reject(source,all,3,side,256)
    var empty=List[Int]()
    reject(source,empty,3)
    var duplicate:List[Int]=[0,0]
    reject(source,duplicate,3)
    var unordered:List[Int]=[1,0]
    reject(source,unordered,3)
    var missing:List[Int]=[10]
    reject(source,missing,3)
    reject(source,all,3,limits=TransformLimits(1,65536,2097152))
    reject(source,all,3,limits=TransformLimits(4096,10,2097152))
    reject(source,all,3,limits=TransformLimits(4096,65536,128))
    reject(source,all,3,limits=TransformLimits(0,65536,2097152))
    source.marks[0].hidden=True
    reject(source,all,3)
    source.marks[0].hidden=False
    source.layers[1].style.locked=True
    reject(source,all,3)
    source.layers[1].style.locked=False
    source.layers[1].style.visible=False
    reject(source,all,3)
    source.layers[1].style.visible=True
    # Stale source changes between bursts fail before publication.
    var draft=RepeatDraft(source,all,8,256,256)
    assert not draft.advance(source)
    assert source.move_marks(all,1,0)
    var changed=digest(source,5)
    var caught=False
    try:_=draft.advance(source)
    except:caught=True
    assert caught and draft.phase==RepeatPhase.FAILED
    assert len(source.marks)==5 and digest(source,5)==changed
    draft=RepeatDraft(source,all,8,256,256)
    source.current_layer=0
    caught=False
    try:_=draft.advance(source)
    except:caught=True
    assert caught and draft.phase==RepeatPhase.FAILED
    source.current_layer=1
    draft=RepeatDraft(source,all,8,256,256)
    draft.cancel()
    caught=False
    try:_=draft.advance(source)
    except:caught=True
    assert caught and len(source.marks)==5
    draft=RepeatDraft(source,all,8,256,256)
    caught=False
    try:_=draft.take(source)
    except:caught=True
    assert caught and draft.phase==RepeatPhase.BUILDING
    # Transient direct edits are deliberately outside Studio.revision.
    source.marks[0].points[0].x+=1
    assert draft.current(source)
    draft.cancel() # Required host invalidation; do not publish a mixed snapshot.
    print('PASS invalid counts/pages/selection/limits/layers, stale revision/layer, cancel, incomplete take; transient-edit cancellation contract')


def wire_safety() raises:
    var source=fixture()
    var all:List[Int]=[0,1,2,3,4]
    var stage=stage_radial(source,all,3,256,256)
    var frame=encode_transform(stage,1)
    var initial=digest(source,5)
    for size in range(len(frame)):
        var prefix=List[UInt8](capacity=size)
        for i in range(size):prefix.append(frame[i])
        var caught=False
        try:replica.decode(source,prefix)
        except:caught=True
        assert caught and len(source.marks)==5 and digest(source,5)==initial
    var trailing=frame.copy()
    trailing.append(0)
    var caught=False
    try:replica.decode(source,trailing)
    except:caught=True
    assert caught and digest(source,5)==initial
    print('PASS group all',len(frame),'truncations + trailing data reject without partial source mutation')


def many_marks(n:Int) raises -> Studio:
    var source=Studio()
    for i in range(n):
        var points:List[InkVertex]=[InkVertex(Float64(i%32)*4+20,Float64(i//32)*4+20,3)]
        source.append_mark(Mark(points^,0x23456789))
    return source^


def long_mark(n:Int) raises -> Studio:
    var source=Studio()
    var points=List[InkVertex](capacity=n)
    for i in range(n):
        var t=Float64(i)/Float64(max(1,n-1))
        points.append(InkVertex(20+200*t,120+20*sin(t*12),2+4*t))
    source.append_mark(Mark(points^,0x234567ff))
    return source^


def caps() raises:
    var source=many_marks(273)
    var slots=List[Int](capacity=273)
    for i in range(273):slots.append(i)
    var stage=stage_radial(source,slots,16,256,256)
    assert len(stage.marks)==4095
    var frame=encode_transform(stage,0)
    assert len(frame)==6+4095*44
    var over=many_marks(274)
    slots.append(273)
    reject(over,slots,16)
    var long=long_mark(4369)
    var one:List[Int]=[0]
    stage=stage_radial(long,one,16,256,256)
    assert len(stage.marks)==15 and len(stage.marks[0].points)==4369
    var too_long=long_mark(4370)
    reject(too_long,one,16)
    var max_marks=many_marks(2048)
    var exact=List[Int](capacity=2048)
    for i in range(2048):exact.append(i)
    stage=stage_radial(max_marks,exact,3,256,256)
    assert len(stage.marks)==4096
    var marks_over=many_marks(2049)
    exact.append(2048)
    reject(marks_over,exact,3)
    var max_points=long_mark(32768)
    stage=stage_radial(max_points,one,3,256,256)
    assert len(stage.marks[0].points)+len(stage.marks[1].points)==65536
    var points_over=long_mark(32769)
    reject(points_over,one,3)
    print('PASS exact4096 mark /65536 geometry caps; next2-copy inputs reject before allocation')


def bench(n:Int,total:Int,kind:Int,repeat:Int) raises:
    var source=many_marks(n) if kind==0 else long_mark(n)
    var slots=List[Int](capacity=len(source.marks))
    for i in range(len(source.marks)):slots.append(i)
    var started=perf_counter_ns()
    var draft=RepeatDraft(source,slots,total,256,256)
    var bursts=List[Int](capacity=total-1)
    while True:
        var began=perf_counter_ns()
        var done=draft.advance(source)
        bursts.append(perf_counter_ns()-began)
        if done:break
    var stage=draft.take(source)
    var staged=perf_counter_ns()
    var frame=encode_transform(stage,0)
    var encoded=perf_counter_ns()
    source.append_group(stage^,0)
    var published=perf_counter_ns()
    var final_hash=digest(source,len(source.marks))
    var manual=many_marks(n) if kind==0 else long_mark(n)
    var manual_start=perf_counter_ns()
    var bytes=0
    for copy in range(1,total):
        var matrix=Affine(360*Float64(copy)/Float64(total),1,128,128,WidthPolicy.KEEP)
        var part=stage_transform(manual,slots,matrix)
        var data=encode_transform(part,0)
        bytes+=len(data)
        manual.append_group(part^,0)
    var manual_end=perf_counter_ns()
    assert digest(manual,len(manual.marks))==final_hash
    print('BENCH',kind,n,total,repeat,staged-started,encoded-staged,published-encoded,manual_end-manual_start,len(frame),bytes,sep=',')
    for duration in bursts:print('BURST',kind,n,total,repeat,duration,sep=',')


def exports() raises:
    var source=fixture()
    var all:List[Int]=[0,1,2,3,4]
    save('radial-source.svg',svg(source))
    for total in [4,7,16]:
        var drawing=fixture()
        var stage=stage_radial(drawing,all,total,256,256)
        drawing.append_group(stage^,1)
        save(String('radial-repeat-',total,'.svg'),svg(drawing))
    print('PASS ordinary mixed pressure/fill/cubic/layer-opacity SVG fixtures emitted')


def focused() raises:
    var source=fixture()
    for i in range(len(source.marks[1].points)):
        var p=source.marks[1].points[i]
        assert source.edit_point(1,i,InkVertex(p.x,p.y,0))
    var before=digest(source,5)
    var selected:List[Int]=[1,3]
    var stage=stage_radial(source,selected,4,255,257)
    assert len(stage.marks)==6
    for i in range(3):
        assert stage.marks[i*2].filled and stage.marks[i*2].color==source.marks[1].color
        for p in stage.marks[i*2].points:assert p.width==0
        assert stage.marks[i*2+1].curve>=0
    var data=encode_transform(stage,1)
    source.append_group(stage^,1)
    assert digest(source,5)==before and len(source.marks)==11
    source.undo()
    assert len(source.marks)==5 and source.can_redo()
    stage=stage_radial(source,selected,3,256,256)
    source.append_group(stage^,1)
    assert not source.can_redo() and len(source.marks)==9
    # A centered translucent tap is a requested overlapping repeat, not a no-op.
    var dot=Studio()
    var points:List[InkVertex]=[InkVertex(128,128,4)]
    dot.append_mark(Mark(points^,0x20304080))
    var one:List[Int]=[0]
    stage=stage_radial(dot,one,4,256,256)
    for i in range(3):
        assert stage.marks[i].points[0].x==128 and stage.marks[i].points[0].y==128
        assert stage.marks[i].color==UInt32(0x20304080)
    # Finite source near the author coordinate cap can rotate out of range:
    # fail privately after bounded staging, retaining the original unchanged.
    var huge=Studio()
    var far:List[InkVertex]=[InkVertex(1e12,1e12,4)]
    huge.append_mark(Mark(far^,0x203040ff))
    var failing=RepeatDraft(huge,one,3,256,256)
    var caught=False
    try:_=failing.advance(huge)
    except:caught=True
    assert caught and failing.phase==RepeatPhase.FAILED and len(failing._stage.marks)==0
    assert len(huge.marks)==1 and huge.marks[0].points[0].x==1e12
    print('PASS selected subset, odd page center, zero-width fill vertices, redo invalidation, centered translucent repeat, overflow staging rollback')


def fans() raises:
    var box = InkBounds(14,30,26,50)
    for degrees in [1,60,90,180,270,359,360]:
        for total in range(3,17):
            for side in range(2):
                for fixed in range(2):
                    var fan = RadialLayout(10,20,degrees,Bool(side),Bool(fixed))
                    for i in range(1,total):
                        var angle = Float64(degrees*i)*3.141592653589793/180
                        angle /= Float64(total if degrees == 360 else total-1)
                        if side:
                            angle = -angle
                        var m = fan.matrix(i,total,box)
                        var center = m.point(20,40)
                        close(center.x,10+10*cos(angle)-20*sin(angle))
                        close(center.y,20+10*sin(angle)+20*cos(angle))
                        var edge = m.point(26,40)
                        close(edge.x-center.x,6.0 if fixed else 6*cos(angle))
                        close(edge.y-center.y,0.0 if fixed else 6*sin(angle))
    var source = fixture()
    var slots: List[Int] = [0,1,2,3,4]
    var job = RepeatDraft(source,slots,3,256,256,radial=RadialLayout(10,30,180,True,True))
    var dx = (job.box.x0+job.box.x1)/2-10
    var dy = (job.box.y0+job.box.y1)/2-30
    while not job.advance(source):
        pass
    var stage = job.take(source)
    var data = encode_transform(stage,1)
    assert len(data) <= job.encoded_upper_bytes
    replica.decode(source,data)
    for i in range(1,3):
        var tx = dy-dx if i == 1 else -2*dx
        var ty = -dx-dy if i == 1 else -2*dy
        ref ctrl = source.curves[Int(source.marks[5*i+2].curve)]._knots[0]
        close(ctrl.out_x,73+tx)
        close(ctrl.out_y,56+ty)
        ref v = source.marks[5*i].points[0]
        close(v.x,28+tx)
        close(v.y,31+ty)
        assert v.width == 2
    source.undo()
    assert len(source.marks) == 5
    var stationary = RadialLayout(20,40)
    close(stationary.radius(box),0)
    assert stationary.usable(box)
    stationary.upright = True
    assert not stationary.usable(box)
    for invalid in [RadialLayout(10,20,0),RadialLayout(10,20,361),RadialLayout(1e13,5),
                    RadialLayout(0,Float64(0)/Float64(0))]:
        var rejected = False
        try:
            _ = RepeatDraft(source,slots,5,256,256,radial=invalid)
        except:
            rejected = True
        assert rejected and source.can_redo()
    print("PASS open arcs, whole turns, upright groups, both directions and invalid layouts")


def alternate_grids() raises:
    var box = InkBounds(100,-30,180,10)
    for kind in range(3):
        for rows in range(4):
            for columns in range(4):
                var layout = Grid(3,3,-50,25,Stagger(kind),GridFlip(rows),GridFlip(columns))
                for i in range(1,9):
                    var r = i//3
                    var c = i%3
                    var a = rows if r == 1 else 0
                    var b = columns if c == 1 else 0
                    var x = 170 if (a%2 != b%2) else 110
                    var y = 5 if (a//2 != b//2) else -25
                    x += 40*c+(20 if kind == 1 and r == 1 else 0)
                    y += 50*r+(25 if kind == 2 and c == 1 else 0)
                    var m = layout.matrix(i,box)
                    var p = m.point(110,-25)
                    assert p.x == Float64(x) and p.y == Float64(y)
                    var q = m.inverse(p.x,p.y)
                    assert q.x == 110 and q.y == -25 and m.width(7) == 7
    assert not Grid(3,2,0,0,Stagger(3)).total()
    assert not Grid(3,2,0,0,flip_rows=GridFlip(-1)).total()
    assert not Grid(3,2,0,0,flip_columns=GridFlip(4)).total()
    var source = fixture()
    var tile = BezierPath()
    tile.append_line(20,20)
    tile.append_line(80,20)
    tile.append_line(20,80)
    tile.set_closed(True)
    source.append_curve(tile^,0xF54433FF,3,1,filled=True,outline=0x111111FF,
                        ramp=Gradient(0x1299BBFF,20,20,80,20,True,0,40))
    var slots: List[Int] = [0,1,2,3,4,5]
    var grid = Grid(8,8,25,-50,Stagger.ROWS,GridFlip.X,GridFlip.Y)
    var start = perf_counter_ns()
    var job = RepeatDraft(source,slots,64,256,256,grid=grid)
    while not job.advance(source):
        pass
    var stage = job.take(source)
    var data = encode_transform(stage,1)
    var elapsed = perf_counter_ns()-start
    assert len(data) <= job.encoded_upper_bytes and len(stage.marks) == 378
    for i in range(1,64):
        var at = (i-1)*6
        var t = job.matrix(i)
        var pressure = t.point(28,31)
        ref v = stage.marks[at].points[0]
        close(v.x,pressure.x)
        close(v.y,pressure.y)
        assert v.width == 2
        var ctrl = t.point(73,56)
        ref k = stage.curves[Int(stage.marks[at+2].curve)]._knots[0]
        close(k.out_x,ctrl.x)
        close(k.out_y,ctrl.y)
        var paint = stage.path_paint(at+5)
        var ramp = paint.ramp
        var origin = t.point(20,20)
        close(ramp.x,origin.x)
        close(ramp.y,origin.y)
        assert paint.outline == 0x111111FF and ramp.radial
        close(ramp.u-ramp.x,-60.0 if i//8%2 else 60.0)
        close(ramp.sy,-40.0 if i%2 else 40.0)
    replica.decode(source,data)
    assert len(source.marks) == 384
    var art = svg(source)
    source.undo()
    assert len(source.marks) == 6
    source.redo()
    assert svg(source) == art
    print("PASS alternating 8x8, 378 copies, staged and encoded ns",elapsed,"bytes",len(data))


def check_grid_copy(source: Studio, cell: Int, tx: Float64, ty: Float64) raises:
    for i in range(5):
        ref a = source.marks[i]
        ref b = source.marks[5*cell+i]
        assert a.color==b.color and a.filled==b.filled
        if a.curve>=0:
            ref curve = source.curves[Int(a.curve)]
            ref copy = source.curves[Int(b.curve)]
            assert curve.closed==copy.closed
            for k in range(curve.count()):
                var u = curve.knot(k)
                var v = copy.knot(k)
                close(v.x,u.x+13+tx)
                close(v.y,u.y-4+ty)
                close(v.in_x,u.in_x+13+tx)
                close(v.out_y,u.out_y-4+ty)
        else:
            for j in range(len(a.points)):
                close(b.points[j].x,a.points[j].x+13+tx)
                close(b.points[j].y,a.points[j].y-4+ty)
                assert b.points[j].width==a.points[j].width


def grid_contracts() raises:
    var source = fixture()
    var original = digest(source,5)
    var slots: List[Int] = [0,1,2,3,4]
    var grid = Grid(3,2,25,-50)
    var job = RepeatDraft(source,slots,6,256,256,grid=grid)
    var dx = (job.box.x1-job.box.x0)*1.25
    var dy = (job.box.y1-job.box.y0)*0.5
    assert not job.advance(source) and digest(source,5)==original
    job.cancel()
    assert job.phase==RepeatPhase.CANCELLED and len(job._stage.marks)==0
    job = RepeatDraft(source,slots,6,256,256,grid=grid)
    while not job.advance(source,2):
        assert digest(source,5)==original
    var stage = job.take(source)
    var data = encode_transform(stage,1)
    assert len(data)<=job.encoded_upper_bytes
    source.append_group(stage^,1)
    assert len(source.marks)==30 and digest(source,5)==original
    for cell in range(1,6):
        var tx = Float64(cell%3)*dx
        var ty = Float64(cell//3)*dy
        var preview = job.matrix(cell)
        var p = preview.inverse(tx+20,ty+3)
        close(p.x,20)
        close(p.y,3)
        check_grid_copy(source,cell,tx,ty)
    var replay = fixture()
    replica.decode(replay,data)
    assert digest(replay,30)==digest(source,30) and svg(replay)==svg(source)
    replay.undo()
    assert len(replay.marks)==5 and digest(replay,5)==original
    replay.redo()
    assert digest(replay,30)==digest(source,30)
    for invalid in [Grid(1,1,0,0),Grid(0,3,1,1),Grid(1,9,0,0),Grid(2,2,-51,0),Grid(2,2,10,151)]:
        var rejected = False
        try:
            _ = RepeatDraft(source,slots,invalid.total(),256,256,grid=invalid)
        except:
            rejected = True
        assert rejected
    var over = long_mark(1041)
    var one: List[Int] = [0]
    var rejected = False
    try:
        _ = RepeatDraft(over,one,64,256,256,grid=Grid(8,8,0,0))
    except:
        rejected = True
    assert rejected and len(over.marks)==1
    var line = long_mark(1040)
    var full = RepeatDraft(line,one,64,256,256,grid=Grid(8,8,0,0))
    while not full.advance(line):
        pass
    assert len(full.take(line).marks)==63
    print("PASS grid pitch, pressure, handles, group history, replay, cancellation and 64-cell budget")


def main() raises:
    contracts()
    grid_contracts()
    alternate_grids()
    fans()
    safety()
    focused()
    wire_safety()
    caps()
    if len(argv()) > 1 and argv()[1] == "--export":
        exports()
    if len(argv()) < 2 or argv()[1] != "--bench":
        return
    print('operation,kind,source_geometry,total,repeat,stage_ns,encode_ns,publish_ns,manual_ns,atomic_bytes,manual_bytes')
    for i in range(7):
        bench(5,8,0,i)
        bench(273,16,0,i)
        bench(2048,16,1,i)
        bench(32768,3,1,i)
