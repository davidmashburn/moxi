"""Actual Studio mutation contracts and 131k-mark ordered culling comparisons.

Build: mojo build -O3 -I src -I examples/vector_editor this.mojo -o /tmp/check
No native app build, filesystem, Python, UI or third-party packages are needed.
"""
from std.collections import List
from std.ffi import external_call
from std.math import sin
from std.sys import size_of, argv
from std.testing import assert_equal, assert_true
from std.time import perf_counter_ns
from moxi_vector.ink import InkVertex, ink_quad
from moxi_vector.stacking import Depth
from moxi_vector.studio import Studio, Mark, LayerStyle, Layer
from moxi_vector.visibility import InkBounds, PaintVisibility, VisibilityCursor, ink_bounds, paint_position, BOUNDS_PAGE, VISIBILITY_BLOCK
from visibility_grid import FixtureGrid, QueryDigest


def cpu_ticks() -> Int:
    # Installed macOS libc clock(): 1,000,000 process CPU ticks per second.
    # Wall scheduling is measured separately because this host is contended.
    return external_call["clock",Int]()


def points_at(x: Float64, y: Float64) -> List[InkVertex]:
    var points = List[InkVertex](capacity=4)
    points.append(InkVertex(x,y,3))
    points.append(InkVertex(x+2,y+1,6))
    points.append(InkVertex(x+4,y-1,2))
    points.append(InkVertex(x+6,y,4))
    return points^


def require_same(a: QueryDigest, b: QueryDigest) raises:
    assert_equal(a.hits,b.hits)
    assert_equal(a.signature,b.signature)


def cached_query(index: PaintVisibility, view: InkBounds, count: Int, start: Int = 0) raises -> QueryDigest:
    var cursor = VisibilityCursor(index,view,count,start=start)
    var result = QueryDigest(0,0,0)
    while True:
        var i = cursor.next(index)
        if i<0:
            break
        result.add(i)
    result.tested = cursor.bounds_tested
    return result


def flat_query(index: PaintVisibility, view: InkBounds, count: Int) -> QueryDigest:
    var result = QueryDigest(0,0,0)
    for i in range(count):
        result.tested += 1
        if index._boxes[i].overlaps(view):
            result.add(i)
    return result


def source_query(studio: Studio, view: InkBounds, layer: Int = 0) -> QueryDigest:
    var result = QueryDigest(0,0,0)
    for position in range(len(studio.layers[layer].slots)):
        var slot = studio.layers[layer].slots[position]
        if not studio.marks[slot].hidden:
            result.tested += 1
            if ink_bounds(studio.marks[slot].points).overlaps(view):
                result.add(position)
    return result


def model_query(studio: Studio, index: PaintVisibility, view: InkBounds, layer: Int = 0) raises -> QueryDigest:
    var result = QueryDigest(0,0,0)
    if not studio.layers[layer].style.visible:
        return result
    var cursor = VisibilityCursor(index,view,len(studio.layers[layer].slots))
    while True:
        var position = cursor.next(index)
        if position<0:
            break
        var slot = studio.layers[layer].slots[position]
        if not studio.marks[slot].hidden:
            result.add(position)
    result.tested = cursor.bounds_tested
    return result


def geometry_contracts() raises:
    assert_equal(size_of[InkBounds](),32)
    for shape in range(12):
        var points = List[InkVertex]()
        for i in range(100):
            var scale: Float64 = 1
            if shape%3 == 1:
                scale = 1e-10
            elif shape%3 == 2:
                scale = 1e10
            var x = sin(Float64(i)*0.37)*scale
            var y = sin(Float64(i)*0.73)*scale
            if shape>=6:
                x = Float64(i%3)*scale
            points.append(InkVertex(x,y,Float64(i%17)*0.27))
        var bounds = ink_bounds(points)
        for i in range(len(points)):
            var p = points[i]
            var radius = p.width/2
            assert_true(bounds.contains(InkBounds(p.x-radius,p.y-radius,p.x+radius,p.y+radius)))
            if i>0:
                var quad = ink_quad(points[i-1],p)
                assert_true(bounds.contains(InkBounds(quad.a.x,quad.a.y,quad.a.x,quad.a.y)))
                assert_true(bounds.contains(InkBounds(quad.b.x,quad.b.y,quad.b.x,quad.b.y)))
                assert_true(bounds.contains(InkBounds(quad.c.x,quad.c.y,quad.c.x,quad.c.y)))
                assert_true(bounds.contains(InkBounds(quad.d.x,quad.d.y,quad.d.x,quad.d.y)))
    var points = points_at(0,0)
    points[0].x = Float64(1)/Float64(0)
    assert_true(ink_bounds(points) == InkBounds.uncullable())
    var empty = List[InkVertex]()
    assert_true(ink_bounds(empty).is_empty())
    print("PASS 32-byte bounds cover discs/quads, pressure/retrace/tiny/large coords; invalid geometry fails open")


