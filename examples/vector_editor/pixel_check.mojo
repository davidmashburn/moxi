"""Sparse pixel editing, allocation limits and exact history."""
import moxi.pixel_transform as turns
from moxi.pixel_tiles import PixelPlane, MAX_SIDE, TILE_BYTES, PixelTileSink, TileBounds
from std.time import perf_counter_ns
from std.sys import argv


@fieldwise_init
struct Samples(PixelTileSink):
    var count: Int
    var total: Int

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        assert len(data) == TILE_BYTES
        self.count += 1
        self.total += Int(data[0])
        if bounds.x == MAX_SIDE-64:
            assert bounds.right == MAX_SIDE-1
            assert data[63*4] == 0


@fieldwise_init
struct TileIdentity(PixelTileSink):
    var address: Int

    def tile(mut self, bounds: TileBounds, data: List[UInt8]):
        assert not self.address
        self.address = Int(data.unsafe_ptr())


def address(plane: PixelPlane, x: Int) raises -> Int:
    var sink = TileIdentity(0)
    plane.visit_tiles(sink,Float64(x),0,Float64(x+1),1)
    assert sink.address != 0
    return sink.address


def check_trim() raises:
    var source = PixelPlane(MAX_SIDE,MAX_SIDE-1,12*TILE_BYTES)
    source.begin()
    source.put(0,0,0x12345600)
    source.put(MAX_SIDE-1,MAX_SIDE-2,0xAABBCC00)
    assert source.commit()
    var empty = turns.PixelTrim(source)
    assert empty.advance(source,2)
    var rejected = False
    try:
        _ = empty.bounds()
    except:
        rejected = True
    assert rejected
    source.begin()
    source.put(64,67,0x00000001)
    source.put(65,66,0xFF000080)
    source.put(MAX_SIDE-2,MAX_SIDE-3,0x00000002)
    assert source.commit()
    var trim = turns.PixelTrim(source)
    assert not trim.advance(source,1)
    rejected = False
    try:
        _ = trim.bounds()
    except:
        rejected = True
    assert rejected
    assert trim.advance(source,source.tile_count()-1)
    var box = trim.bounds()
    assert box.x == 64 and box.y == 66 and box.right == MAX_SIDE-1 and box.bottom == MAX_SIDE-2
    var single = PixelPlane(65,65,6*TILE_BYTES)
    single.begin()
    single.put(64,64,0xFFFFFF01)
    assert single.commit()
    var dot = turns.PixelTrim(single)
    assert dot.advance(single,1)
    box = dot.bounds()
    assert box.x == 64 and box.y == 64 and box.right == 65 and box.bottom == 65
    single.begin()
    single.put(0,0,0x000000FF)
    assert single.commit()
    var full = turns.PixelTrim(single)
    rejected = False
    try:
        _ = full.advance(single,2)
    except:
        rejected = True
    assert rejected


def weight(i: Int, sample: Int, source: Int, dest: Int) -> Float64:
    var scale = Float64(source)/Float64(dest)
    if scale >= 1:
        var start = max(Float64(sample),Float64(i)*scale)
        var stop = min(Float64(sample+1),Float64(i+1)*scale)
        return max(0.0,stop-start)/scale
    var pos = min(Float64(source-1),max(0.0,(Float64(i)+0.5)*scale-0.5))
    return max(0.0,1-abs(Float64(sample)-pos))


def scaled_sample(source: PixelPlane, x: Int, y: Int, w: Int, h: Int, nearest: Bool) raises -> UInt32:
    # Independent floating-point reference. Visit a conservative square
    # around the center, accumulating premultiplied channels directly.
    var cx = (2*x+1)*source.width//(2*w)
    var cy = (2*y+1)*source.height//(2*h)
    if nearest:
        return source.sample(cx,cy)
    var mass = Float64(0)
    var r = Float64(0)
    var g = Float64(0)
    var b = Float64(0)
    for j in range(max(0,cy-3),min(source.height,cy+4)):
        var wy = weight(y,j,source.height,h)
        if wy == 0:
            continue
        for i in range(max(0,cx-3),min(source.width,cx+4)):
            var c = source.sample(i,j)
            var a = wy*weight(x,i,source.width,w)*Float64(c & 255)
            mass += a
            r += a*Float64(c >> 24)
            g += a*Float64((c >> 16) & 255)
            b += a*Float64((c >> 8) & 255)
    if mass < 1e-9:
        return source.sample(cx,cy)
    return (UInt32(r/mass+0.50000001)<<24 | UInt32(g/mass+0.50000001)<<16
            | UInt32(b/mass+0.50000001)<<8 | UInt32(mass+0.50000001))


