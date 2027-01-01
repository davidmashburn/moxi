"""Independent ascending full scan versus bounded, reverse indexed snapping.

mojo run -I src tests/vector_editor/snap_check.mojo --large
Run --large for one-million-mark sparse/dense plus one-million-point stress.
"""
from std.collections import List
from std.ffi import external_call
from std.math import isfinite
from std.sys import argv, size_of
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex, InkSample
from moxi_vector.rulers import GuideAction, Rulers, MAX_GUIDES
from moxi_vector.grid import DrawingGrid, GRID_LINES
from moxi_vector.visibility import InkBounds
from moxi_vector.bezier import BezierPath, BezierKnot
from moxi_vector.studio import Studio, Mark, Layer, LayerStyle, MAX_PATH_KNOTS
from moxi_vector.visibility import BOUNDS_PAGE, VISIBILITY_BLOCK, PaintVisibility, ink_bounds
from moxi_vector.snap import SnapCursor, SnapTargets, SnapResult, SnapKind, SnapState


def ticks() -> Int:
    return external_call["clock",Int]()


def offer(mut best: SnapResult, x: Float64, y: Float64, qx: Float64, qy: Float64,
          radius2: Float64, slot: Int, node: Int, kind: SnapKind, layer: Int, position: Int):
    if not isfinite(x) or not isfinite(y):
        return
    var distance = (x-qx)*(x-qx)+(y-qy)*(y-qy)
    if distance>radius2:
        return
    var win = not best.found or distance<best.distance_squared
    if best.found and distance == best.distance_squared:
        if layer != best.layer:
            win = True  # Ascending paint order visits higher layers later.
        elif position != best.paint_position:
            win = position>best.paint_position
        elif kind != best.kind:
            win = kind.value<best.kind.value
        else:
            win = node<best.node
    if win:
        best = SnapResult(True,True,False,slot,node,kind,layer,position,x,y,distance)


def oracle(studio: Studio, x: Float64, y: Float64, zoom: Float64 = 1,
           tolerance_px: Float64 = 10, layer: Int = -1, include_locked: Bool = False,
           targets: SnapTargets = SnapTargets.BOTH, exclude_slot: Int = -1,
           exclude_node: Int = -1) -> SnapResult:
    var radius2 = (tolerance_px/zoom)*(tolerance_px/zoom)
    var best = SnapResult(False,True,False,-1,-1,SnapKind.NONE,-1,-1,x,y,radius2)
    for rank in range(len(studio.layers)):
        var li = studio.order.at(rank)
        ref current = studio.layers[li]
        if (layer>=0 and li != layer) or not current.style.visible or current.style.opacity<=0:
            continue
        if current.style.locked and not include_locked:
            continue
        for position in range(len(current.slots)):
            var slot = current.slots[position]
            ref mark = studio.marks[slot]
            if mark.hidden or mark.layer != li or (mark.color&255) == 0:
                continue
            if slot == exclude_slot and exclude_node<0:
                continue
            var delta = studio.offset(slot)
            if (targets.value&1) != 0:
                var count = len(mark.points) if mark.curve<0 else studio.curves[Int(mark.curve)].count()
                for node in range(count):
                    if slot == exclude_slot and node == exclude_node:
                        continue
                    var px: Float64
                    var py: Float64
                    if mark.curve<0:
                        px = mark.points[node].x
                        py = mark.points[node].y
                    else:
                        var knot = studio.curves[Int(mark.curve)]._knots[node]
                        px = knot.x
                        py = knot.y
                    offer(best,px+delta.x,py+delta.y,x,y,radius2,slot,node,SnapKind.ANCHOR,li,position)
            if (targets.value&2) != 0:
                var box = studio.bounds(slot)
                if box.valid():
                    offer(best,(box.x0+box.x1)/2,(box.y0+box.y1)/2,x,y,radius2,
                          slot,-1,SnapKind.CENTER,li,position)
    return best


def same(a: SnapResult, b: SnapResult) raises:
    assert_true(a.complete and b.complete and not a.stale and not b.stale)
    assert_equal(a.found,b.found)
    if a.found:
        assert_equal(a.slot,b.slot)
        assert_equal(a.node,b.node)
        assert_true(a.kind == b.kind)
        assert_equal(a.layer,b.layer)
        assert_equal(a.paint_position,b.paint_position)
        assert_equal(a.x,b.x)
        assert_equal(a.y,b.y)
        assert_equal(a.distance_squared,b.distance_squared)


def finish(mut cursor: SnapCursor, studio: Studio, budget: Int = 31) raises -> SnapResult:
    var calls = 0
    while not cursor.advance(studio,budget):
        assert_true(cursor.work_last<=budget)
        calls += 1
        assert_true(calls<2000000)
    assert_true(cursor.work_last<=budget)
    return cursor.result()


def add_point(mut studio: Studio, x: Float64, y: Float64, width: Float64 = 2,
              layer: Int = 0, color: UInt32 = 0x102030FF):
    var points = List[InkVertex]()
    points.append(InkVertex(x,y,width))
    studio.append_mark(Mark(points^,color,layer))


