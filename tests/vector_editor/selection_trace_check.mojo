"""Check traces against actual composed coverage and sparse page extremes."""
from moxi.pixel_channel import LIMIT, PixelChannel
from moxi.pixel_lasso import PixelVertex
from moxi.pixel_marquee import PixelMarquee, ADD, SUBTRACT, INTERSECT
from moxi_vector.bezier import BezierPath
from moxi_vector.selection_trace import SelectionTrace
from moxi_vector.studio import measure_curve


def filled(path: BezierPath, x: Int, y: Int) -> Bool:
    var on = False
    for i in range(path.count()):
        var a = path._knots[i]
        var b = path._knots[path.next_index(i)]
        if Int(a.x) > x and (Int(a.y) > y) != (Int(b.y) > y):
            on = not on
    return on


def compare(region: PixelMarquee, threshold: Int) raises:
    var scan = SelectionTrace(region,135,79,threshold)
    assert not scan.advance(0)
    var expected = 0
    for y in range(79):
        for x in range(135):
            expected += Int(Int(region.coverage(x,y)) >= threshold)
    while not scan.advance(7):
        pass
    assert scan.advance(0)
    if not expected:
        var refused = False
        try:
            _ = scan^.finish()
        except:
            refused = True
        assert refused
        return
    var path = scan^.finish()
    _ = measure_curve(path,1,True)
    for y in range(79):
        for x in range(135):
            assert filled(path,x,y) == (Int(region.coverage(x,y)) >= threshold)


def large(full: Bool) raises:
    var data = PixelChannel(LIMIT,LIMIT,full)
    data.add(64,77,UInt64(1)<<19)
    data.add(LIMIT-64,LIMIT-2,UInt64(1)<<60)
    var region = PixelMarquee.from_channel(data^,0,0)
    var scan = SelectionTrace(region,LIMIT,LIMIT)
    assert scan.advance(1024)
    var path = scan^.finish()
    assert path.count() == (12 if full else 8)
    assert filled(path,83,77) != full and filled(path,LIMIT-4,LIMIT-2) != full
    assert filled(path,LIMIT-1,LIMIT-1) == full and filled(path,0,0) == full


def shifted(offset: Int, radius: Int, exception: Bool) raises:
    var data = PixelChannel(LIMIT,LIMIT,True)
    if exception:
        data.add(64,77,UInt64(1)<<19)
    var region = PixelMarquee.from_channel(data^,offset,-offset,radius)
    if not exception:
        region = region.combined(PixelMarquee(-10,-10,-5,-5,True,False),SUBTRACT)
    var scan = SelectionTrace(region,LIMIT,LIMIT)
    assert scan.advance(4096)
    var path = scan^.finish()
    var xs: List[Int] = [0,1,83+offset,LIMIT-2,LIMIT-1]
    var ys: List[Int] = [0,1,77-offset,LIMIT-2,LIMIT-1]
    for x in xs:
        for y in ys:
            assert filled(path,x,y) == (Int(region.coverage(x,y)) >= 128)


def main() raises:
    for offset in range(-1,2,2):
        shifted(offset,0,False)
        shifted(offset,0,True)
        shifted(offset,3,True)
    large(False)
    large(True)
    var edge = Float64(LIMIT)
    var rim = PixelMarquee(1.25,2.75,edge-1.25,edge-2.75,False,False)
    var hole = PixelMarquee(3,5,edge-3,edge-5,False,False)
    var big = SelectionTrace(rim.combined(hole,SUBTRACT),LIMIT,LIMIT)
    assert big.advance(128)
    var frame = big^.finish()
    assert frame.count() == 8
    assert not filled(frame,1,2) and filled(frame,1,3)
    assert not filled(frame,3,5) and filled(frame,LIMIT-2,LIMIT-4)
    assert not filled(frame,LIMIT-1,LIMIT-4) and not filled(frame,LIMIT-2,LIMIT-3)
    for invalid in range(0,257,256):
        var rejected = False
        try:
            _ = SelectionTrace(rim,1,1,invalid)
        except:
            rejected = True
        assert rejected
    var channel = PixelChannel(80,45,False)
    var row = List[UInt32](length=64,fill=0)
    row[0] = 1
    row[1] = 127
    row[2] = 128
    row[3] = 255
    row[63] = 245
    channel.add_alpha(0,4,row)
    channel.add_alpha(64,4,row)
    var alpha = PixelMarquee.from_channel(channel^,3,4)
    var points = List[PixelVertex]()
    points.append(PixelVertex(-8,30))
    points.append(PixelVertex(80,4))
    points.append(PixelVertex(123,72))
    var poly = PixelMarquee.polygon(points)
    var square = PixelMarquee(10.25,-1.25,119.75,60.5,False,False)
    var oval = PixelMarquee(14.25,9.75,132,70,True,False)
    var mixed = square.combined(oval,SUBTRACT)
    mixed.inverted = True
    mixed = mixed.combined(poly,INTERSECT).combined(alpha,ADD)
    mixed.feather = 2
    for threshold in range(1,256,127):
        compare(alpha,threshold)
        compare(oval,threshold)
        compare(square,threshold)
        compare(square.combined(PixelMarquee(12,8.5,90.75,77,False,False),SUBTRACT),threshold)
        compare(mixed,threshold)
    square.feather = 3
    compare(square,128)
    alpha.feather = 3
    compare(alpha,255)
    compare(alpha,1)
    var unfinished = SelectionTrace(oval,135,79)
    assert not unfinished.advance(1)
    var failed = False
    try:
        _ = unfinished^.finish()
    except:
        failed = True
    assert failed
    print("Passed fractional thresholds, inverted composition, feathered paths and sparse million-square pages")