def check_scale() raises:
    for size in [(5,1),(1,5),(65,67),(133,79)]:
        var source = PixelPlane(size[0],size[1],16*TILE_BYTES)
        source.begin()
        for y in range(source.height):
            for x in range(source.width):
                if 64 <= x < 128:
                    continue
                var color = UInt32((x+3*y)%256)<<24 | UInt32((y+x)%256)<<16 | 0xEE00
                source.put(x,y,color | UInt32((x*y+17*y)%256))
        assert source.commit()
        for shape in [(max(1,(source.width+2)//4),max(1,(source.height+2)//4)),
                      (2*source.width,2*source.height),(source.width+1,max(1,source.height//2)),
                      (4*source.width,source.height),(source.width,source.height+3)]:
            var w = shape[0]
            var h = shape[1]
            for kind in [turns.SMOOTH,turns.NEAREST]:
                var op = turns.PixelTransform(source,kind,32*TILE_BYTES,width=w,height=h)
                assert op.dx+w//2 == source.width//2 and op.dy+h//2 == source.height//2
                while not op.advance(source,1):
                    pass
                var result = op^.finish()
                assert result.width == w and result.height == h
                for y in range(h):
                    for x in range(w):
                        assert result.sample(x,y) == scaled_sample(source,x,y,w,h,kind == turns.NEAREST)
    var side = MAX_SIDE//4
    var sparse = PixelPlane(side,side,2*TILE_BYTES)
    sparse.begin()
    sparse.put(63,63,0xFF0000FF)
    sparse.put(side-1,side-1,0x00FF00FF)
    assert sparse.commit()
    var op = turns.PixelTransform(sparse,turns.SMOOTH,5*TILE_BYTES,width=MAX_SIDE,height=MAX_SIDE)
    assert op.advance(sparse,72)
    var large = op^.finish()
    assert large.tile_count() == 5 and large.sample(MAX_SIDE-1,MAX_SIDE-1) == 0x00FF00FF
    assert large.sample(256,256) == 0xFF000024
    var tiny = turns.PixelTransform(sparse,turns.SMOOTH,TILE_BYTES,width=1,height=1)
    while not tiny.advance(sparse,1):
        assert not tiny.result.pending_count()
    var mixed = tiny^.finish()
    assert mixed.sample(0,0) == 0x80800000
    var invalid_size = turns.PixelTransform(mixed,turns.NEAREST,128*TILE_BYTES,
                                             width=MAX_SIDE,height=MAX_SIDE)
    for _ in range(2):
        var failed = False
        try:
            _ = invalid_size.advance(mixed,1)
        except:
            failed = True
        assert failed and not len(invalid_size._seen) and not len(invalid_size._dest)
    var invalid_finish = False
    try:
        _ = invalid_size^.finish()
    except:
        invalid_finish = True
    assert invalid_finish and mixed.sample(0,0) == 0x80800000
    # A single source tile spans multiple pages of destination addresses.
    for mode in [turns.SMOOTH,turns.NEAREST]:
        var expand = turns.PixelTransform(mixed,mode,85*TILE_BYTES,width=1025,height=289)
        var calls = 1
        while not expand.advance(mixed,1):
            assert len(expand._dest) < 64 and not expand.result.pending_count()
            calls += 1
            assert calls < 90
        var enlarged = expand^.finish()
        assert calls == 85 and enlarged.tile_count() == 85
        for y in range(enlarged.height):
            for x in range(enlarged.width):
                assert enlarged.sample(x,y) == 0x80800000
    for w in [-1,0,MAX_SIDE+1]:
        var invalid = False
        try:
            _ = turns.PixelTransform(sparse,turns.SMOOTH,TILE_BYTES,width=w,height=side)
        except:
            invalid = True
        assert invalid
    var short = turns.PixelTransform(sparse,turns.NEAREST,TILE_BYTES,width=side*2,height=side*2)
    for _ in range(2):
        var failed = False
        try:
            _ = short.advance(sparse,72)
        except:
            failed = True
        assert failed and sparse.sample(63,63) == 0xFF0000FF
    var incomplete = False
    try:
        _ = short^.finish()
    except:
        incomplete = True
    assert incomplete


def check_crops() raises:
    var source = PixelPlane(195,133,16*TILE_BYTES)
    source.begin()
    for y in range(source.height):
        for x in range(source.width):
            var color = UInt32((y*source.width+x+1)*256)
            source.put(x,y,color if (x+y)%3 == 0 else color | 255)
    assert source.commit()
    for start in [0,1,31,63,64,65,127,128,130]:
        var box = TileBounds(start,start,194,132)
        var op = turns.PixelTransform(source,turns.CROP,16*TILE_BYTES,box)
        assert op.dx == start and op.dy == start
        while not op.advance(source,1):
            pass
        var crop = op^.finish()
        assert crop.width == 194-start and crop.height == 132-start
        for y in range(crop.height):
            for x in range(crop.width):
                assert crop.sample(x,y) == source.sample(x+start,y+start)
        if start == 0:
            assert address(source,0) == address(crop,0)
            assert address(source,192) != address(crop,192)
            crop.begin()
            crop.put(0,0,0)
            assert crop.commit() and source.sample(0,0) == 0x100
    var sparse = PixelPlane(MAX_SIDE,MAX_SIDE,2*TILE_BYTES)
    sparse.begin()
    sparse.put(0,0,0x12345600)
    sparse.put(MAX_SIDE-1,MAX_SIDE-1,0xF1234567)
    assert sparse.commit()
    var op = turns.PixelTransform(sparse,turns.CROP,TILE_BYTES,TileBounds(1,2,MAX_SIDE,MAX_SIDE))
    # Each non-aligned source tile overlaps at most four destinations.
    assert op.advance(sparse,4*sparse.tile_count())
    var crop = op^.finish()
    assert crop.tile_count() == 1 and crop.sample(MAX_SIDE-2,MAX_SIDE-3) == 0xF1234567


def check_turns() raises:
    for width in [1,63,64,65,129]:
        for height in [1,63,64,65,130]:
            var source = PixelPlane(width,height,16*TILE_BYTES)
            source.begin()
            for y in range(height):
                for x in range(width):
                    var value = UInt32(y*width+x+1)*0x10203
                    source.put(x,y,value if (x+2*y)%3 else value & 0xFFFFFF00)
            assert source.commit()
            for kind in range(turns.FLIP_X,turns.RIGHT+1):
                var op = turns.PixelTransform(source,kind,16*TILE_BYTES)
                var count = 1
                while not op.advance(source,1):
                    count += 1
                var turned = op^.finish()
                assert turned.tile_count() <= count <= source.tile_count()+turned.tile_count()
                assert turned.width == (height if kind >= turns.LEFT else width)
                assert turned.height == (width if kind >= turns.LEFT else height)
                for y in range(height):
                    for x in range(width):
                        var color = source.sample(x,y)
                        if kind == turns.FLIP_X:
                            assert turned.sample(width-1-x,y) == color
                        elif kind == turns.FLIP_Y:
                            assert turned.sample(x,height-1-y) == color
                        elif kind == turns.LEFT:
                            assert turned.sample(y,width-1-x) == color
                        else:
                            assert turned.sample(height-1-y,x) == color
    var sparse = PixelPlane(MAX_SIDE,MAX_SIDE-1,2*TILE_BYTES)
    sparse.begin()
    sparse.put(0,0,0x12345600)
    sparse.put(MAX_SIDE-1,MAX_SIDE-2,0xFF00FFFE)
    assert sparse.commit()
    var fail = turns.PixelTransform(sparse,turns.RIGHT,2*TILE_BYTES-1)
    var rejected = False
    try:
        _ = fail.advance(sparse,8)
    except:
        rejected = True
    assert rejected and sparse.sample(0,0) == 0x12345600
    var success = turns.PixelTransform(sparse,turns.RIGHT,2*TILE_BYTES)
    assert success.advance(sparse,8)
    var output = success^.finish()
    assert output.sample(MAX_SIDE-2,0) == 0x12345600
    assert output.sample(0,MAX_SIDE-1) == 0xFF00FFFE
    assert output.tile_count() == 2


def check_duplicate() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,6*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x12345600)
    plane.put(64,0,0x223344FF)
    assert plane.commit()
    plane.begin()
    plane.put(0,0,0x12345678)
    var rejected = False
    try:
        _ = plane.duplicate(2*TILE_BYTES)
    except:
        rejected = True
    assert rejected and plane.commit()
    plane.presented()
    var twin = plane.duplicate(2*TILE_BYTES)
    assert not twin.can_undo() and not twin.can_redo() and twin.needs_repaint()
    assert twin.payload_bytes() == 2*TILE_BYTES and plane.payload_bytes() == 2*TILE_BYTES+7
    var first = address(plane,0)
    var second = address(plane,64)
    assert address(twin,0) == first and address(twin,64) == second
    twin.begin()
    twin.put(0,0,0xABCDEF00)
    assert address(twin,0) != first and plane.sample(0,0) == 0x12345678
    assert twin.commit() and address(twin,64) == second
    assert twin.undo() and address(twin,0) == first
    assert twin.redo() and twin.sample(0,0) == 0xABCDEF00
    assert plane.undo() and plane.sample(0,0) == 0x12345600
    plane.discard_redo()
    assert twin.undo() and twin.sample(0,0) == 0x12345678
    plane = PixelPlane(1,1,0)
    assert address(twin,0) == first and address(twin,64) == second
    assert twin.sample(64,0) == 0x223344FF


def check_tiles() raises:
    var plane = PixelPlane(MAX_SIDE-1,MAX_SIDE,8*TILE_BYTES)
    plane.begin()
    plane.put(0,0,0x010000FF)
    plane.put(64,0,0x020000FF)
    plane.put(MAX_SIDE-64,0,0x040000FF)
    assert plane.commit()
    plane.begin()
    plane.put(0,0,0x080000FF)
    plane.put(0,64,0x100000FF)
    var sink = Samples(0,0)
    plane.visit_tiles(sink,-1,-1,64,64)
    assert sink.count == 1 and sink.total == 8
    sink = Samples(0,0)
    plane.visit_tiles(sink,63.75,0,64.01,64)
    assert sink.count == 2 and sink.total == 10
    sink = Samples(0,0)
    plane.visit_tiles(sink,0,0,128,128)
    assert sink.count == 3 and sink.total == 26
    var infinity = Float64(1)/Float64(0)
    sink = Samples(0,0)
    plane.visit_tiles(sink,-infinity,-infinity,infinity,infinity)
    assert sink.count == 4 and sink.total == 30
    sink = Samples(0,0)
    plane.visit_tiles(sink,0,0,infinity,infinity,False)
    assert sink.count == 3 and sink.total == 7
    sink = Samples(0,0)
    plane.visit_tiles(sink,0,0,64,64,False)
    assert sink.count == 1 and sink.total == 1
    plane.cancel()
    sink = Samples(0,0)
    plane.visit_tiles(sink,0,64,64,128)
    plane.visit_tiles(sink,1,1,-1,-1)
    plane.visit_tiles(sink,Float64(MAX_SIDE-1),0,infinity,infinity)
    assert not sink.count


def check_updates() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,4*TILE_BYTES)
    var sink = Samples(0,0)
    assert plane.needs_repaint()
    assert not plane.visit_updates(sink,0,0,128,128)
    plane.presented()
    assert not plane.needs_repaint()
    plane.begin()
    plane.put(0,0,0x010000FF)
    plane.put(64,0,0x020000FF)
    plane.put(0,0,0x040000FF)
    assert plane.needs_repaint()
    for _ in range(2):
        sink = Samples(0,0)
        assert plane.visit_updates(sink,0,0,128,128)
        assert sink.count == 2 and sink.total == 6
    plane.presented()
    plane.put(64,0,0x080000FF)
    assert plane.commit()
    sink = Samples(0,0)
    assert plane.visit_updates(sink,0,0,64,128)
    assert not sink.count
    assert plane.visit_updates(sink,0,0,128,128)
    assert sink.count == 1 and sink.total == 8
    plane.presented()
    assert plane.undo()
    sink = Samples(0,0)
    assert plane.visit_updates(sink,0,0,128,128)
    assert sink.count == 2 and sink.total == 0
    plane.presented()
    assert plane.redo()
    sink = Samples(0,0)
    assert plane.visit_updates(sink,0,0,128,128)
    assert sink.count == 2 and sink.total == 12
    plane.presented()
    plane.begin()
    plane.put(0,0,0xFF0000FF)
    plane.put(0,64,0xFF0000FF)
    plane.presented()
    plane.cancel()
    sink = Samples(0,0)
    assert plane.visit_updates(sink,0,0,128,128)
    assert sink.count == 2 and sink.total == 4
    plane.presented()
    for i in range(4):
        plane.begin()
        plane.put(i*64,64,0xFF0000FF)
        plane.cancel()
    plane.begin()
    plane.put(0,64,0xFF0000FF)
    plane.cancel()
    assert plane.tracks_updates()
    plane.begin()
    plane.put(256,64,0xFF0000FF)
    plane.cancel()
    assert not plane.visit_updates(sink,0,0,128,128)
    sink = Samples(0,0)
    plane.visit_tiles(sink,0,0,128,128)
    assert sink.count == 2 and sink.total == 12
    plane.presented()
    assert not plane.needs_repaint()
    assert plane.undo()
    plane.begin()
    plane.put(64,0,0x020000FF)
    assert plane.commit() and not plane.can_redo()
    sink = Samples(0,0)
    assert plane.visit_updates(sink,0,0,128,128)
    assert sink.count == 2 and sink.total == 2


def check_sparse() raises:
    var plane = PixelPlane(MAX_SIDE, MAX_SIDE, 4*TILE_BYTES)
    assert plane.payload_bytes() == 0 and not plane.tile_count()
    var far = MAX_SIDE - 1
    plane.begin()
    for i in range(1000):
        plane.put(far,far,UInt32(i+1))
    plane.put(far,far,0xAB003400)
    plane.put(0,0,0x12345678)
    assert plane.payload_bytes() == 2*TILE_BYTES and plane.tile_count() == 0
    assert plane.sample(far,far) == 0xAB003400 and plane.sample(far,far,False) == 0
    assert plane.sample(0,0) == 0x12345678 and plane.sample(far,0) == 0
    assert plane.commit() and plane.tile_count() == 2
    assert len(plane.damage()) == 2 and plane.damage()[0].right == MAX_SIDE
    for _ in range(4):
        assert plane.undo() and not plane.tile_count() and plane.sample(0,0) == 0
        assert len(plane.damage(True)) == 2 and plane.payload_bytes() == 2*TILE_BYTES
        assert plane.redo() and plane.sample(far,far) == 0xAB003400
        assert plane.sample(0,0) == 0x12345678 and not plane.can_redo()
    plane.begin()
    plane.put(0,0,0)
    plane.put(far,far,1)
    plane.put(far,far,0xAB003400)
    assert plane.commit() and plane.tile_count() == 1
    assert len(plane.damage()) == 1 and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo() and plane.sample(0,0) == 0x12345678
    plane.begin()
    plane.put(0,0,0x12345678)
    plane.put(88,0,4)
    plane.put(88,0,0)
    assert not plane.commit() and plane.can_redo()
    assert plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo() and plane.can_redo()
    plane.begin()
    plane.put(1,2,3)
    assert plane.commit() and not plane.can_redo()
    assert plane.payload_bytes() == TILE_BYTES and plane.tile_count() == 1
    assert plane.undo() and not plane.can_undo() and plane.sample(1,2) == 0
    plane.discard_redo()
    assert not plane.can_redo() and not plane.payload_bytes()


def check_limits() raises:
    for width in [-1,0,MAX_SIDE+1]:
        var failed = False
        try:
            _ = PixelPlane(width,2,TILE_BYTES)
        except:
            failed = True
        assert failed
    var plane = PixelPlane(65,66,3*TILE_BYTES-1)
    plane.begin()
    plane.put(64,65,0x10FF0080)
    assert plane.commit()
    var bounds = plane.damage()[0]
    assert bounds.x == 64 and bounds.y == 64 and bounds.right == 65 and bounds.bottom == 66
    plane.begin()
    plane.put(64,65,0xFFFFFFFF)
    assert not plane.undo()
    plane.cancel()
    assert plane.sample(64,65) == 0x10FF0080 and plane.payload_bytes() == TILE_BYTES
    assert plane.undo() and not plane.tile_count()
    for x in [0,-1,65]:
        plane.begin()
        plane.put(64,65,0x11111111)
        var failed = False
        try:
            plane.put(x,0,0xFFFFFFFF)
        except:
            failed = True
        assert failed and not plane.commit() and plane.can_redo()
        assert plane.payload_bytes() == TILE_BYTES and plane.sample(64,65) == 0
    assert plane.redo() and plane.sample(64,65) == 0x10FF0080
    plane.begin()
    plane.put(64,65,0x20406080)
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+7
    assert plane.undo() and plane.sample(64,65) == 0x10FF0080
    assert plane.redo() and plane.sample(64,65) == 0x20406080


def check_seams() raises:
    var plane = PixelPlane(257,257,25*TILE_BYTES)
    plane.begin()
    for y in range(257):
        for x in range(257):
            plane.put(x,y,UInt32(y*257+x+1))
    assert plane.commit() and plane.tile_count() == 25
    assert len(plane.damage()) == 25
    for y in range(257):
        for x in range(257):
            assert plane.sample(x,y) == UInt32(y*257+x+1)
    assert plane.undo() and not plane.tile_count()
    assert plane.redo() and plane.sample(256,256) == 66049


def check_row_spans() raises:
    # Every valid start and length, including unaligned vector loads,
    # a partial final tile and tails with zero to three scalar samples.
    var plane = PixelPlane(125,64,4*TILE_BYTES)
    var baseline = UInt32(0x132495A8)
    var values = List[UInt32]()
    for i in range(64):
        values.append(UInt32((i+1)*0x03020100) | UInt32((i*85)&255))
    plane.begin()
    for x in range(125):
        plane.put(x,63,baseline)
    plane.install_initial()
    for left in range(125):
        var width = min(64-left%64,125-left)
        for n in range(1,width+1):
            plane.begin()
            plane.put_run(left,63,values,n,require_changes=True)
            var row = List[UInt32](length=64,fill=0)
            _ = plane.row_before_edit(left-left%64,63,row)
            for i in range(64):
                assert row[i] == (baseline if left-left%64+i < 125 else 0)
            _ = plane.preview_run(left,63,n,row)
            for i in range(n):
                assert row[i] == values[i] and plane.sample(left+i,63) == values[i]
            if n < 64:
                assert row[n] == (baseline if left-left%64+n < 125 else 0)
            if left:
                assert plane.sample(left-1,63) == baseline
            if left+n < 125:
                assert plane.sample(left+n,63) == baseline
            plane.cancel()
    plane.begin()
    plane.put_run(0,63,values,64)
    plane.put_run(64,63,values,61)
    assert plane.commit()
    plane.begin()
    for left in range(125):
        var width = min(64-left%64,125-left)
        var actual = List[UInt32](length=width,fill=0)
        _ = plane.preview_run(left,63,width,actual)
        for i in range(width):
            assert actual[i] == values[left%64+i]
    plane.cancel()
    assert plane.undo() and plane.sample(124,63) == baseline
    assert plane.redo() and plane.sample(124,63) == values[60]
    print("Passed aligned, unaligned, partial and committed RGBA runs")


def check_runs() raises:
    var plane = PixelPlane(67,2,2*TILE_BYTES)
    var values: List[UInt32] = [0x11223300,0x445566FF,0]
    plane.begin()
    plane.put_run(64,1,values,3)
    assert plane.sample(64,1) == values[0] and plane.sample(65,1) == values[1]
    assert plane.commit()
    plane.begin(0)
    plane.put_run(64,1,values,3)
    assert not plane.commit()
    for x in [-1,63,64,65]:
        plane.begin()
        plane.put(0,0,1)
        var failed = False
        try:
            # Off plane, crossing a tile, unchanged, or past the right edge.
            plane.put_run(x,1,values,3,require_changes=True)
        except:
            failed = True
        assert failed and plane.pending_count() == 0
        assert plane.sample(0,0) == 0 and plane.sample(64,1) == values[0]
    plane.begin()
    plane.put_run(64,1,List[UInt32](length=2,fill=0),2,require_changes=True)
    assert plane.commit() and not plane.tile_count()
    assert plane.undo() and plane.sample(65,1) == values[1]
    plane.begin()
    plane.put(64,1,9)
    plane.put_run(64,1,values,3)
    assert not plane.commit() and plane.can_redo()


def check_paint() raises:
    var plane = PixelPlane(100,100,8*TILE_BYTES)
    plane.begin()
    plane.paint(63,63,0xFF000080)
    plane.paint(63,63,0x0000FF80)
    assert plane.sample(63,63) == 0x5500AAC0
    plane.paint(64,63,0x00FF00FF,127)
    plane.paint(64,63,0xFF00FF00)
    assert plane.sample(64,63) == 0x00FF007F
    assert plane.commit() and plane.tile_count() == 2
    plane.begin()
    plane.paint(63,63,0,128,True)
    plane.paint(64,63,0,255,True)
    assert plane.sample(63,63) == 0x5500AA60
    assert plane.sample(64,63) == 0x00FF0000
    assert plane.commit()
    assert plane.undo() and plane.sample(64,63) == 0x00FF007F
    assert plane.redo() and plane.sample(64,63) == 0x00FF0000


def check_compact_history() raises:
    var plane = PixelPlane(64,64,3*TILE_BYTES)
    plane.begin()
    plane.put(63,63,0x01020300)
    assert plane.commit()
    for j in range(2048):
        plane.begin()
        plane.put(63,63,UInt32(j+1))
        assert plane.commit()
    var retained = TILE_BYTES+2048*7
    assert plane.payload_bytes() == retained
    var latest = plane.duplicate(TILE_BYTES)
    for j in range(2048):
        assert plane.sample(63,63) == UInt32(2048-j) and plane.undo()
    assert plane.sample(63,63) == 0x01020300
    assert plane.undo() and plane.tile_count() == 0 and plane.payload_bytes() == retained
    assert plane.redo()
    var original = plane.duplicate(TILE_BYTES)
    for j in range(2048):
        assert plane.redo() and plane.sample(63,63) == UInt32(j+1)
    assert plane.payload_bytes() == retained and not plane.can_redo()
    assert latest.sample(63,63) == 2048 and original.sample(63,63) == 0x01020300
    for _ in range(2048):
        assert plane.undo()
    # Keep only the two changed endpoints. Discard the restored row and old redo.
    plane.begin()
    plane.put(0,63,0x01000000)
    plane.put(63,63,0xCC000000)
    plane.put(1,1,1)
    plane.put(1,1,0)
    assert plane.commit() and not plane.can_redo()
    assert plane.payload_bytes() == TILE_BYTES+14
    assert plane.undo() and plane.sample(0,63) == 0 and plane.sample(63,63) == 0x01020300
    assert plane.redo() and plane.sample(0,63) == 0x01000000 and plane.sample(63,63) == 0xCC000000
    # Dense, nonuniform edits keep a whole version, including on redo.
    plane.begin()
    for y in range(16):
        for x in range(64):
            plane.put(x,y,0xFFFFFFFF-UInt32(63-x)*257)
    assert plane.commit() and plane.payload_bytes() == 2*TILE_BYTES+14
    assert plane.undo() and plane.sample(63,15) == 0
    assert plane.redo() and plane.sample(63,15) == 0xFFFFFFFF
    assert plane.undo()
    # The dense redo and the small span still count against staging.
    plane.begin()
    var refused = False
    try:
        plane.put(0,63,0)
    except:
        refused = True
    assert refused and plane.can_redo()
    plane.discard_redo()
    plane.begin()
    plane.put(0,63,0)
    plane.put(63,63,0)
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+14
    assert not plane.tile_count() and plane.undo() and plane.sample(63,63) == 0xCC000000


def check_split_history() raises:
    var plane = PixelPlane(64,64,2*TILE_BYTES+224)
    plane.begin()
    plane.put(17,17,0x01020300)
    assert plane.commit()
    var source = plane.duplicate(TILE_BYTES)
    plane.begin()
    for y in range(16):
        plane.put(0,y,0xFF)
        plane.put(63,y,0x01000000)
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+224
    var rails = plane.duplicate(TILE_BYTES)
    # A third edit fits exactly, including its preview. Exercise all SIMD
    # lanes and channels, adjacent spans across block edges and single holes.
    plane.begin()
    var size = 0
    for y in range(16,24):
        size += 9  # row tag and bitmap
        for x in range(64):
            if (x+y)%5 != 0:
                plane.put(x,y,UInt32(x+1) << UInt32(8*(y%4)))
                size += 4
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+224+size
    var painted = plane.duplicate(TILE_BYTES)
    for _ in range(2):
        assert plane.undo()
        for y in range(24):
            for x in range(64):
                assert plane.sample(x,y) == rails.sample(x,y)
        assert plane.undo()
        for y in range(24):
            for x in range(64):
                assert plane.sample(x,y) == source.sample(x,y)
        assert plane.redo() and plane.redo()
        for y in range(24):
            for x in range(64):
                assert plane.sample(x,y) == painted.sample(x,y)
    assert rails.sample(0,0) == 255 and source.sample(0,0) == 0
    assert rails.sample(17,17) == 0x01020300 and painted.sample(17,17) == 18*256


def check_uniform_spans() raises:
    # Cover every length, both edges, unaligned starts and partial SIMD
    # groups. Different input colors share the same reversible difference.
    var plane = PixelPlane(64,64,3*TILE_BYTES)
    plane.begin()
    for y in range(64):
        for x in range(64):
            plane.put(x,y,UInt32(1+x+64*y)*0x010100)
    assert plane.commit()
    var original = plane.duplicate(TILE_BYTES)
    for from_right in [False,True]:
        plane.begin()
        for y in range(64):
            var start = 63-y if from_right else 0
            for x in range(start,start+y+1):
                plane.put(x,y,original.sample(x,y) ^ 0xFF034500)
        assert plane.commit() and plane.payload_bytes() == TILE_BYTES+64*7
        var painted = plane.duplicate(TILE_BYTES)
        assert plane.undo()
        for y in range(64):
            for x in range(64):
                assert plane.sample(x,y) == original.sample(x,y)
        assert plane.redo()
        for y in range(64):
            for x in range(64):
                var inside = x >= 63-y if from_right else x <= y
                var value = original.sample(x,y) ^ (UInt32(0xFF034500) if inside else 0)
                assert plane.sample(x,y) == value and painted.sample(x,y) == value
        assert plane.undo()


def check_shared_history() raises:
    # A shared difference is reversible across distinct input colors,
    # including hidden RGB. Mix contiguous, scattered and literal rows.
    var plane = PixelPlane(64,64,3*TILE_BYTES)
    plane.begin()
    for y in range(64):
        for x in range(64):
            plane.put(x,y,UInt32(1+x+64*y)*0x010100)
    assert plane.commit()
    var original = plane.duplicate(TILE_BYTES)
    plane.begin()
    for y in range(64):
        for x in range(64):
            if (y%4 == 1 and x%2) or (y%4 == 2 and 2 <= x < 62):
                continue
            var value = UInt32(0xFF034500)
            if y%4 == 3 and x == 63:
                value ^= 0x101
            plane.put(x,y,original.sample(x,y) ^ value)
    # One 7-byte span, two 13-byte bitmaps and one 259-byte literal span
    # per group exceed the cap. Two varying bytes require a whole tile.
    assert plane.commit() and plane.payload_bytes() == 2*TILE_BYTES
    assert plane.undo()
    plane.begin()
    for y in range(64):
        for x in range(64):
            if (y%4 == 1 and x%2) or (y%4 == 2 and 2 <= x < 62) or (y%4 == 3 and x < 60):
                continue
            var value = UInt32(0xFF034500)
            if y%4 == 3 and x == 63:
                value ^= 1
            plane.put(x,y,original.sample(x,y) ^ value)
    var retained = TILE_BYTES+16*(7+13+13+19)
    assert plane.commit() and plane.payload_bytes() == retained and not plane.can_redo()
    var changed = plane.duplicate(TILE_BYTES)
    for _ in range(3):
        assert plane.undo()
        for y in range(64):
            for x in range(64):
                assert plane.sample(x,y) == original.sample(x,y)
        assert plane.redo() and plane.payload_bytes() == retained
        for y in range(64):
            for x in range(64):
                assert plane.sample(x,y) == changed.sample(x,y)
    assert plane.undo()
    plane.discard_redo()
    assert plane.payload_bytes() == TILE_BYTES and not plane.can_redo()
    assert changed.sample(63,63) == (original.sample(63,63) ^ 0xFF034501)


def check_masked_component() raises:
    # Pressure varies the alpha of a fixed ink color on clear pixels.
    # One old mark keeps the tile occupied. Even its hidden RGB must survive.
    comptime packed = 64*64+1+4+64*8
    var plane = PixelPlane(64,64,2*TILE_BYTES+packed)
    plane.begin()
    plane.put(0,0,0xF0042600)
    assert plane.commit()
    plane.begin()
    for y in range(64):
        for x in range(64):
            plane.paint(x,y,0x2244AAFF,UInt8((x+7*y)%256))
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+packed
    var ink = plane.duplicate(TILE_BYTES)
    assert plane.undo()
    assert plane.sample(0,0) == 0xF0042600 and plane.sample(63,63) == 0
    assert plane.redo() and plane.payload_bytes() == TILE_BYTES+packed
    for y in range(64):
        for x in range(64):
            var alpha = UInt32((x+7*y)%256)
            var expected = UInt32(0x2244AA00) | alpha if alpha else UInt32(0)
            if not x and not y:
                expected = 0xF0042600
            assert plane.sample(x,y) == expected and ink.sample(x,y) == expected
    assert plane.undo()
    plane.discard_redo()
    assert plane.payload_bytes() == TILE_BYTES and not plane.can_redo()
    assert ink.sample(63,63) == 0x2244AAF8

    # Exercise every varying byte. Include zeros there, unchanged gaps,
    # complete untouched rows, clipped edges and a change at the last pixel.
    for c in range(4):
        var small = PixelPlane(61,57,2*TILE_BYTES)
        small.begin()
        for y in range(57):
            for x in range(61):
                small.put(x,y,UInt32(1+x+64*y)*0x10101)
        assert small.commit()
        var original = small.duplicate(TILE_BYTES)
        var shift = UInt32(8*c)
        var fixed = UInt32(0x83421090) & ~(UInt32(255) << shift)
        small.begin()
        for y in range(57):
            for x in range(61):
                if y == 17 or (x+3*y)%5 == 0:
                    continue
                var diff = fixed | (UInt32((x+7*y)%256) << shift)
                small.put(x,y,original.sample(x,y) ^ diff)
        assert small.commit() and small.payload_bytes() == TILE_BYTES+packed
        var final = small.duplicate(TILE_BYTES)
        for _ in range(2):
            assert small.undo()
            for y in range(57):
                for x in range(61):
                    assert small.sample(x,y) == original.sample(x,y)
            assert small.redo()
            for y in range(57):
                for x in range(61):
                    assert small.sample(x,y) == final.sample(x,y)
        # A second varying component, even in the last sample, rules out
        # the compact form. Dropping redo releases its entire payload.
        assert small.undo()
        small.discard_redo()
        small.begin()
        for y in range(57):
            for x in range(61):
                var diff = fixed | (UInt32(x) << shift)
                if x == 60 and y == 56:
                    diff ^= UInt32(1) << UInt32(8*((c+1)%4))
                small.put(x,y,original.sample(x,y) ^ diff)
        assert small.commit() and small.payload_bytes() == 2*TILE_BYTES
        assert small.undo() and small.sample(60,56) == original.sample(60,56)


def check_component_history() raises:
    # Four dense edits differ in exactly one byte each. Leave an
    # unaligned fringe and include zero alpha and unchanged samples.
    comptime packed = 64*64+1
    var plane = PixelPlane(63,61,2*TILE_BYTES+4*packed)
    plane.begin()
    for y in range(61):
        for x in range(63):
            plane.put(x,y,UInt32(y*64+x+1)*0x10000)
    assert plane.commit()
    var original = plane.duplicate(TILE_BYTES)
    for c in range(4):
        plane.begin()
        for y in range(61):
            for x in range(63):
                var diff = UInt32((x*13+y*7+c)%256) << UInt32(c*8)
                plane.put(x,y,plane.sample(x,y) ^ diff)
        assert plane.commit() and plane.payload_bytes() == TILE_BYTES+(c+1)*packed
    var final = plane.duplicate(TILE_BYTES)
    for _ in range(2):
        for c in range(3,-1,-1):
            assert plane.undo()
            for y in range(61):
                for x in range(63):
                    var expected = original.sample(x,y)
                    for i in range(c):
                        expected ^= UInt32((x*13+y*7+i)%256) << UInt32(i*8)
                    assert plane.sample(x,y) == expected
        for _ in range(4):
            assert plane.redo()
        for y in range(61):
            for x in range(63):
                assert plane.sample(x,y) == final.sample(x,y)
    assert plane.undo()
    var previous = plane.sample(62,60)
    plane.begin()
    for y in range(61):
        for x in range(63):
            var diff = UInt32(x+1)
            if x == 62 and y == 60:
                diff |= 0x100
            plane.put(x,y,plane.sample(x,y) ^ diff)
    # A second component only in the final sample still needs its own plane.
    assert plane.commit() and plane.payload_bytes() == TILE_BYTES+5*packed
    assert not plane.can_redo() and plane.undo()
    assert plane.redo() and plane.sample(62,60) == (previous ^ 0x13F)
    for _ in range(4):
        assert plane.undo()
    plane.discard_redo()
    assert plane.payload_bytes() == TILE_BYTES and plane.sample(62,60) == original.sample(62,60)


def check_history_cutoffs() raises:
    for tiles in [64,65,256,257]:
        var plane = PixelPlane(tiles*64,64,2*tiles*TILE_BYTES)
        for step in range(2):
            plane.begin()
            for tile in range(tiles):
                plane.put(tile*64,0,UInt32(step+1))
            assert plane.commit()
        var version = 7 if tiles <= 256 else TILE_BYTES
        assert plane.payload_bytes() == tiles*(TILE_BYTES+version)
        assert plane.undo() and plane.sample((tiles-1)*64,0) == 1
        assert plane.redo() and plane.sample((tiles-1)*64,0) == 2
    # 16 row headers + 15 full spans + 52 pixels = exactly 4096 bytes.
    for last in range(52,54):
        var plane = PixelPlane(64,64,2*TILE_BYTES)
        plane.begin()
        plane.put(63,63,1)
        assert plane.commit()
        plane.begin()
        for y in range(16):
            for x in range(last if y == 15 else 64):
                plane.put(x,y,UInt32(x+1)*257)
        assert plane.commit()
        var version = 4096 if last == 52 else 2*(4096+1)
        assert plane.payload_bytes() == TILE_BYTES+version
        assert plane.undo() and plane.sample(last-1,15) == 0
        assert plane.redo() and plane.sample(last-1,15) == UInt32(last)*257


def measure() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,512*TILE_BYTES)
    var start = perf_counter_ns()
    plane.begin()
    for i in range(256):
        plane.put(i*4096,i*4096,0x10203080)
    assert plane.commit() and plane.tile_count() == 256
    var sparse = perf_counter_ns()-start
    start = perf_counter_ns()
    plane.begin()
    for i in range(256):
        plane.paint(i*4096,i*4096,0x40506080)
    assert plane.commit() and plane.tile_count() == 256
    var edit = perf_counter_ns()-start
    start = perf_counter_ns()
    for _ in range(100):
        assert plane.undo() and plane.redo()
    var pair = (perf_counter_ns()-start)//100
    assert plane.payload_bytes() == 256*(TILE_BYTES+7)
    print("256 tiles, ns: first",sparse,"repaint",edit,"undo+redo",pair,
          "payload",plane.payload_bytes())


def main() raises:
    check_split_history()
    check_uniform_spans()
    check_shared_history()
    check_masked_component()
    check_component_history()
    check_history_cutoffs()
    check_compact_history()
    check_trim()
    check_crops()
    check_scale()
    check_turns()
    check_duplicate()
    check_updates()
    check_tiles()
    check_sparse()
    check_limits()
    check_seams()
    check_row_spans()
    check_runs()
    check_paint()
    if len(argv()) > 1:
        measure()
    print("Sparse pixel scaling, seams, cancellation, payload budget and history passed")