def check_query(studio: Studio, x: Float64, y: Float64, zoom: Float64 = 1,
                tolerance_px: Float64 = 10, layer: Int = -1, locked: Bool = False,
                targets: SnapTargets = SnapTargets.BOTH, exclude_slot: Int = -1,
                exclude_node: Int = -1) raises:
    var expected = oracle(studio,x,y,zoom,tolerance_px,layer,locked,targets,exclude_slot,exclude_node)
    var indexed = SnapCursor(studio,x,y,zoom,tolerance_px,layer,locked,targets,exclude_slot,exclude_node)
    same(finish(indexed,studio,3),expected)
    # A three-unit burst cannot batch any nonempty row. A larger burst
    # must make the same choices and consume exactly the same total work.
    var batch = SnapCursor(studio,x,y,zoom,tolerance_px,layer,locked,targets,exclude_slot,exclude_node)
    same(finish(batch,studio,512),expected)
    assert_equal(batch.work_total,indexed.work_total)
    assert_equal(batch.anchors_tested,indexed.anchors_tested)
    assert_equal(batch.rows_done,indexed.rows_done)
    var full = SnapCursor(studio,x,y,zoom,tolerance_px,layer,locked,targets,exclude_slot,exclude_node,indexed=False)
    same(finish(full,studio,7),expected)


def edge_contracts() raises:
    # Filled polygons have tight bounds, unlike the outset for pressure strokes.
    # Subtracting an anchor just outside the search box can round back onto
    # the radius. The index must agree with the final squared distance test.
    for axis in range(2):
        for sign in range(-1,2,2):
            for tiny in range(2):
                var scale = Float64(sign)
                var near = scale*(1e-180 if tiny else 1e-17)
                var query = 0.0 if tiny else -scale
                var radius = 0.0 if tiny else 1.0
                var studio = Studio()
                var points = List[InkVertex]()
                points.append(InkVertex(0 if axis else near,near if axis else 0,0))
                points.append(InkVertex(0 if axis else scale,scale if axis else 0,0))
                points.append(InkVertex(scale,scale,0))
                studio.append_mark(Mark(points^,0xAABBCCFF,filled=True))
                assert_equal(studio.layers[0].visibility.count(),1)
                var x = 0.0 if axis else query
                var y = query if axis else 0.0
                var expected = oracle(studio,x,y,tolerance_px=radius)
                assert_true(expected.found and expected.node == 0)
                check_query(studio,x,y,tolerance_px=radius)
                # The expanded box may admit candidates, never widen the hit.
                check_query(studio,x-scale*1e-15,y-scale*1e-15,tolerance_px=radius)
                assert_true(not oracle(studio,x-scale*1e-15,y-scale*1e-15,
                                       tolerance_px=radius).found)
    var book = Studio()
    book.layers.append(Layer(LayerStyle(True,False,100)))
    add_point(book,-1,0)
    add_point(book,1,0,layer=1)
    assert_true(book.move_layer(0,1))
    assert_equal(oracle(book,0,0).slot,0)
    check_query(book,0,0)
    book.undo()
    assert_equal(oracle(book,0,0).slot,1)
    check_query(book,0,0)
    print("Snap tolerance rounding and reordered layer ties passed")


def exact_contracts() raises:
    var studio = Studio()
    assert_true(studio.change_layer(1,LayerStyle(True,False,100)))
    add_point(studio,0,0,layer=1)
    add_point(studio,0,0)
    var ends = List[InkVertex]()
    ends.append(InkVertex(-1,0,2))
    ends.append(InkVertex(1,0,2))
    studio.append_mark(Mark(ends^,0xAABBCCFF))
    # Topmost center wins even over an exact anchor on the row below.
    assert_true(studio.move_layer(0,1))
    var middle = SnapCursor(studio,0,0,1)
    var hit = finish(middle,studio,1)
    same(hit,oracle(studio,0,0))
    assert_true(hit.slot == 2 and hit.kind == SnapKind.CENTER)
    assert_equal(middle.rows_done,1)
    # The first node wins even if its nonzero offset squares to zero.
    var nodes = List[InkVertex]()
    nodes.append(InkVertex(1e-180,0,2))
    nodes.append(InkVertex(0,0,2))
    nodes.append(InkVertex(0,0,2))
    studio.append_mark(Mark(nodes^,0xAABBCCFF))
    add_point(studio,0,0,color=0xABCDEF00)
    for cache in range(3):
        if cache == 1:
            studio.layers[0].visibility.use_blocks = False
        elif cache == 2:
            studio.layers[0].visibility.release()
        for skip in range(-1,1):
            var omit = -1 if skip<0 else 3
            var cursor = SnapCursor(studio,0,0,1,0,exclude_slot=omit,exclude_node=skip)
            var result = finish(cursor,studio,1)
            same(result,oracle(studio,0,0,tolerance_px=0,exclude_slot=omit,exclude_node=skip))
            assert_true(result.slot == 3 and result.node == skip+1)
            assert_equal(cursor.anchors_tested,skip+2)
            assert_equal(cursor.rows_done,2)
            assert_true(cursor.advance(studio,1) and cursor.work_last == 0)
        check_query(studio,0,0,exclude_slot=3)
        check_query(studio,0,0,targets=SnapTargets.CENTERS)
    var old = SnapCursor(studio,0,0,1)
    _ = finish(old,studio,1)
    assert_true(studio.move_layer(1,1))
    assert_true(old.advance(studio,1) and old.result().stale)
    check_query(studio,0,0)
    print("Completed exact snaps in tie order across cache modes and stale edits")