def model_contracts() raises:
    var studio = Studio()
    var cache = PaintVisibility()
    for i in range(100):
        var points = points_at(Float64(i)*20,100)
        var box = ink_bounds(points)
        studio.append_mark(Mark(points^,0xffffffff))
        assert_true(cache.append_at(i,box))
    var view = InkBounds(0,90,100,110)
    require_same(model_query(studio,cache,view),source_query(studio,view))
    for i in range(100):
        assert_equal(paint_position(studio.layers[0].slots,i),i)
    assert_equal(paint_position(studio.layers[0].slots,200),-1)
    # Erase preview/cancel and inverted undo/redo visibility: no cached flags.
    studio.marks[2].hidden = True
    require_same(model_query(studio,cache,view),source_query(studio,view))
    studio.marks[2].hidden = False
    var hits = List[Int]()
    hits.append(2)
    studio.marks[2].hidden = True
    studio.finish_erase(hits)
    studio.undo()
    require_same(model_query(studio,cache,view),source_query(studio,view))
    studio.redo()
    require_same(model_query(studio,cache,view),source_query(studio,view))
    # Same-length geometry change, undo and redo all update the same ordinal.
    assert_true(studio.edit_point(99,0,InkVertex(10,100,8)))
    assert_true(cache.update(99,ink_bounds(studio.marks[99].points)))
    require_same(model_query(studio,cache,view),source_query(studio,view))
    studio.undo()
    assert_true(cache.update(99,ink_bounds(studio.marks[99].points)))
    require_same(model_query(studio,cache,view),source_query(studio,view))
    studio.redo()
    assert_true(cache.update(99,ink_bounds(studio.marks[99].points)))
    require_same(model_query(studio,cache,view),source_query(studio,view))
    # Transient edits need an explicit invalidation even with unchanged revision.
    var before = studio.marks[90].points[0]
    var revision = studio.revision
    studio.marks[90].points[0] = InkVertex(5,100,8)
    assert_true(cache.invalidate(90))
    assert_equal(studio.revision,revision)
    var candidates = model_query(studio,cache,view)
    assert_true(candidates.hits>=source_query(studio,view).hits)
    studio.marks[90].points[0] = before
    assert_true(cache.update(90,ink_bounds(studio.marks[90].points)))
    require_same(model_query(studio,cache,view),source_query(studio,view))
    # Append undo, branch reuse of its global slot, and layer style state.
    var extra = points_at(5,100)
    studio.append_mark(Mark(extra^,0xff0000ff))
    assert_true(cache.append_at(100,ink_bounds(studio.marks[100].points)))
    studio.undo()
    cache.truncate(len(studio.layers[0].slots))
    var replacement = points_at(5000,5000)
    studio.append_mark(Mark(replacement^,0xffffffff))
    assert_true(cache.append_at(100,ink_bounds(studio.marks[100].points)))
    require_same(model_query(studio,cache,view),source_query(studio,view))
    assert_true(studio.change_layer(0,LayerStyle(False,False,50)))
    assert_equal(model_query(studio,cache,view).hits,0)
    studio.undo()
    require_same(model_query(studio,cache,view),source_query(studio,view))
    # Start skips exactly that prefix, including partial union blocks.
    for start in range(101):
        var result = cached_query(cache,InkBounds(-1e6,-1e6,1e6,1e6),101,start)
        assert_equal(result.hits,101-start)
        var expected = QueryDigest(0,0,0)
        for i in range(start,101):
            if cache._boxes[i].overlaps(view):
                expected.add(i)
        require_same(cached_query(cache,view,101,start),expected)
    var cursor = VisibilityCursor(cache,view,101)
    assert_true(cache.invalidate(0))
    var failed = False
    try:
        _ = cursor.next(cache)
    except:
        failed = True
    assert_true(failed)
    print("PASS actual Studio hidden/erase inversion, point undo/redo, transient/cancel, slot reuse, layer style, cursor start/generation")


