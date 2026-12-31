"""Compare incremental fill with an independent four-neighbor reference."""
from std.math import sqrt
from moxi.pixel_tiles import PixelPlane, TILE_BYTES, MAX_SIDE, TileBounds
from moxi.pixel_lasso import MaskRow
from moxi.pixel_marquee import ADD, SUBTRACT, INTERSECT
from moxi.pixel_channel import MAX_CHANNEL_TILES, PixelChannel
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_pattern import PixelPattern
from moxi.pixel_flood import ColorSelection, PixelFlood


def reference(width: Int, height: Int, step: Int) raises:
    var plane = PixelPlane(width,height,32*TILE_BYTES)
    var n = width*height
    var seen = List[Bool](length=n,fill=False)
    var wall = List[Bool](length=n,fill=False)
    var start = n//2
    plane.begin()
    for i in range(n):
        var x = i%width
        var y = i//width
        if i != start and ((i*317+x*y*71+step*61)%137 < 28 or x == 8 or y == 4):
            wall[i] = True
            plane.put(x,y,0x112233FF)
        elif i%11 == 1:
            plane.put(x,y,0x88331100)
    _ = plane.commit()
    var stack = List[Int]()
    stack.append(start)
    while len(stack):
        var i = stack.pop()
        if seen[i] or wall[i]:
            continue
        seen[i] = True
        if i%width:
            stack.append(i-1)
        if i%width+1 < width:
            stack.append(i+1)
        if i >= width:
            stack.append(i-width)
        if i+width < n:
            stack.append(i+width)
    for adjacent in [True,False]:
        var job = ColorSelection(plane,start%width,start//width,adjacent)
        while not job.advance(plane,step):
            pass
        var selection = job^.finish(-7,21)
        var local = selection.local(-7,21)
        assert not local.can_crop()
        for i in range(n):
            var expected = seen[i] if adjacent else not wall[i]
            assert local.coverage(i%width,i//width) == UInt8(255 if expected else 0)
            assert local.coverage(i%width,i//width) == selection.coverage(i%width-7,i//width+21)
        assert not local.coverage(-1,0) and not local.coverage(width,height-1)
    plane.begin()
    var flood = PixelFlood(plane,start%width,start//width,0xAA21FF80)
    assert not flood.advance(plane,0)
    while not flood.advance(plane,step):
        pass
    for i in range(n):
        var x = i%width
        var y = i//width
        var old = plane.sample(x,y,False)
        assert plane.sample(x,y) == (0xAA21FF80 if seen[i] else old)
    assert plane.commit()
    assert plane.undo() and not (plane.sample(start%width,start//width) & 255)
    assert plane.redo() and plane.sample(start%width,start//width) == 0xAA21FF80


def limits() raises:
    for cap in [1,4]:
        var plane = PixelPlane(MAX_SIDE,MAX_SIDE,2*TILE_BYTES)
        plane.begin()
        plane.put(0,0,0xFFFFFFFF)
        assert plane.commit() and plane.undo()
        plane.begin()
        var flood = PixelFlood(plane,MAX_SIDE-1,MAX_SIDE-1,0xFF00FFFF,limit=cap)
        var refused = False
        try:
            _ = flood.advance(plane,1024)
        except:
            refused = True
        assert refused and not plane.pending_count() and not plane.tile_count()
        assert plane.redo() and plane.sample(0,0) == 0xFFFFFFFF
    var small = PixelPlane(64,65,2*TILE_BYTES)
    small.begin()
    var flood = PixelFlood(small,0,0,0xFFFFFFFF)
    assert not flood.advance(small,1)
    assert small.sample(0,0) == 0xFFFFFFFF and not small.sample(0,1)
    small.cancel()
    assert not small.payload_bytes() and not small.can_undo()


def threshold() raises:
    var plane = PixelPlane(67,1,8*TILE_BYTES)
    plane.begin()
    for i in range(67):
        plane.put(i,0,0x20202080)
    plane.put(63,0,0x26202080)
    plane.put(64,0,0x20202083)
    plane.put(65,0,0x28202080)
    assert plane.commit()
    plane.begin(alpha_locked=True)
    var flood = PixelFlood(plane,0,0,0xFF000080,4)
    assert flood.advance(plane,100)
    assert plane.sample(62,0) == 0x90101080
    assert plane.sample(63,0) == 0x93101080
    assert plane.sample(64,0) == 0x90101083
    assert plane.sample(65,0) == 0x28202080
    assert plane.sample(66,0) == 0x20202080
    assert plane.commit()
    plane.begin()
    var again = PixelFlood(plane,62,0,0xFF0000FF)
    assert again.advance(plane,100) and plane.commit()
    assert plane.sample(62,0) == 0xFF0000FF and plane.sample(63,0) == 0x93101080
    plane.begin()
    var same = PixelFlood(plane,62,0,0xFF0000FF)
    assert same.advance(plane,0) and not plane.commit()


def selected_fill() raises:
    var plane = PixelPlane(133,73,24*TILE_BYTES)
    var box = PixelMarquee(63.5,0,101.25,73,False,False)
    assert box.coverage(63,0) == 128 and box.coverage(101,1) == 64
    assert box.local(63,-1).coverage(0,1) == 128
    plane.begin(selection=box)
    var flood = PixelFlood(plane,64,10,0x12345680)
    while not flood.advance(plane,1):
        pass
    assert plane.commit()
    assert plane.sample(62,0) == 0
    assert plane.sample(63,0) == 0x12345640
    assert plane.sample(64,72) == 0x12345680
    assert plane.sample(101,72) == 0x12345620
    assert plane.sample(102,33) == 0
    assert plane.undo()
    box.inverted = True
    plane.begin(selection=box)
    var outside = PixelFlood(plane,0,0,0xEE8844FF)
    assert outside.advance(plane,1000) and plane.commit()
    assert plane.sample(63,0) == 0xEE88447F
    # No connection through the excluded stripe to the far side.
    assert not plane.sample(64,0) and not plane.sample(120,0)
    assert plane.undo()
    plane.begin(selection=box)
    var excluded = PixelFlood(plane,78,13,0xFF00DDFF)
    assert excluded.advance(plane,1000) and not plane.commit() and plane.can_redo()

    # The second edge tile fails admission after a partial first tile.
    # Roll back all visible samples and keep the old redo branch.
    var tiny = PixelPlane(128,1,2*TILE_BYTES)
    tiny.begin()
    tiny.put(7,0,0xFFFFFFFF)
    assert tiny.commit() and tiny.undo()
    tiny.begin(selection=PixelMarquee(63.5,0,64.5,1,False,False))
    var narrow = PixelFlood(tiny,63,0,0xFFFFFFFF)
    assert not narrow.advance(tiny,1) and tiny.sample(63,0) == 0xFFFFFF80
    var refused = False
    try:
        _ = narrow.advance(tiny,1)
    except:
        refused = True
    assert refused and not tiny.pending_count() and not tiny.sample(63,0)
    assert tiny.redo() and tiny.sample(7,0) == 0xFFFFFFFF

    var oval = PixelMarquee(38.5,3.5,93.5,69.5,True,False)
    plane.begin(selection=oval)
    var inside = PixelFlood(plane,64,64,0xFFFFFF80)
    assert inside.advance(plane,1000) and plane.commit()
    var partial = 0
    for y in range(73):
        for x in range(133):
            var hits = 0
            for j in range(8):
                for i in range(8):
                    var dx = (Float64(x)+(Float64(i)+0.5)/8-66)/27.5
                    var dy = (Float64(y)+(Float64(j)+0.5)/8-36.5)/33
                    hits += Int(dx*dx+dy*dy <= 1)
            var amount = (255*hits+32)//64
            partial += Int(amount > 0 and amount < 255)
            assert Int(oval.coverage(x,y)) == amount
            assert Int(plane.sample(x,y) & 255) == (amount*128+127)//255
    assert partial > 100
    assert plane.undo()

    # Excluded dabs charge no tile or coverage buffer. At a crossing keep
    # maximum brush coverage, including on a partially selected edge.
    plane.begin(selection=oval)
    plane.paint(39,4,0xFF0000FF,once=True)
    assert not plane.pending_count()
    for _ in range(3):
        plane.paint(38,36,0xFF0000FF,once=True)
    assert plane.commit() and plane.sample(38,36) == 0xFF000080
    plane.begin(selection=oval)
    plane.paint(38,36,0,erase=True,once=True)
    assert plane.commit() and plane.sample(38,36) == 0xFF000040
    plane.begin(alpha_locked=True,selection=oval)
    plane.paint(38,36,0x0000FFFF)
    assert plane.commit() and plane.sample(38,36) == 0x7F008040


def feathered_fill() raises:
    var plane = PixelPlane(193,72,24*TILE_BYTES)
    var box = PixelMarquee(64,0,128,72,False,False,2)
    assert box.coverage(62,10) == 51 and box.coverage(63,10) == 102
    assert box.coverage(64,10) == 153 and box.coverage(64,0) == 92
    assert box.local(62,4).coverage(1,6) == 102
    assert box.uniform(66,2,126,70) == 255
    assert box.uniform(0,0,62,72) == 0
    assert box.uniform(0,0,64,64) == -1
    for inverted in [False,True]:
        box.inverted = inverted
        plane.begin(selection=box)
        assert plane.may_paint(TileBounds(0,0,64,64))
        assert plane.may_paint(TileBounds(64,0,128,64))
        assert plane.may_paint(TileBounds(128,0,192,64))
        assert plane.may_paint(TileBounds(66,2,126,70)) != inverted
        var fill = PixelFlood(plane,63,10,0x123456FF)
        while not fill.advance(plane,3):
            pass
        assert plane.commit()
        for y in range(72):
            for x in range(193):
                assert Int(plane.sample(x,y) & 255) == Int(box.coverage(x,y))
        assert plane.undo()

    # At maximum radius even a single layer corner contributes across
    # the seam. The remaining filter window lies outside the layer.
    var edge = PixelMarquee(0,0,65,65,False,False,64)
    assert edge.coverage(0,0) == 65 and edge.coverage(64,64) == 65
    assert edge.coverage(128,64) == 1 and edge.coverage(129,64) == 0
    assert edge.uniform(128,64,193,72) == -1
    edge.inverted = True
    assert edge.coverage(128,64) == 254 and edge.coverage(129,64) == 255

    # Independent midpoint integration of vertical chords, including
    # windows spanning both axes and narrow ellipses near tile seams.
    for height in [1.5,17.0,39.0]:
        var oval = PixelMarquee(48.25,30.5-height,80.75,30.5+height,True,False,8)
        for x in [40,48,57,64,71,80]:
            for y in [0,21,30,36,46,68]:
                var total = 0.0
                for i in range(4096):
                    var dx = (Float64(x-8)+(Float64(i)+0.5)*17/4096-64.5)/16.25
                    var half = height*sqrt(max(0.0,1-dx*dx))
                    total += max(0.0,min(Float64(y+9),30.5+half)-max(Float64(y-8),30.5-half))
                var expected = Int(total*255/(4096*17)+0.5)
                var actual = Int(oval.coverage(x,y))
                assert abs(expected-actual) <= 1
                assert actual == Int(oval.coverage(128-x,y))
                oval.inverted = True
                assert actual+Int(oval.coverage(x,y)) == 255
                oval.inverted = False


def channel_rows() raises:
    # Exercise all 129 rows of the widest box filter, unaligned tile edges,
    # missing tiles and the scalar fallback on either side of its cutoffs.
    for base in [False,True]:
        var data = PixelChannel(205,161,base)
        for y in range(161):
            data.add(0,y,~UInt64(0))
            data.add(64,y,UInt64(0x842198740128624A) ^ UInt64(y))
            data.add(192,y,UInt64(1) << UInt64(y%13))
        var mask = PixelMarquee.from_channel(data^,-14,19)
        var box = PixelMarquee(54.25,19,90.22,735,False,False,0)
        for compound in [False,True]:
            var current = box.combined(mask,ADD) if compound else mask
            current.inverted = compound
            for r in [0,1,16,64,65]:
                current.feather = r
                for y in [0,19,99,179,184]:
                    for x in [-36,19,91,151]:
                        for n in [7,8,43,64]:
                            var row = MaskRow(23)
                            var level = current.row(x,y,n,row)
                            for i in range(n):
                                var value = level if level >= 0 else Int(row[i])
                                assert value == Int(current.coverage(x+i,y))


def compare_rows() raises:
    # Match individual paint calls even at partial opacity, with a partial
    # final tile, preserved hidden RGB, and barely visible source alpha.
    for locked in [False,True]:
        for source in [UInt32(0xE16ABA01),UInt32(0x617DB483),UInt32(0x7640FEFF)]:
            var a = PixelPlane(83,35,8*TILE_BYTES)
            var b = PixelPlane(83,35,8*TILE_BYTES)
            a.begin()
            b.begin()
            for y in range(35):
                for x in range(83):
                    var color = UInt32(0x90827300) | UInt32((x+y*19)%256)
                    a.put(x,y,color)
                    b.put(x,y,color)
            assert a.commit() and b.commit()
            var oval = PixelMarquee(32.25,-5,86.8,39,True,False,11)
            a.begin(alpha_locked=locked,selection=oval)
            b.begin(alpha_locked=locked,selection=oval)
            var fill = PixelFlood(a,66,16,source,255)
            while not fill.advance(a,1):
                pass
            var scratch = List[UInt32](length=64,fill=0)
            for y in range(35):
                for x in range(83):
                    b.paint(x,y,source)
                    assert a.sample(x,y) == b.sample(x,y)
            b.cancel()
            b.begin(alpha_locked=locked,selection=oval)
            for y in range(35):
                b.paint_row_once(0,y,~UInt64(0),source,scratch)
                b.paint_row_once(64,y,(UInt64(1)<<19)-1,source,scratch)
                for x in range(83):
                    assert a.sample(x,y) == b.sample(x,y)
            assert a.commit() == b.commit()


def color_mask() raises:
    var plane = PixelPlane(131,73,12*TILE_BYTES)
    plane.begin()
    for y in range(73):
        for x in range(131):
            # Similar red on both sides of a wall. Partial alpha halves
            # the visible difference. This delta lies between 3 and 4.
            if x == 64:
                plane.put(x,y,0xFFFFFF80)
            elif x%3 == 0:
                plane.put(x,y,0xF8000080)
            else:
                plane.put(x,y,0xFF000080)
    assert plane.commit()
    var search = ColorSelection(plane,1,0,False,4)
    assert not search.advance(plane,0)
    while not search.advance(plane,17):
        pass
    var global_mask = search^.finish(-7,3)
    var adjacent = ColorSelection(plane,1,0,True,4)
    while not adjacent.advance(plane,3):
        pass
    var left = adjacent^.finish(-7,3)
    var right = global_mask.combined(left,SUBTRACT)
    assert right.local(-7,3).local(7,-3) == right
    assert right.part(1) == left
    assert not right.coverage(56,4) and right.coverage(58,4) == 255
    assert not global_mask.coverage(57,4) and global_mask.coverage(56,4) == 255
    var shape = PixelMarquee(-7,3,57,76,False,False)
    var joined = shape.combined(right.part(0),ADD)
    assert joined.coverage(58,4) == 255 and not joined.coverage(57,4)
    var near = ColorSelection(plane,1,0,False,3)
    assert near.advance(plane,1000)
    var strict = near^.finish(0,0)
    assert not strict.coverage(3,0) and strict.coverage(4,0) == 255
    assert plane.undo() and plane.tile_count() == 0
    for radius in [0,1,7,64]:
        global_mask.feather = radius
        var size = (2*radius+1)*(2*radius+1)
        for y in range(-5,85,7):
            for x in range(-20,140,43):
                var values = MaskRow(0)
                var level = global_mask.row(x,y,64,values)
                for i in range(64):
                    var lo = max(x+i-radius,-7)
                    var hi = min(x+i+radius+1,124)
                    var w = max(0,hi-lo)-Int(lo <= 57 < hi)
                    var h = max(0,min(y+radius+1,76)-max(y-radius,3))
                    var expected = (255*w*h+size//2)//size
                    assert Int(global_mask.coverage(x+i,y)) == expected
                    assert (level if level >= 0 else Int(values[i])) == expected
    plane.begin(selection=right.local(-7,3))
    plane.paint(63,0,0xFF00FFFF)
    plane.paint(65,0,0xFF00FFFF)
    assert plane.commit() and not plane.sample(63,0) and plane.sample(65,0) == 0xFF00FFFF
    assert not plane._selection.active()
    plane.begin(selection=global_mask)
    plane.cancel()
    assert not plane._selection.active()


def sparse_color() raises:
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,3*TILE_BYTES)
    var empty = ColorSelection(plane,1,1,True)
    assert empty.ready()
    var full = empty^.finish(0,0)
    assert full.channel_tiles() == 0 and full.uniform(0,0,MAX_SIDE,MAX_SIDE) == 255
    plane.begin()
    plane.put(64,63,0x12345600)
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0xABCDEFFF)
    assert plane.commit()
    var search = ColorSelection(plane,64,63,False)
    assert not search.advance(plane,127) and search.advance(plane,1)
    var holes = search^.finish(0,0)
    assert holes.channel_tiles() == 1 and holes.coverage(64,63) == 255
    assert not holes.coverage(MAX_SIDE-1,MAX_SIDE-1) and not holes.coverage(MAX_SIDE,0)
    assert holes.uniform(0,0,MAX_SIDE,MAX_SIDE) == -1
    holes.inverted = True
    assert holes.coverage(MAX_SIDE-1,MAX_SIDE-1) == 255 and not holes.coverage(0,0)
    plane.begin(selection=holes)
    assert plane.may_paint(TileBounds(MAX_SIDE-64,MAX_SIDE-64,MAX_SIDE,MAX_SIDE))
    assert not plane.may_paint(TileBounds(0,0,64,64))
    plane.cancel()
    var stopped = False
    var job = ColorSelection(plane,0,0,True,limit=1)
    try:
        _ = job.advance(plane,256)
    except:
        stopped = True
    assert stopped and not job.ready() and plane.tile_count() == 2 and not plane.pending_count()
    var unfinished = ColorSelection(plane,0,0,False)
    stopped = False
    try:
        _ = unfinished^.finish(0,0)
    except:
        stopped = True
    assert stopped
    var data = PixelChannel(MAX_SIDE,64,False)
    for i in range(MAX_CHANNEL_TILES):
        data.add(64*i,0,1)
    var large = PixelMarquee.from_channel(data^,0,0)
    holes.inverted = False
    stopped = False
    try:
        _ = large.combined(holes,ADD)
    except:
        stopped = True
    assert stopped and large.channel_tiles() == MAX_CHANNEL_TILES


def source_alpha(x: Int, y: Int) -> Int:
    if x < 0 or y < 0 or x >= 133 or y >= 129:
        return 0
    if x < 64:
        return 255
    if x >= 128:
        return 0 if y < 128 else 1
    if y%64 == 0:
        return 255
    if y%64 == 63:
        return 0 if x%2 else 255
    return (x+61*y)%256


def fractional_columns() raises:
    # A nearly full tile stresses lane sums and the wider horizontal
    # reduction. Test every misalignment and a two-pixel final tile.
    var data = PixelChannel(194,130,False)
    var samples = List[UInt32](length=64,fill=254)
    for y in range(130):
        for x in range(0,194,64):
            data.add_alpha(x,y,samples)
    var mask = PixelMarquee.from_channel(data^,0,0)
    for radius in [1,7,8,15,16,31,32,63,64]:
        mask.feather = radius
        var size = (2*radius+1)*(2*radius+1)
        for y in [0,64,129]:
            var h = min(y+1+radius,130)-max(y-radius,0)
            for shift in range(16):
                for x in [shift,shift+128]:
                    var row = MaskRow(0)
                    var level = mask.row(x,y,64,row)
                    for i in range(64):
                        var w = min(x+i+1+radius,194)-max(x+i-radius,0)
                        var expected = (254*h*max(0,w)+size//2)//size
                        assert Int(mask.coverage(x+i,y)) == expected
                        assert (level if level >= 0 else Int(row[i])) == expected


def alpha_mask() raises:
    var layer = PixelPlane(133,129,32*TILE_BYTES)
    layer.begin()
    for y in range(layer.height):
        for x in range(layer.width):
            layer.put(x,y,0xAABBCC00 | UInt32(source_alpha(x,y)))
    assert layer.commit()
    var search = ColorSelection(layer)
    assert not search.advance(layer,0)
    while not search.advance(layer,7):
        pass
    var mask = search^.finish(-7,9)
    # Four binary, three soft tiles. The other two have only hidden RGB.
    assert mask.channel_tiles() == 7 and mask.channel_units() == 28
    assert mask.uniform(-7,9,57,137) == 255
    assert mask.uniform(57,9,121,73) == -1
    assert mask.uniform(121,9,126,137) == 0
    assert mask.uniform(121,137,126,138) == -1
    var local = mask.local(-7,9)
    for y in range(-1,130):
        for x in range(-1,134):
            assert Int(local.coverage(x,y)) == source_alpha(x,y)
    assert layer.undo()
    # The selection stays on the page after a change to the source.
    for radius in [0,1,7,64,65]:
        mask.feather = radius
        var area = (radius*2+1)*(radius*2+1)
        for y in [-2,63,127]:
            for x in [-4,49,103]:
                var row = MaskRow(0)
                var level = mask.row(x-7,y+9,64,row)
                for i in range(64):
                    var a = 0
                    for v in range(max(0,y-radius),min(129,y+1+radius)):
                        for u in range(max(0,x+i-radius),min(133,x+i+1+radius)):
                            a += source_alpha(u,v)
                    var expected = (a+area//2)//area
                    assert Int(mask.coverage(x+i-7,y+9)) == expected
                    assert (level if level >= 0 else Int(row[i])) == expected
    mask.feather = 0
    var box = PixelMarquee(50,10,130,90,False,False)
    var diff = box.combined(mask,SUBTRACT)
    var joined = box.combined(mask,ADD)
    var overlap = box.combined(mask,INTERSECT)
    for y in range(0,129,7):
        for x in range(133):
            var a = source_alpha(x,y)
            var b = Int(box.coverage(x-7,y+9))
            assert Int(diff.coverage(x-7,y+9)) == max(0,b-a)
            assert Int(joined.coverage(x-7,y+9)) == max(a,b)
            assert Int(overlap.coverage(x-7,y+9)) == min(a,b)
    var plane = PixelPlane(MAX_SIDE,MAX_SIDE,8*TILE_BYTES)
    plane.begin()
    plane.put(MAX_SIDE-1,MAX_SIDE-1,0xFFFFFF80)
    assert plane.commit()
    var sparse = ColorSelection(plane)
    assert sparse.advance(plane,64)
    var tail = sparse^.finish(0,0)
    assert tail.channel_tiles() == 1 and tail.coverage(MAX_SIDE-1,MAX_SIDE-1) == 128
    tail.inverted = True
    assert tail.coverage(MAX_SIDE-1,MAX_SIDE-1) == 127 and tail.coverage(0,0) == 255
    var data = PixelChannel(MAX_SIDE,64,False)
    var pixels = List[UInt32](length=64,fill=128)
    for i in range(MAX_CHANNEL_TILES//8):
        data.add_alpha(i*64,0,pixels)
    var stopped = False
    try:
        data.add_alpha(MAX_CHANNEL_TILES//8*64,0,pixels)
    except:
        stopped = True
    assert stopped
    var full = PixelMarquee.from_channel(data^,0,0)
    assert full.channel_units() == MAX_CHANNEL_TILES and full.coverage(0,0) == 128
    stopped = False
    try:
        _ = full.combined(mask,ADD)
    except:
        stopped = True
    assert stopped and full.coverage(MAX_CHANNEL_TILES//8*64,0) == 0


def patterns() raises:
    var colors = [UInt32(0xEA7413FF),UInt32(0x2244FF00),UInt32(0x0099CC7F),
                  UInt32(0x20804030),UInt32(0xFFF088FF),UInt32(0x58122500)]
    var source = PixelPlane(300,256,40*TILE_BYTES)
    source.begin()
    for i in range(6):
        source.put(63+i%3,63+i//3,colors[i])
    assert source.commit()
    var largest = PixelPattern(source,PixelMarquee(0,0,256,256,False,False))
    assert largest.width()*largest.height()*4 == 262144
    for box in [PixelMarquee.all(),PixelMarquee(-1,0,1,1,False,False),PixelMarquee(0,0,257,1,False,False),
                PixelMarquee(63,63,66,65,True,False),PixelMarquee(63,63,66,65,False,True),
                PixelMarquee(63,63,66,65,False,False,1),PixelMarquee(64,63,65,64,False,False)]:
        var refused = False
        try:
            _ = PixelPattern(source,box)
        except:
            refused = True
        assert refused
    var stamp = PixelPattern(source,PixelMarquee(63.2,63,65.4,65,False,False))
    assert source.undo() and not source.tile_count()
    assert stamp.width() == 3 and stamp.height() == 2
    for locked in [False,True]:
        for strength in [1,127,255]:
            var a = PixelPlane(131,6,16*TILE_BYTES)
            var b = PixelPlane(131,6,16*TILE_BYTES)
            a.begin()
            b.begin()
            for y in range(6):
                for x in range(131):
                    var old = UInt32(0x83A3CE00) | UInt32(0 if x == 65 and y < 4 else 187)
                    a.put(x,y,old)
                    b.put(x,y,old)
            assert a.commit() and b.commit()
            var box = PixelMarquee(0,0,131,6,False,False,2)
            a.begin(alpha_locked=locked,selection=box)
            b.begin(alpha_locked=locked)
            var fill = PixelFlood(a,63,3,UInt32(strength),255,pattern=stamp)
            while not fill.advance(a,1):
                pass
            for y in range(6):
                for x in range(131):
                    var src = colors[(y%2)*3+x%3]
                    var alpha = Int(Float64(Int(src & 255)*strength*Int(box.coverage(x,y)))/65025.0+0.5)
                    b.paint(x,y,(src & 0xFFFFFF00) | UInt32(alpha))
                    assert a.sample(x,y) == b.sample(x,y)
            assert a.commit() == b.commit()
            if a.can_undo():
                assert a.undo() and a.redo()
    # Matching the solid color never suppresses a patterned fill.
    var plane = PixelPlane(130,1,16*TILE_BYTES)
    plane.begin()
    for x in range(130):
        plane.put(x,0,UInt32(0xFFFFFFFF if x != 100 else 0x222222FF))
    assert plane.commit()
    plane.begin()
    var flood = PixelFlood(plane,1,0,0xFFFFFFFF,pattern=stamp)
    while not flood.advance(plane,1):
        pass
    assert plane.sample(0,0) == colors[0] and plane.sample(1,0) == 0xFFFFFFFF
    assert plane.sample(99,0) == colors[0] and plane.sample(102,0) == 0xFFFFFFFF
    assert plane.commit() and plane.undo()
    plane.begin()
    var limited = PixelFlood(plane,2,0,255,limit=1,pattern=stamp)
    var failed = False
    try:
        _ = limited.advance(plane,8)
    except:
        failed = True
    assert failed and not plane.pending_count() and plane.redo() and plane.sample(99,0) == colors[0]


def main() raises:
    patterns()
    for rows in [1,7,64,1024]:
        reference(131,139,rows)
        reference(64,64,rows)
        reference(1,129,rows)
        reference(129,1,rows)
    limits()
    color_mask()
    sparse_color()
    selected_fill()
    feathered_fill()
    fractional_columns()
    alpha_mask()
    channel_rows()
    compare_rows()
    threshold()
    print("Patterns, contiguous fill and selection, sparse color and alpha masks, tolerance, locked alpha, memory limits and undo passed")