def page_contracts() raises:
    var studio = Studio()
    add_point(studio,0,0)
    for _ in range(3*BOUNDS_PAGE-1):
        add_point(studio,500,500)
    var scan = SnapCursor(studio,1,1,1)
    # Enter the layer, reject two complete pages, then yield just
    # before the first block of the remaining page.
    assert_true(not scan.advance(studio,4))
    assert_equal(scan.pages_tested,3)
    assert_equal(scan.rows_done,2*BOUNDS_PAGE)
    assert_equal(scan.blocks_tested,0)
    same(finish(scan,studio,1),oracle(studio,1,1))
    assert_equal(scan.pages_tested,3)
    assert_equal(scan.blocks_tested,BOUNDS_PAGE//VISIBILITY_BLOCK)
    assert_equal(scan.rows_done,3*BOUNDS_PAGE)
    check_query(studio,1,1)
    var moved = 2*BOUNDS_PAGE
    assert_true(studio.move_marks([moved],-499,-499))
    check_query(studio,1,1)
    studio.undo()
    check_query(studio,1,1)
    var old = SnapCursor(studio,1,1,1)
    assert_true(not old.advance(studio,2))
    studio.layers[0].visibility.truncate(BOUNDS_PAGE+1)
    assert_true(old.advance(studio,1) and old.result().stale)
    check_query(studio,1,1)


def batch_contracts() raises:
    var studio = Studio()
    for n in range(1,25):
        var points = List[InkVertex]()
        for i in range(n):
            points.append(InkVertex(Float64(i+1),Float64(n),2))
        studio.append_mark(Mark(points^,0xAABBCCFF))
    for k in range(3):
        # Early exit in the middle, excluded anchor, or no exact hit.
        var x = 9.0 if k<2 else 9.25
        var skip = -1 if k == 0 else 23
        var expected = oracle(studio,x,24,exclude_slot=skip,exclude_node=8)
        var single = SnapCursor(studio,x,24,1,exclude_slot=skip,exclude_node=8)
        same(finish(single,studio,1),expected)
        for budget in range(2,74):
            var scan = SnapCursor(studio,x,24,1,exclude_slot=skip,exclude_node=8)
            same(finish(scan,studio,budget),expected)
            assert_equal(scan.work_total,single.work_total)
            assert_equal(scan.anchors_tested,single.anchors_tested)
            assert_equal(scan.rows_done,single.rows_done)
    print("Batched snap costs and winners matched single steps at every burst boundary")


def closer_contracts() raises:
    var studio = Studio()
    add_point(studio,0,-.5)
    for _ in range(4096):
        add_point(studio,8,0)
    add_point(studio,1,0)
    for blocks in range(2):
        studio.layers[0].visibility.use_blocks = Bool(blocks)
        var cursor = SnapCursor(studio,0,0,1)
        var result = finish(cursor,studio,1)
        same(result,oracle(studio,0,0))
        assert_equal(result.slot,0)
        assert_equal(cursor.marks_tested,2)
        if blocks:
            assert_true(cursor.bounds_tested<512)
    # A candidate in an uncached tail must also narrow cached blocks.
    studio.layers[0].visibility.release()
    for i in range(len(studio.marks)-1):
        assert_true(studio.layers[0].visibility.append(studio.bounds(i)))
    var tail = SnapCursor(studio,0,0,1)
    same(finish(tail,studio),oracle(studio,0,0))
    assert_equal(tail.fallback_rows,1)
    assert_equal(tail.marks_tested,2)
    print("Closer nonzero snaps preserved through block, row and partial index pruning")


def contracts() raises:
    var studio = Studio()
    check_query(studio,0,0)
    add_point(studio,-1,0)
    add_point(studio,1,0)
    var tie = SnapCursor(studio,0,0,1,1,targets=SnapTargets.ANCHORS)
    assert_true(not tie.result().complete and not tie.result().found)
    assert_true(not tie.advance(studio,0))
    assert_true(not tie.advance(studio,-1))
    assert_equal(tie.work_last,0)
    var hit = finish(tie,studio,1)
    assert_equal(hit.slot,1)
    check_query(studio,0,0,1,1)
    check_query(studio,0,0,2,1)
    check_query(studio,1,0,1,0)
    check_query(studio,1,0,1,10,exclude_slot=1)
    check_query(studio,1,0,1,10,targets=SnapTargets.ANCHORS,exclude_slot=1,exclude_node=0)
    studio.layers.append(Layer(LayerStyle(True,False,100)))
    add_point(studio,1,0,layer=1)
    check_query(studio,0,0,1,1)
    var layered = SnapCursor(studio,0,0,1,1)
    assert_equal(finish(layered,studio).slot,2)
    add_point(studio,1,0,layer=0)
    var interleaved_tie = SnapCursor(studio,0,0,1,1)
    assert_equal(finish(interleaved_tie,studio).slot,2)
    studio.layers[1].style.locked = True
    check_query(studio,0,0)
    check_query(studio,0,0,locked=True)
    studio.layers[1].style.visible = False
    check_query(studio,0,0,locked=True)
    studio.layers[1].style.visible = True
    studio.layers[1].style.locked = False
    studio.layers[1].style.opacity = 0
    check_query(studio,0,0)
    studio.layers[1].style.opacity = 100
    studio.marks[2].hidden = True
    check_query(studio,0,0)
    studio.marks[2].hidden = False
    studio.marks[2].color = 0xABCDEF00
    check_query(studio,0,0)
    studio.marks[2].color = 0xABCDEF80
    check_query(studio,0,0,layer=0)
    # Alpha/opacity affect eligibility, not distance or paint ranking.
    check_query(studio,0,0,layer=1)
    var moved = List[Int]()
    moved.append(0)
    assert_true(studio.move_marks(moved,14.25,-7.5))
    check_query(studio,13.25,-7.5,.5,1)
    studio.undo()
    check_query(studio,-1,0)
    studio.redo()
    check_query(studio,13.25,-7.5)
    # A nonuniform-width center differs from the mean of author points.
    var pressure = List[InkVertex]()
    pressure.append(InkVertex(30,30,2))
    pressure.append(InkVertex(40,30,20))
    studio.append_mark(Mark(pressure^,0xAABBCCFF))
    check_query(studio,39.5,30,targets=SnapTargets.CENTERS)
    var fill = List[InkVertex]()
    fill.append(InkVertex(50,50,100))
    fill.append(InkVertex(70,50,1))
    fill.append(InkVertex(50,90,2))
    studio.append_mark(Mark(fill^,0xFF1020FF,filled=True))
    check_query(studio,50,90,targets=SnapTargets.ANCHORS)
    check_query(studio,60,70,targets=SnapTargets.CENTERS)
    var path = BezierPath()
    path.append_line(100,100)
    path.append_cubic(120,50,150,150,180,100)
    studio.append_curve(path^,0x112233FF,2,0)
    var curve_slot = len(studio.marks)-1
    assert_equal(len(studio.marks[curve_slot].points),0)
    check_query(studio,100,100,targets=SnapTargets.ANCHORS)
    check_query(studio,180,100,targets=SnapTargets.ANCHORS)
    check_query(studio,100,100,targets=SnapTargets.ANCHORS,exclude_slot=curve_slot,exclude_node=0)
    # Handles and flattened intermediate samples are not author anchor targets.
    var no_handle = SnapCursor(studio,120,50,1,.1,targets=SnapTargets.ANCHORS)
    assert_true(not finish(no_handle,studio).found)
    var curve_move = List[Int]()
    curve_move.append(curve_slot)
    assert_true(studio.move_marks(curve_move,.125,-.25))
    check_query(studio,100.125,99.75,targets=SnapTargets.ANCHORS)
    check_query(studio,140,100,targets=SnapTargets.CENTERS)
    # Transient bounds fail open and center recovery resumes within the budget.
    studio.refresh_bounds(curve_slot,transient=True)
    check_query(studio,140,100,targets=SnapTargets.CENTERS)
    var transient_center = SnapCursor(studio,140,100,1,targets=SnapTargets.CENTERS)
    _ = finish(transient_center,studio)
    assert_equal(transient_center.bounds_points_tested,0)
    studio.refresh_bounds(curve_slot)
    # Every cached-prefix length, including allocation-free low-memory fallback.
    for cap in range(0,10):
        studio.layers[0].visibility.release()
        studio.layers[0].visibility = PaintVisibility(4096)
        for pos in range(min(cap,len(studio.layers[0].slots))):
            assert_true(studio.layers[0].visibility.append(studio.bounds(studio.layers[0].slots[pos])))
        check_query(studio,39.5,30)
        check_query(studio,140,100,targets=SnapTargets.CENTERS)
        studio.layers[0].visibility.use_blocks = False
        check_query(studio,39.5,30)
    var zooms = List[Float64]()
    zooms.append(.000001)
    zooms.append(.125)
    zooms.append(1)
    zooms.append(1000000)
    for z in zooms:
        check_query(studio,39.5,30,z,10)
    # Mutation after partial AND complete queries invalidates the result.
    var stale = SnapCursor(studio,0,0,1)
    assert_true(not stale.advance(studio,1))
    add_point(studio,0,0)
    assert_true(stale.advance(studio,1))
    assert_true(stale.result().stale and not stale.result().complete)
    var current = SnapCursor(studio,0,0,1)
    _ = finish(current,studio)
    studio.current_layer = 1
    assert_true(current.advance(studio,1) and current.result().stale)
    studio.current_layer = 0
    var transient = SnapCursor(studio,0,0,1)
    _ = studio.layers[0].visibility.invalidate(0)
    assert_true(transient.advance(studio,1) and transient.result().stale)
    var cancelled = SnapCursor(studio,0,0,1)
    cancelled.cancel()
    assert_true(cancelled.advance(studio,1) and cancelled.result().stale)
    var invalid = 0
    var bad_zooms = List[Float64]()
    bad_zooms.append(0)
    bad_zooms.append(-1)
    bad_zooms.append(1e-7)
    bad_zooms.append(1e7)
    for zoom in bad_zooms:
        try:
            var bad = SnapCursor(studio,0,0,zoom)
            _ = bad
        except:
            invalid += 1
    assert_equal(invalid,4)
    var infinity = Float64(1)/Float64(0)
    var bad_values = List[Float64]()
    bad_values.append(infinity)
    bad_values.append(infinity-infinity)
    bad_values.append(2e12+1)
    bad_values.append(-2e12-1)
    invalid = 0
    for value in bad_values:
        try:
            var bad = SnapCursor(studio,value,0,1)
            _ = bad
        except:
            invalid += 1
    assert_equal(invalid,4)
    invalid = 0
    var bad_tolerances = List[Float64]()
    bad_tolerances.append(-1)
    bad_tolerances.append(4097)
    bad_tolerances.append(infinity)
    bad_tolerances.append(infinity-infinity)
    for tolerance in bad_tolerances:
        try:
            var bad = SnapCursor(studio,0,0,1,tolerance)
            _ = bad
        except:
            invalid += 1
    assert_equal(invalid,4)
    var duplicate = Studio()
    var nodes = List[InkVertex]()
    nodes.append(InkVertex(200,200,2))
    nodes.append(InkVertex(200,200,2))
    nodes.append(InkVertex(202,200,2))
    duplicate.append_mark(Mark(nodes^,0xFFFFFFFF))
    var first_node = SnapCursor(duplicate,200,200,1,targets=SnapTargets.ANCHORS)
    assert_equal(finish(first_node,duplicate).node,0)
    var second_node = SnapCursor(duplicate,200,200,1,targets=SnapTargets.ANCHORS,exclude_slot=0,exclude_node=0)
    assert_equal(finish(second_node,duplicate).node,1)
    add_point(duplicate,200,200)
    duplicate.undo()
    check_query(duplicate,200,200)
    duplicate.redo()
    check_query(duplicate,200,200)
    var layers = Studio()
    for _ in range(63):
        layers.layers.append(Layer(LayerStyle(True,False,100)))
    check_query(layers,0,0)
    var layered_cursor = SnapCursor(layers,0,0,1)
    layers.layers[63].style.locked = True
    assert_true(layered_cursor.advance(layers) and layered_cursor.result().stale)
    print("snap contracts PASS nearest/topmost/layers/alpha/zoom/exclusions/curve anchors/fill vertices/offsets/centers/cache tails/transient/stale/cancel")


def randomized() raises:
    var studio = Studio()
    for _ in range(3):
        studio.layers.append(Layer(LayerStyle(True,False,100)))
    for i in range(4096):
        var points = List[InkVertex]()
        var x = Float64((i*7919)%1000)-500
        var y = Float64((i*3571)%800)-400
        points.append(InkVertex(x,y,Float64(i%19+1)))
        points.append(InkVertex(x+Float64(i%11),y-Float64(i%7),Float64(i%23+1)))
        var filled = i%13 == 0
        if filled:
            points.append(InkVertex(x+7,y+13,0))
        studio.append_mark(Mark(points^,UInt32(0xDD2200FF),i%4,filled))
    for q in range(160):
        var x = Float64((q*1069)%1100)-550+.125
        var y = Float64((q*1759)%900)-450+.25
        check_query(studio,x,y,Float64(q%8+1)/4,Float64(q%31),layer=(q%5)-1,
                    targets=SnapTargets(1+q%3),exclude_slot=q*17,exclude_node=q%2)
    print("snap oracle PASS 160 deterministic queries,4096 mixed marks,4 interleaved layers,ascending independent full scan")


def sift(mut values: List[Int], var root: Int, end: Int):
    while root*2+1<end:
        var child = root*2+1
        if child+1<end and values[child+1]>values[child]:
            child += 1
        if values[root]>=values[child]:
            return
        var temporary = values[root]
        values[root] = values[child]
        values[child] = temporary
        root = child


def percentile(mut values: List[Int], numerator: Int) -> Int:
    # In-place heapsort, outside every measured query interval.
    for i in range(len(values)//2):
        sift(values,len(values)//2-1-i,len(values))
    for i in range(len(values)-1):
        var end = len(values)-1-i
        var temporary = values[0]
        values[0] = values[end]
        values[end] = temporary
        sift(values,0,end)
    return values[min(len(values)-1,(len(values)*numerator)//100)] if len(values)>0 else 0


def measured(studio: Studio, x: Float64, y: Float64, expected: SnapResult,
             label: String, indexed: Bool = True, targets: SnapTargets = SnapTargets.BOTH,
             budget: Int = 512) raises:
    var cursor = SnapCursor(studio,x,y,1,10,targets=targets,indexed=indexed)
    var cpu = List[Int]()
    var wall = List[Int]()
    var start = ticks()
    var wall_start = perf_counter_ns()
    while True:
        var c = ticks()
        var w = perf_counter_ns()
        var done = cursor.advance(studio,budget)
        var cpu_elapsed = ticks()-c
        var wall_elapsed = Int(perf_counter_ns()-w)
        wall.append(wall_elapsed)
        cpu.append(cpu_elapsed)
        assert_true(cursor.work_last<=budget)
        if done:
            break
        assert_true(not cursor.result().complete and not cursor.result().stale)
        assert_true(len(cpu)<200000)
    var total_cpu = ticks()-start
    var total_wall = perf_counter_ns()-wall_start
    same(cursor.result(),expected)
    var median = percentile(cpu,50)
    var p95 = percentile(cpu,95)
    var wall_median = percentile(wall,50)
    var wall_p95 = percentile(wall,95)
    print(label," cpu_us=",total_cpu," wall_ms=",total_wall//1000000,
          " calls=",len(cpu)," burst=",budget," cpu_median/p95_us=",median,p95,
          " wall_median/p95_ns=",wall_median,wall_p95,
          " work=",cursor.work_total," pages=",cursor.pages_tested," blocks=",cursor.blocks_tested,
          " rows=",cursor.bounds_tested," fallback=",cursor.fallback_rows,
          " anchors=",cursor.anchors_tested," center_points=",cursor.bounds_points_tested)


def make_scene(count: Int, dense: Bool, max_bytes: Int) -> Studio:
    var studio = Studio()
    studio.marks.reserve(count)
    studio.layers[0].slots.reserve(count)
    studio.layers[0].visibility = PaintVisibility(max_bytes)
    for i in range(count):
        var x = Float64(i%1000)*20
        var y = Float64(i//1000)*20
        if dense:
            x = .125+Float64(i%17)/64
            y = .25+Float64(i%13)/64
        var points = List[InkVertex]()
        points.append(InkVertex(x,y,2))
        var mark = Mark(points^,0x123456FF)
        _ = studio.layers[0].visibility.append(mark.bounds())
        studio.layers[0].slots.append(i)
        studio.marks.append(mark^)
    return studio^


def timed_query(studio: Studio, x: Float64, y: Float64, label: String, indexed: Bool = True) raises:
    var expected = oracle(studio,x,y)
    var start = perf_counter_ns()
    var cursor = SnapCursor(studio,x,y,1,indexed=indexed)
    var bursts = 1
    while not cursor.advance(studio,512):
        bursts += 1
    var elapsed = perf_counter_ns()-start
    var result = cursor.result()
    same(result,expected)
    print(label,elapsed,bursts,cursor.work_total,cursor.marks_tested,result.slot,result.node,
          result.kind.value,result.distance_squared)


def benchmark() raises:
    # Use identical queries and an independent oracle for both binaries.
    comptime COUNT = 1_000_000
    var studio = make_scene(COUNT,True,64*1024*1024)
    assert_equal(studio.layers[0].visibility.count(),COUNT)
    timed_query(studio,.125,.25,"exact")
    timed_query(studio,.125,.25,"exact-no-index",indexed=False)
    timed_query(studio,0,0,"overlapping")
    # Every row falls within tolerance, but only one can improve on the
    # topmost point. It lies under all the other rows.
    studio.layers[0].visibility.release()
    for i in range(COUNT):
        var x = .5 if i == 0 else (1.0 if i == COUNT-1 else 8.0)
        studio.marks[i].points[0] = InkVertex(x,0,2)
        assert_true(studio.layers[0].visibility.append(studio.marks[i].bounds()))
    studio.revision += 1
    timed_query(studio,0,0,"nearby")
    timed_query(studio,0,0,"nearby-no-index",indexed=False)


def stress(count: Int) raises:
    var setup = ticks()
    var sparse = make_scene(count,False,32*1024*1024)
    print("scene sparse marks=",count," setup_us=",ticks()-setup,
          " cached=",sparse.layers[0].visibility.count(),
          " index_bytes=",sparse.layers[0].visibility.retained_bytes(),
          " mark_bytes=",count*size_of[Mark]()," cursor_bytes=",size_of[SnapCursor]())
    var x: Float64 = 10000.125
    var y = Float64((count//2000)*20)+.25
    var start = ticks()
    var expected = oracle(sparse,x,y)
    print("sparse ascending oracle_us=",ticks()-start)
    measured(sparse,x,y,expected,"sparse-index-capped")
    measured(sparse,x,y,expected,"sparse-full-cursor",indexed=False)
    sparse.layers[0].visibility.release()
    sparse.layers[0].visibility = PaintVisibility(min(8*1024*1024,count*16))
    for i in range(count):
        _ = sparse.layers[0].visibility.append(sparse.marks[i].bounds())
    print("small cache rows=",sparse.layers[0].visibility.count(),
          " bytes=",sparse.layers[0].visibility.retained_bytes())
    measured(sparse,x,y,expected,"sparse-index-smallcap")
    var miss = SnapCursor(sparse,-100,-100,1)
    assert_true(not miss.advance(sparse,512))
    assert_true(not miss.result().found and not miss.result().complete)
    var empty = oracle(sparse,-100,-100)
    assert_true(not empty.found)
    measured(sparse,-100,-100,empty,"sparse-smallcap-miss")
    sparse.layers[0].visibility.release()
    sparse.layers[0].visibility = PaintVisibility(64*1024*1024)
    for i in range(count):
        assert_true(sparse.layers[0].visibility.append(sparse.marks[i].bounds()))
    measured(sparse,x,y,expected,"sparse-index-complete")
    print("complete cache rows=",sparse.layers[0].visibility.count(),
          " bytes=",sparse.layers[0].visibility.retained_bytes())
    sparse.layers[0].visibility.release()
    sparse.layers[0].visibility = PaintVisibility(32*1024*1024)
    for i in range(count):
        var coordinate = (i*104729)%count
        sparse.marks[i].points[0] = InkVertex(Float64(coordinate%1000)*20,
                                             Float64(coordinate//1000)*20,2)
        _ = sparse.layers[0].visibility.append(sparse.marks[i].bounds())
    sparse.revision += 1
    expected = oracle(sparse,x,y)
    measured(sparse,x,y,expected,"sparse-interleaved-index")
    # Keep the same mark allocation, replacing its paint cache and author points.
    sparse.layers[0].visibility.release()
    sparse.layers[0].visibility = PaintVisibility(32*1024*1024)
    for i in range(count):
        sparse.marks[i].points[0] = InkVertex(.125+Float64(i%17)/64,.25+Float64(i%13)/64,2)
        _ = sparse.layers[0].visibility.append(sparse.marks[i].bounds())
    sparse.revision += 1
    start = ticks()
    expected = oracle(sparse,0,0)
    print("dense ascending oracle_us=",ticks()-start)
    var exact = oracle(sparse,.125,.25)
    measured(sparse,.125,.25,exact,"dense-exact-index")
    measured(sparse,.125,.25,exact,"dense-exact-full",indexed=False)
    var nearest = SnapCursor(sparse,.125,.25,1)
    same(finish(nearest,sparse,512),exact)
    assert_true(nearest.rows_done<=17*13)
    measured(sparse,0,0,expected,"dense-index-capped")
    measured(sparse,0,0,expected,"dense-index-largeburst",budget=32768)
    measured(sparse,0,0,expected,"dense-full-cursor",indexed=False)
    var partial = SnapCursor(sparse,0,0,1)
    assert_true(not partial.advance(sparse,512))
    assert_true(partial.result().found and not partial.result().complete)
    sparse.layers[0].visibility.release()
    measured(sparse,0,0,expected,"dense-no-index")
    print("snap million/sparse/dense memory fallback PASS count=",count)


def giant(count: Int) raises:
    var studio = Studio()
    var points = List[InkVertex]()
    points.reserve(count)
    for i in range(count):
        points.append(InkVertex(Float64(i)/16,Float64(i%7)/32,Float64(i%31+1)))
    studio.append_mark(Mark(points^,0xDD0011FF))
    var x = Float64(count-1)/16+.01
    var y: Float64 = .125
    var expected = oracle(studio,x,y,targets=SnapTargets.ANCHORS)
    var clamp = SnapCursor(studio,x,y,1,targets=SnapTargets.ANCHORS)
    assert_true(not clamp.advance(studio,1<<30))
    assert_equal(clamp.work_last,65536)
    measured(studio,x,y,expected,"giant-anchors",targets=SnapTargets.ANCHORS)
    studio.layers[0].visibility.release()
    var box = studio.bounds(0)
    x = (box.x0+box.x1)/2
    y = (box.y0+box.y1)/2
    expected = oracle(studio,x,y,targets=SnapTargets.CENTERS)
    measured(studio,x,y,expected,"giant-center-uncached",targets=SnapTargets.CENTERS)
    print("snap giant PASS points=",count," no single-mark budget overrun")


def curve_stress() raises:
    var studio = Studio()
    var path = BezierPath(MAX_PATH_KNOTS)
    for i in range(MAX_PATH_KNOTS):
        path.append_line(Float64(i)/4,Float64(i%11)/16)
    studio.append_curve(path^,0xFF0000FF,2,0)
    assert_equal(len(studio.marks[0].points),0)
    var x = Float64(MAX_PATH_KNOTS-1)/4+.1
    var y: Float64 = .25
    var expected = oracle(studio,x,y,targets=SnapTargets.ANCHORS)
    measured(studio,x,y,expected,"curve-author-anchors",targets=SnapTargets.ANCHORS)
    studio.layers[0].visibility.release()
    var box = studio.bounds(0)
    x = (box.x0+box.x1)/2
    y = (box.y0+box.y1)/2
    check_query(studio,x,y,targets=SnapTargets.CENTERS)
    var center = SnapCursor(studio,x,y,1,targets=SnapTargets.CENTERS)
    _ = finish(center,studio,1)
    assert_equal(center.bounds_points_tested,0)
    assert_true(center.work_total<10)
    var editing = SnapCursor(studio,x,y,1,targets=SnapTargets.ANCHORS)
    assert_true(not editing.advance(studio,3))
    var knot = studio.curves[0].knot(0)
    knot.x -= 1
    assert_true(studio.edit_knot(0,0,knot))
    assert_true(editing.advance(studio,1) and editing.result().stale)
    check_query(studio,-1,0,targets=SnapTargets.ANCHORS)
    print("snap curve PASS author_knots=",MAX_PATH_KNOTS," empty samples; uncached center O(1); edit invalidates")


def ruler_contracts() raises:
    var g = Rulers()
    var p = InkSample(9,40,50,0.4,7)
    g.arm(GuideAction.VERTICAL)
    assert not g.begin(p,1)
    g.view = InkBounds(0,0,200,200)
    assert g.begin(p,1)
    g.drag(p,True)
    g.arm(GuideAction.HORIZONTAL)
    assert g.begin(p,1)
    g.drag(p,True)
    assert len(g.lines) == 2
    var q = InkSample(9,45,45,0.4,7)
    assert g.snap(q,2,10) and q.x == 40 and q.y == 50 and q.id == 9 and q.pressure == 0.4
    assert g.nearest(p,1,0) == 1
    g.arm(GuideAction.MOVE)
    assert not g.begin(InkSample(1,160,130),1)
    assert g.begin(InkSample(1,42,130),1)
    g.drag(InkSample(1,83,120),False)
    assert g.draft.position == 81 and g.lines[0].position == 40
    g.cancel()
    assert g.lines[0].position == 40
    g.arm(GuideAction.MOVE)
    assert g.begin(InkSample(1,42,130),1)
    g.drag(InkSample(1,202,20),True)
    assert g.lines[0].position == 200
    g.view = InkBounds(0,0,198,200)
    var edge = InkSample(1,197,52)
    assert g.snap(edge,1,10) and edge.x == 197 and edge.y == 50
    g.arm(GuideAction.REMOVE)
    assert g.begin(edge,1)
    g.drag(edge,True)
    assert len(g.lines) == 1 and not g.snap(edge,1,10)
    for i in range(1,MAX_GUIDES):
        g.arm(GuideAction.VERTICAL)
        var point = InkSample(2,Float64(2*i),17)
        assert g.begin(point,1)
        g.drag(point,True)
    g.arm(GuideAction.VERTICAL)
    assert g.tool == GuideAction.NONE and len(g.lines) == MAX_GUIDES
    var tie = InkSample(3,5,13)
    assert not g.snap(tie,11,10)
    assert g.snap(tie,10,10) and tie.x == 6 and tie.y == 13
    print("Construction guide placement, move, cancellation, deletion, ties and bounds passed")


def grid_contracts() raises:
    var grid = DrawingGrid()
    var p = InkSample(23,27,70,0.6,1)
    assert not grid.snap(p,10)
    grid.fit(InkBounds(13,15,156,258),1)
    assert grid.pitch == 32 and grid.first_x == 1 and grid.first_y == 1
    assert grid.columns == 4 and grid.rows == 8
    assert grid.snap(p,10) and p.x == 32 and p.y == 64
    assert p.id == 23 and p.pressure == 0.6 and p.time == 1
    p.x = 160
    assert not grid.snap(p,10) and p.x == 160  # outside clip
    p.x = 39
    p.y = 72
    assert not grid.snap(p,10) and p.x == 39 and p.y == 72
    grid.fit(InkBounds(0,0,200,200),0.25)
    assert grid.pitch == 64
    p.x = 32
    p.y = 64
    assert grid.snap(p,10) and p.x == 64
    grid.spacing = 16
    grid.fit(InkBounds(0,6,414,712),1)
    p.x = 409
    p.y = 192
    assert grid.snap(p,10) and p.x == 400 and p.y == 192
    p.y = 7
    assert grid.snap(p,10) and p.x == 400 and p.y == 16
    p.x = 409
    p.y = 7
    assert not grid.snap(p,10) and p.x == 409 and p.y == 7
    grid.spacing = 4
    grid.fit(InkBounds(-95,-65,71,30),3)
    assert grid.pitch == 4
    p.x = -6
    p.y = -4
    assert grid.snap(p,6) and p.x == -4 and p.y == -4
    grid.fit(InkBounds(-1e12,-1e12,1e12,1e12),1e-6)
    assert 0 < grid.columns <= GRID_LINES and 0 < grid.rows <= GRID_LINES
    grid.fit(InkBounds(0,0,200,200),0)
    assert not grid.snap(p,10)
    grid.fit(InkBounds.empty(),1)
    assert not grid.snap(p,10)
    grid.spacing = 512
    grid.fit(InkBounds(0,0,200,200),1)
    assert not grid.snap(p,10)
    print("Visible grid pitch, ties, viewport, metadata and bounded lines passed")


def main() raises:
    if len(argv())>1 and argv()[1] == "--bench-snap":
        benchmark()
        return
    ruler_contracts()
    grid_contracts()
    contracts()
    edge_contracts()
    exact_contracts()
    page_contracts()
    batch_contracts()
    closer_contracts()
    randomized()
    var large = len(argv())>1 and argv()[1] == "--large"
    stress(1000000 if large else 100000)
    giant(1000000 if large else 100000)
    curve_stress()