def check_exchange(book: Studio, layer: Int, cached: Int, moved: Bool) raises:
    ref index = book.layers[layer].visibility
    assert_equal(index.count(),cached)
    for pos in range(cached):
        var slot = book.layers[layer].slots[pos]
        assert_equal(paint_position(book.layers[layer].slots,slot),pos)
        assert_true(index.cached_bounds(pos) == book.bounds(slot))
        var box = book.bounds(slot)
        assert_true(index.prefix_overlaps(box))
        if index.use_blocks:
            assert_true(index.block_overlaps(pos//VISIBILITY_BLOCK,box))
    # A block spanning old and new positions must not lose either. Rows
    # outside the prefix always appear, even if they miss the viewport.
    for y in range(2):
        var view = InkBounds(-20,Float64(y*1000)-10,4000,Float64(y*1000)+10)
        var cursor = VisibilityCursor(index,view,len(book.layers[layer].slots))
        for pos in range(len(book.layers[layer].slots)):
            var shifted = moved and (pos < 34 or pos == 77 or pos >= 96)
            if pos>=cached or shifted == Bool(y):
                assert_equal(cursor.next(index),pos)
        assert_equal(cursor.next(index),-1)


def exchange_contracts(blocks: Bool, cached: Int, layer: Int = 0) raises:
    var book = Studio()
    book.layers.append(Layer(LayerStyle(True,False,100)))
    book.current_layer = layer
    book.layers[layer].visibility = PaintVisibility(use_blocks=blocks)
    var stage = Studio()
    var slots = List[Int]()
    for i in range(103):
        if i%7 == 6:
            book.append_mark(Mark(points_at(9,9),0xffffffff,1-layer))
        var x = Float64(i*24)
        var slot = len(book.marks)
        book.append_mark(Mark(points_at(x,0),0xffffffff,layer))
        if i < 34 or i == 77 or i >= 96:
            slots.append(slot)
            stage.append_mark(Mark(points_at(x,1000),0xffffffff))
    if layer:
        var first: List[Int] = [slots[0]]
        assert_true(book.restack(first,Depth.FRONT))
        assert_equal(first[0],slots[len(slots)-1])
    book.layers[layer].visibility.truncate(cached)
    var held = book.layers[layer].visibility.retained_bytes()
    var generation = book.layers[layer].visibility.generation()
    check_exchange(book,layer,cached,False)
    book.replace_geometry(slots,stage^,layer)
    assert_equal(book.layers[layer].visibility.generation() != generation,cached > 0)
    check_exchange(book,layer,cached,True)
    book.undo()
    check_exchange(book,layer,cached,False)
    book.redo()
    check_exchange(book,layer,cached,True)
    assert_equal(book.layers[layer].visibility.retained_bytes(),held)
    print("PASS dense and sparse geometry exchange, undo, redo, blocks",blocks,"cached",cached)


def memory_contracts() raises:
    for budget in range(0,2050,17):
        var index = PaintVisibility(max_bytes=budget)
        var cached = 0
        for i in range(100):
            if index.append_at(i,InkBounds(100,100,110,110)):
                cached += 1
            assert_true(index.retained_bytes()<=budget)
        var result = cached_query(index,InkBounds(0,0,1,1),100)
        assert_equal(result.hits,100-cached)
        var stop = 100
        for i in range(100, cached, -1):
            stop = index.previous_candidate(stop, InkBounds(0,0,1,1))
            assert_equal(stop,i-1)
        assert_equal(index.previous_candidate(stop, InkBounds(0,0,1,1)), -1)
        var before = index.retained_bytes()
        index.clear()
        assert_equal(index.count(),0)
        assert_equal(index.retained_bytes(),before)
        assert_equal(cached_query(index,InkBounds(0,0,1,1),100,start=17).hits,83)
        index.release()
        assert_equal(index.retained_bytes(),0)
    var index = PaintVisibility()
    assert_equal(index.retained_bytes(),0)
    assert_true(not index.append(InkBounds(0,0,1,1),max_bytes=0))
    assert_equal(index.count(),0)
    assert_true(index.append(InkBounds(10,10,20,20)))
    var retained = index.retained_bytes()
    assert_true(not index.append(InkBounds(30,30,40,40),max_bytes=retained-1))
    assert_equal(index.count(),1)
    assert_equal(index.retained_bytes(),retained)
    assert_equal(cached_query(index,InkBounds(2,2,1,1),1).hits,1)
    assert_equal(cached_query(index,InkBounds(0,0,1,1),1).hits,0)
    assert_equal(cached_query(index,InkBounds(0,0,10,10),1).hits,1)
    for i in range(1,1031):
        var x = Float64(i)
        assert_true(index.append(InkBounds(x,x,x+1,x+1)))
    for target in range(1,1032):
        var v = Float64(target)
        var bounds = InkBounds(v,v,v,v)
        var stop = index.count()
        for i in range(min(target,1030), max(0,target-2), -1):
            stop = index.previous_candidate(stop, bounds)
            assert_equal(stop,i)
        assert_equal(index.previous_candidate(stop, bounds), 0 if 10<=target<=20 else -1)
    var padded = VisibilityCursor(index,InkBounds(0,0,9,9),1,padding=1)
    assert_equal(padded.next(index),0)
    assert_equal(cached_query(index,InkBounds(0,0,100,100),-1).hits,0)
    print("PASS geometric growth, 121 byte budgets, conservative uncached tail, clear/release, invalid viewport and inclusive edge")


def page_box(i: Int) -> InkBounds:
    var x = Float64(i)+0.1
    return InkBounds(x,-0.1,x+0.125,1.25)


def distant_exchanges(blocks: Bool) raises:
    var index = PaintVisibility(use_blocks=blocks)
    var n = 4*BOUNDS_PAGE
    for i in range(n):
        assert_true(index.append(page_box(i)))
    var retained = index.retained_bytes()
    var before = index.generation()
    var cycles: List[Int32] = [1,Int32(-n),3,Int32(-2*BOUNDS_PAGE-2)]
    var targets: List[Int] = [1,n-1,3,2*BOUNDS_PAGE+1]
    var carry = InkBounds.uncullable()
    for turn in range(2):
        for i in range(0,len(targets),2):
            index.exchange_box(targets[i],carry)
            index.exchange_box(targets[i+1],carry)
            index.exchange_box(targets[i],carry)
        index.finish_exchange(cycles)
        assert_equal(index.generation(),before+UInt64(turn+1))
        for i in range(len(targets)):
            var pos = targets[i]
            var view = page_box(targets[i^1] if turn == 0 else pos)
            assert_true(index.cached_bounds(pos) == view)
            var cursor = VisibilityCursor(index,view,n)
            assert_equal(cursor.next(index),pos)
            assert_equal(cursor.next(index),-1)
            assert_equal(index.previous_candidate(n,view),pos)
            assert_equal(index.previous_candidate(pos,view),-1)
    # Rotate an uncached source into a complete page in the cached prefix.
    index.truncate(n-1)
    index.exchange_box(1,carry)
    index.exchange_box(n-1,carry)
    index.exchange_box(1,carry)
    cycles = [1,Int32(-n)]
    index.finish_exchange(cycles)
    var far = page_box(n+1000)
    var cursor = VisibilityCursor(index,far,n)
    assert_equal(cursor.next(index),1)
    assert_equal(cursor.next(index),n-1)
    assert_equal(index.previous_candidate(n-1,far),1)
    assert_equal(index.retained_bytes(),retained)


def page_contracts(blocks: Bool) raises:
    var index = PaintVisibility(use_blocks=blocks)
    var n = 3*BOUNDS_PAGE+13
    for i in range(BOUNDS_PAGE):
        assert_true(index.append(page_box(i)))
    var before = index.retained_bytes()
    var extra = size_of[List[InkBounds]]()+size_of[InkBounds]()
    if blocks:
        extra += (BOUNDS_PAGE//VISIBILITY_BLOCK)*size_of[InkBounds]()
    var edge = BOUNDS_PAGE
    assert_true(not index.append(page_box(edge),before+extra-1))
    assert_equal(index.retained_bytes(),before)
    assert_equal(index.count(),edge)
    assert_true(index.append(page_box(edge),before+extra))
    assert_equal(index.retained_bytes(),before+extra)
    for i in range(edge+1,n):
        assert_true(index.append(page_box(i)))
    for i in range(n):
        assert_true(index.cached_bounds(i) == page_box(i))
    var retained = index.retained_bytes()
    if blocks:
        var last = page_box(n-1)
        var only_tail = VisibilityCursor(index,last,n)
        assert_equal(only_tail.next(index),n-1)
        assert_equal(only_tail.blocks_tested,1)
        assert_equal(only_tail.next(index),-1)
        assert_true(not index.page_overlaps(2,last))
        # A single edit must grow the summary across a page boundary
        # even for a view that misses the whole page before the edit.
        assert_true(index.update(edge*2+10,last))
        assert_true(index.page_overlaps(2,last))
        var moved = VisibilityCursor(index,last,n)
        assert_equal(moved.next(index),edge*2+10)
        assert_equal(moved.next(index),n-1)
        assert_equal(index.previous_candidate(n-1,last),edge*2+10)
        assert_true(index.update(edge*2+10,page_box(edge*2+10)))
    var view = InkBounds(Float64(edge-35),-2,Float64(edge+98),2)
    var stale = VisibilityCursor(index,view,n)
    var foreign = PaintVisibility(use_blocks=blocks)
    for i in range(n):
        assert_true(foreign.append(page_box(i)))
    var rejected = False
    try:
        _ = stale.next(foreign)
    except:
        rejected = True
    assert_true(rejected)
    assert_true(index.update(edge+5,InkBounds.empty()))
    assert_true(index.invalidate(2*edge))
    rejected = False
    try:
        _ = stale.next(index)
    except:
        rejected = True
    assert_true(rejected)
    # Check every ordinal against an independent forward and reverse scan,
    # with an uncached tail beyond the last page.
    var cursor = VisibilityCursor(index,view,n+4,start=edge-79)
    var stop = n+4
    for i in range(n+4):
        var expected = page_box(i).overlaps(view) and i != edge+5
        if i == 2*edge or i >= n:
            expected = True
        if expected:
            assert_equal(cursor.next(index),i)
        var j = n+3-i
        if (j >= n or j == 2*edge or (j != edge+5 and page_box(j).overlaps(view))):
            stop = index.previous_candidate(stop,view)
            assert_equal(stop,j)
    assert_equal(cursor.next(index),-1)
    assert_equal(index.previous_candidate(stop,view),-1)
    var carry = page_box(0)
    index.exchange_box(edge-1,carry)
    index.exchange_box(edge,carry)
    index.exchange_box(edge-1,carry)
    index.finish_rotation(edge-1,n)
    assert_true(index.cached_bounds(edge-1) == page_box(edge))
    assert_true(index.cached_bounds(edge) == page_box(edge-1))
    assert_equal(cached_query(index,page_box(edge),n).hits,2)  # plus invalidated row
    index.truncate(edge-1)
    assert_equal(index.retained_bytes(),retained)
    for i in range(edge-1,n):
        assert_true(index.append(page_box(i)))
    assert_equal(cached_query(index,page_box(2*edge),n).hits,1)
    index.clear()
    for i in range(n):
        assert_true(index.append(page_box(n-1-i)))
    assert_equal(index.retained_bytes(),retained)
    var sliced = VisibilityCursor(index,view,n)
    var visited = 0
    for base in range(0,n,17):
        sliced.total_count = min(n,base+17)
        sliced.cached_count = sliced.total_count
        while True:
            var pos = sliced.next(index)
            if pos < 0:
                break
            assert_true(base <= pos < sliced.total_count)
            assert_equal(n-1-pos,edge+97-visited)
            visited += 1
    assert_equal(visited,133)
    index.release()
    assert_equal(index.retained_bytes(),0)
    print("PASS page boundaries, exact cap, cursors, permutation, empty rows and reuse, blocks=",blocks)


def scene(count: Int, interleaved: Bool) -> Studio:
    var studio = Studio()
    for i in range(count):
        var cell = (i*48271)&(count-1) if interleaved else i
        var points = points_at(10+Float64(cell%512)*20,10+Float64(cell//512)*20)
        studio.append_mark(Mark(points^,0xffffffff))
    return studio^


def compare(interleaved: Bool, count: Int = 131072) raises:
    var t0 = cpu_ticks()
    var studio = scene(count,interleaved)
    var t1 = cpu_ticks()
    var flat = PaintVisibility(use_blocks=False)
    for i in range(len(studio.marks)):
        assert_true(flat.append(ink_bounds(studio.marks[i].points)))
    var t2 = cpu_ticks()
    var blocks = PaintVisibility()
    for i in range(len(studio.marks)):
        assert_true(blocks.append(ink_bounds(studio.marks[i].points)))
    var t3 = cpu_ticks()
    var grid = FixtureGrid(count)
    for i in range(count):
        grid.update(i,ink_bounds(studio.marks[i].points))
    var t4 = cpu_ticks()
    print("SETUP interleaved=",interleaved," marks=",count," studio_cpu_ms=",Float64(t1-t0)/1e3,
          " flat_cpu_ms=",Float64(t2-t1)/1e3," blocks_cpu_ms=",Float64(t3-t2)/1e3," grid_cpu_ms=",Float64(t4-t3)/1e3,
          " flat_bytes=",flat.retained_bytes()," blocks_bytes=",blocks.retained_bytes()," grid_bytes=",grid.retained_bytes())
    for phase in range(2):
        for zoom in range(3):
            var naive_ns: Int = 0
            var flat_ns: Int = 0
            var block_ns: Int = 0
            var grid_ns: Int = 0
            var checked: Int = 0
            var block_checked: Int = 0
            var grid_checked: Int = 0
            var hits = 0
            var wall_start = perf_counter_ns()
            for q in range(12):
                var x = 1000+Float64((q*313)%6000)
                var y = 1000+Float64((q*137)%3000)
                var span: Float64 = 80
                if zoom == 1:
                    span = 2000
                elif zoom == 2:
                    x = -100
                    y = -100
                    span = 20000
                var view = InkBounds(x,y,x+span,y+span)
                var start = cpu_ticks()
                var naive = source_query(studio,view)
                var one = cpu_ticks()
                var direct = flat_query(flat,view,count)
                var two = cpu_ticks()
                var candidate = cached_query(blocks,view,count)
                var three = cpu_ticks()
                var gridded = grid.query(view)
                var four = cpu_ticks()
                naive_ns += one-start
                flat_ns += two-one
                block_ns += three-two
                grid_ns += four-three
                require_same(naive,direct)
                require_same(naive,candidate)
                require_same(naive,gridded)
                hits += naive.hits
                checked += direct.tested
                block_checked += candidate.tested
                grid_checked += gridded.tested
            print("QUERY interleaved=",interleaved," edited=",phase," zoom=",zoom," hits_avg=",Float64(hits)/12,
                  " naive_cpu_us=",Float64(naive_ns)/12," flat_cpu_us=",Float64(flat_ns)/12,
                  " blocks_cpu_us=",Float64(block_ns)/12," grid_cpu_us=",Float64(grid_ns)/12,
                  " flat_tested=",checked//12," block_tested=",block_checked//12," grid_tested=",grid_checked//12," all_12_wall_ms=",Float64(perf_counter_ns()-wall_start)/1e6)
        if phase == 0:
            var slots = List[Int](capacity=1024)
            for i in range(1024):
                var slot = (i*8191)&(count-1)
                var point = studio.marks[slot].points[0]
                point.x += 15.0 if i%100 else 5000.0
                point.y += 7
                assert_true(studio.edit_point(slot,0,point))
                slots.append(slot)
            var boxes = List[InkBounds](capacity=1024)
            var start = cpu_ticks()
            for slot in slots:
                boxes.append(ink_bounds(studio.marks[slot].points))
            var one = cpu_ticks()
            for i in range(1024):
                assert_true(blocks.update(slots[i],boxes[i]))
            var two = cpu_ticks()
            for i in range(1024):
                grid.update(slots[i],boxes[i])
            var three = cpu_ticks()
            for i in range(1024):
                assert_true(flat.update(slots[i],boxes[i]))
            print("EDITS interleaved=",interleaved," count=1024 geometry_cpu_us=",Float64(one-start)/1024,
                  " blocks_update_cpu_us=",Float64(two-one)/1024," grid_update_cpu_us=",Float64(three-two)/1024)


def main() raises:
    geometry_contracts()
    model_contracts()
    memory_contracts()
    exchange_contracts(True,103)
    exchange_contracts(True,99)
    exchange_contracts(True,0)
    exchange_contracts(True,99,1)
    exchange_contracts(False,99)
    # The first summary is charged when the last row of a page arrives.
    var full = PaintVisibility()
    for i in range(BOUNDS_PAGE-1):
        assert_true(full.append(page_box(i)))
    var held = full.retained_bytes()
    assert_true(not full.append(page_box(BOUNDS_PAGE-1),held+size_of[InkBounds]()-1))
    assert_equal(full.count(),BOUNDS_PAGE-1)
    assert_equal(full.retained_bytes(),held)
    assert_true(full.append(page_box(BOUNDS_PAGE-1),held+size_of[InkBounds]()))
    assert_equal(full.retained_bytes(),held+size_of[InkBounds]())
    distant_exchanges(False)
    distant_exchanges(True)
    page_contracts(False)
    page_contracts(True)
    var args = argv()
    if len(args)<2 or args[1] != "--contracts":
        compare(False)
        compare(True)
