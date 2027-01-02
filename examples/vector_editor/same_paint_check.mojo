from std.sys import argv, size_of
from std.time import perf_counter_ns
from moxi_vector.gradient import Gradient
from moxi_vector.paint_match import Attribute, MatchSet, PaintReference
from std.collections import List
from std.memory import bitcast
from std.testing import assert_true, assert_equal
from moxi_vector.layer_slots import LayerSlots
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle, RGB_MASK
from moxi_vector.bezier import BezierPath
from moxi_vector.visibility import InkBounds
from moxi_vector.lasso import LassoSelection
from moxi_vector.same_paint import SamePaintScan, SamePaintState, SPARSE_SLOTS

comptime RGB = UInt32(0x12345600)
comptime GENERATION = UInt64(73)


def points(i: Int, n: Int = 2) -> List[InkVertex]:
    var result = List[InkVertex](capacity=n)
    for j in range(n):
        var x = Float64((i * 104729) % 1000000) + 0.123456789
        result.append(
            InkVertex(
                x + Float64(j) * 0.125,
                Float64(i % 107) + Float64(j % 17) * 0.375,
                1.23456789 + Float64(j % 13) * 0.25,
            )
        )
    return result^


def oracle(doc: Studio, rgb: UInt32) -> LassoSelection:
    # Independent full document scan: do not use the candidate's per-layer cursor,
    # bound accumulator, cached bounds, state or visibility index.
    var out = LassoSelection()
    for i in range(len(doc.marks)):
        ref mark = doc.marks[i]
        if (
            not mark.hidden
            and mark.layer == doc.current_layer
            and doc.editable(mark.layer)
            and mark.color & UInt32(0xFFFFFF00) == rgb & UInt32(0xFFFFFF00)
        ):
            out.slots.append(i)
            out.bounds = out.bounds.union(doc.bounds(i))
    return out^


def signature(result: LassoSelection) -> UInt64:
    var hash: UInt64 = 1469598103934665603
    for slot in result.slots:
        hash = (hash ^ UInt64(slot)) * 1099511628211
    for n in [
        result.bounds.x0,
        result.bounds.y0,
        result.bounds.x1,
        result.bounds.y1,
    ]:
        hash = (hash ^ bitcast[DType.uint64](n)) * 1099511628211
    return hash


def check_equal(a: LassoSelection, b: LassoSelection) raises:
    assert_equal(len(a.slots), len(b.slots))
    for i in range(len(a.slots)):
        assert_equal(a.slots[i], b.slots[i])
    assert_true(a.bounds == b.bounds)
    assert_equal(signature(a), signature(b))


def author_hash(doc: Studio) -> UInt64:
    var hash: UInt64 = 1469598103934665603
    for i in range(len(doc.marks)):
        ref mark = doc.marks[i]
        hash = (hash ^ UInt64(mark.color)) * 1099511628211
        for point in mark.points:
            for value in [point.x, point.y, point.width]:
                hash = (hash ^ bitcast[DType.uint64](value)) * 1099511628211
    for i in range(len(doc.curves)):
        ref path = doc.curves[i]
        for j in range(path.count()):
            var knot = path._knots[j]
            for value in [
                knot.x,
                knot.y,
                knot.in_x,
                knot.in_y,
                knot.out_x,
                knot.out_y,
            ]:
                hash = (hash ^ bitcast[DType.uint64](value)) * 1099511628211
    return hash


def compare(doc: Studio, row_budget: Int = 7, point_budget: Int = 11) raises:
    var author_before = author_hash(doc)
    var expected = oracle(doc, RGB)
    var scan = SamePaintScan(doc, RGB | UInt32(255), GENERATION)
    var calls = 0
    while True:
        var old_position = scan.position
        var old_points = scan.points_tested
        var done = scan.advance(doc, GENERATION, row_budget, point_budget)
        assert_true(scan.position - old_position <= row_budget)
        assert_true(scan.points_tested - old_points <= point_budget)
        calls += 1
        assert_true(calls < 1000000)
        if done:
            break
    var result = scan.take_result(doc, GENERATION)
    check_equal(expected, result)
    assert_equal(author_hash(doc), author_before)


def stale(mut doc: Studio, mode: Int) raises:
    var scan = SamePaintScan(doc, RGB, GENERATION)
    _ = scan.advance(doc, GENERATION, 1, 1)
    var generation = GENERATION
    if mode == 0:
        generation += 1
    elif mode == 1:
        doc.revision += 1
    elif mode == 2:
        doc.current_layer = 1 - doc.current_layer
    elif mode == 3:
        doc.layers[doc.current_layer].style.locked = True
    elif mode == 4:
        doc.release_visibility()
    elif mode == 5:
        doc.refresh_bounds(0, True)
    var caught = False
    try:
        _ = scan.advance(doc, generation)
    except:
        caught = True
    assert_true(caught)
    assert_true(scan.state == SamePaintState.FAILED)
    if mode == 1:
        doc.revision -= 1
    elif mode == 2:
        doc.current_layer = 1 - doc.current_layer
    elif mode == 3:
        doc.layers[doc.current_layer].style.locked = False


def contracts() raises:
    var doc = Studio()
    assert_true(doc.change_layer(1, LayerStyle(True, False, 100)))
    for i in range(120):
        var color = RGB | UInt32(i % 256)
        if i % 3 == 0:
            color = 0x997766FF
        var mark = Mark(
            points(i, 3 if i % 7 == 0 else 2), color, i % 2, i % 7 == 0
        )
        mark.hidden = i % 11 == 0
        doc.append_mark(mark^)
    doc.current_layer = 0
    for i in range(4):
        var path = BezierPath()
        path.append_line(Float64(i) + 0.123456789, 40)
        path.append_cubic(10, 100, 80, -100, 100, 0)
        path.set_closed(i % 2 == 0)
        doc.append_curve(
            path^, RGB | UInt32(i * 80), 2.3456789, 0, True, i % 2 == 0
        )
    for rows in [1, 7, 8192]:
        for nodes in [1, 11, 8192]:
            compare(doc, rows, nodes)
    var group = SamePaintScan(doc, RGB, GENERATION)
    while not group.advance(doc, GENERATION):
        pass
    var selected = group.take_result(doc, GENERATION)
    var before = selected.bounds
    assert_true(doc.move_marks(selected.slots, 12345678.123456, -9876.54321))
    compare(doc, 3, 2)
    doc.undo()
    compare(doc)
    assert_true(oracle(doc, RGB).bounds == before)
    doc.redo()
    compare(doc)
    doc.undo()
    assert_true(doc.recolor(selected.slots, 0xAABBCCFF))
    compare(doc)
    for slot in selected.slots:
        assert_equal(
            doc.marks[slot].color & UInt32(255),
            UInt32(slot % 256) if slot < 120 else UInt32((slot - 120) * 80),
        )
    doc.undo()
    compare(doc)
    doc.redo()
    compare(doc)
    doc.undo()
    for mode in [0, 1, 2, 3, 5, 4]:
        stale(doc, mode)
    compare(doc)
    # Same row count, order and revision but different layer storage.
    var old_scan = SamePaintScan(doc, RGB, GENERATION)
    assert not old_scan.advance(doc, GENERATION, 1, 1)
    var new_order = LayerSlots()
    for i in range(len(doc.layers[0].slots)):
        new_order.append(doc.layers[0].slots[i])
    swap(new_order,doc.layers[0].slots)
    var stale_owner = False
    try:
        _ = old_scan.advance(doc, GENERATION)
    except:
        stale_owner = True
    assert stale_owner and old_scan.state == SamePaintState.FAILED
    compare(doc)
    var cancelled = SamePaintScan(doc, RGB, GENERATION)
    _ = cancelled.advance(doc, GENERATION, 1, 1)
    cancelled.cancel()
    assert_equal(cancelled.retained_bytes(), 0)
    var caught = False
    try:
        _ = cancelled.take_result(doc, GENERATION)
    except:
        caught = True
    assert_true(caught)
    var incomplete = SamePaintScan(doc, RGB, GENERATION)
    caught = False
    try:
        _ = incomplete.take_result(doc, GENERATION)
    except:
        caught = True
    assert_true(caught)
    var limited = SamePaintScan(doc, RGB, GENERATION, 1)
    caught = False
    try:
        while not limited.advance(doc, GENERATION):
            pass
    except:
        caught = True
    assert_true(caught)
    assert_true(limited.state == SamePaintState.FAILED)
    var completed = SamePaintScan(doc, RGB, GENERATION)
    while not completed.advance(doc, GENERATION):
        pass
    doc.revision += 1
    caught = False
    try:
        _ = completed.take_result(doc, GENERATION)
    except:
        caught = True
    assert_true(caught)
    doc.revision -= 1
    doc.layers[0].style.visible = False
    compare(doc)
    doc.layers[0].style.visible = True
    doc.layers[0].style.locked = True
    compare(doc)
    doc.layers[0].style.locked = False
    # Wide coordinates, zero widths, invalid geometry fail-open parity.
    for filled in [False, True]:
        var p = List[InkVertex]()
        p.append(InkVertex(1e12 - 0.1, -1e12 + 0.1, 0))
        p.append(InkVertex(1e12 - 100, -1e12 + 100, 1e6))
        doc.append_mark(Mark(p^, RGB, 0, filled))
        var invalid = List[InkVertex]()
        invalid.append(InkVertex((Float64(1) / Float64(0)), 0, 1))
        doc.append_mark(Mark(invalid^, RGB, 0, filled))
    compare(doc, 1, 1)
    # One cached giant mark fits in a single row, even after translation.
    # Its transient invalidation must restore the bounded vertex scan.
    var giant = Studio()
    giant.append_mark(Mark(points(0, 1048576), RGB))
    assert_true(giant.move_marks([0], -135.25, 567.125))
    for whole in [False, True]:
        var fast = SamePaintScan(giant, RGB, GENERATION, whole_layer=whole)
        assert_true(fast.advance(giant, GENERATION, 1, 1))
        assert_equal(fast.points_tested, 0)
        check_equal(oracle(giant, RGB), fast.take_result(giant, GENERATION))
    giant.refresh_bounds(0, True)
    var giant_before = author_hash(giant)
    var partial = SamePaintScan(giant, RGB, GENERATION)
    assert_true(not partial.advance(giant, GENERATION, 131072, 131072))
    assert_equal(partial.points_tested, 131072)
    assert_equal(partial.hits(), 0)
    partial.cancel()
    assert_equal(partial.retained_bytes(), 0)
    assert_equal(author_hash(giant), giant_before)
    # An uncached direct preview cannot be detected by the existing model epoch.
    # Caller cancellation/generation is deliberately mandatory for such writes.
    giant.release_visibility()
    var preview = SamePaintScan(giant, RGB, GENERATION)
    _ = preview.advance(giant, GENERATION, 1, 1)
    giant.marks[0].points[0].x += 1
    giant.refresh_bounds(0, True)
    caught = False
    try:
        _ = preview.advance(giant, GENERATION + 1)
    except:
        caught = True
    assert_true(caught)
    # Reset/open guard is caller-owned even when model revisions happen to match.
    var reset = SamePaintScan(doc, RGB, GENERATION)
    var replacement = Studio()
    replacement.revision = doc.revision
    caught = False
    try:
        _ = reset.advance(replacement, GENERATION + 1)
    except:
        caught = True
    assert_true(caught)
    print(
        "PASS exact slots/order/bounds; alpha0..255, hidden, layers, curves, fill, translation, move/recolor/undo/redo, cancellation, stale generation/revision/layer/style/cache/preview, result cap, publish revalidation, finite boundaries and invalid geometry"
    )


def rectangle(mut doc: Studio, color: UInt32, border: UInt32 = 0,
              width: Float64 = 4, ramp: Gradient = Gradient()) raises:
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(40,0)
    p.append_line(40,40)
    p.append_line(0,40)
    p.set_closed(True)
    doc.append_curve(p^,color,width,0,False,True,border,ramp)


def verify_slots(doc: Studio, slot: Int, attr: Attribute, want: List[Int], tolerance: Int = 0,
                 weight_steps: Int = 0) raises:
    var scan = SamePaintScan.from_slot(doc,slot,attr,GENERATION,tolerance=tolerance,weight_steps=weight_steps)
    while not scan.advance(doc,GENERATION,2,3):
        pass
    var got = scan.take_result(doc,GENERATION)
    assert got.slots == want
    assert len(got.slots) == scan.marks_tested


def unsupported(doc: Studio, slot: Int, attr: Attribute) raises:
    var failed = False
    try:
        _ = SamePaintScan.from_slot(doc,slot,attr,GENERATION)
    except:
        failed = True
    assert failed


def combined(doc: Studio) raises:
    var color = MatchSet.single(Attribute.STROKE)
    var both = color.toggled(Attribute.WEIGHT)
    var three = both.toggled(Attribute.OPACITY)
    assert_true(both.toggled(Attribute.WEIGHT) == color)
    for steps in [7,8]:
        for alpha in [118,119]:
            var scan = SamePaintScan.from_properties(doc,0,three,GENERATION,tolerance=alpha,weight_steps=steps)
            while not scan.advance(doc,GENERATION,1,1):
                pass
            var want: List[Int] = [0,1]
            if alpha == 119:
                want.append(2)
            if steps == 8:
                want.append(3)
            want.append(5)
            assert_true(scan.take_result(doc,GENERATION).slots == want)

    # Use the single-property predicates as an oracle for all nonempty
    # combinations, including exact paints and gradient stop fades.
    var ref_paint = PaintReference(doc,0)
    for mask in range(1,1 << (Attribute.PAINT.value+1)):
        var properties = MatchSet(mask)
        var want = List[Int]()
        for slot in range(len(doc.marks)):
            if not doc.can_touch(slot):
                continue
            var keep = True
            for i in range(Attribute.PAINT.value+1):
                if (mask & (1 << i)) != 0 and not ref_paint.matches(doc,slot,Attribute(i),16,2):
                    keep = False
            if keep:
                want.append(slot)
        var scan = SamePaintScan.from_properties(doc,0,properties,GENERATION,tolerance=16,
                                                 weight_steps=8 if properties.has(Attribute.WEIGHT) else 0)
        while not scan.advance_frame(doc,GENERATION):
            pass
        assert_true(scan.take_result(doc,GENERATION).slots == want)
    var invalid = [MatchSet(0), MatchSet(-1), MatchSet(128), both, color, three]
    for i in range(len(invalid)):
        var properties = invalid[i]
        var failed = False
        try:
            _ = SamePaintScan.from_properties(doc,6 if i == 3 else 0,properties,GENERATION,
                                              weight_steps=1 if i == 4 else 257 if i == 5 else 0)
        except:
            failed = True
        assert_true(failed)
    print("PASS all 127 combinations, independent limits and unsupported properties")


def attributes() raises:
    var doc = Studio()
    var ramp = Gradient(0x66CC88FF,0,0,40,0)
    ramp.stops.insert(0,0.5,0xFFAACCFF,128)
    rectangle(doc,0x123456FF,0x773344FF,4,ramp)                # 0
    var copy = ramp
    copy.x = 5
    copy.u = 5
    copy.v = 70
    rectangle(doc,0x123456FF,0x773344FF,4,copy)                # 1
    rectangle(doc,0x12345688,0x773344AA,4,copy)                # 2
    copy.stops.set_alpha(1,129)
    rectangle(doc,0x123456FF,0x773344FF,6,copy)                # 3
    rectangle(doc,0x123456FF)                                 # 4
    var p = BezierPath()
    p.append_line(0,0)
    p.append_line(40,40)
    doc.append_curve(p^,0x773344FF,4,0)                        # 5
    doc.append_mark(Mark(points(6,31),0x77334480))             # 6
    doc.append_mark(Mark(points(7,3),0x123456FF,filled=True))  # 7
    rectangle(doc,0x773344FF)                                 # 8
    rectangle(doc,0x123456FF,0x773344FF,4,ramp)                # 9
    doc.marks[9].hidden = True
    assert doc.move_marks([1],200,300)
    combined(doc)
    verify_slots(doc,0,Attribute.RGB,[0,1,2,3,4,7])
    verify_slots(doc,0,Attribute.FILL,[0,1,2])
    verify_slots(doc,0,Attribute.STROKE,[0,1,2,3,5,6])
    verify_slots(doc,6,Attribute.STROKE,[0,1,2,3,5,6])
    verify_slots(doc,0,Attribute.WEIGHT,[0,1,2,5])
    verify_slots(doc,0,Attribute.WEIGHT,[0,1,2,5],255,7)
    verify_slots(doc,0,Attribute.WEIGHT,[0,1,2,3,5],weight_steps=8)
    verify_slots(doc,3,Attribute.WEIGHT,[0,1,2,3,5],weight_steps=8)
    verify_slots(doc,5,Attribute.WEIGHT,[0,1,2,3,5],weight_steps=256)
    for limit in [-1,1,257]:
        var rejected = False
        var attr = Attribute.RGB if limit == 1 else Attribute.WEIGHT
        try:
            _ = SamePaintScan.from_slot(doc,0,attr,GENERATION,weight_steps=limit)
        except:
            rejected = True
        assert_true(rejected)
    var widths = SamePaintScan.from_slot(doc,0,Attribute.WEIGHT,GENERATION,weight_steps=8)
    assert_true(not widths.advance(doc,GENERATION,1,1))
    var stale = False
    try:
        _ = widths.advance(doc,GENERATION+1)
    except:
        stale = True
    assert_true(stale and widths.state == SamePaintState.FAILED)
    verify_slots(doc,0,Attribute.KIND,[0,1,2,3,4,5,8])
    verify_slots(doc,0,Attribute.OPACITY,[0,1,3,4,5,7,8])
    verify_slots(doc,0,Attribute.PAINT,[0,1])
    verify_slots(doc,5,Attribute.PAINT,[5])
    verify_slots(doc,7,Attribute.PAINT,[4,7])
    # Exact paint can cross the boundary between a shape and a path.
    var strict = MatchSet.single(Attribute.PAINT).toggled(Attribute.KIND)
    var only_shapes = SamePaintScan.from_properties(doc,7,strict,GENERATION)
    assert_true(only_shapes.advance_frame(doc,GENERATION))
    assert_true(only_shapes.take_result(doc,GENERATION).slots == [7])
    verify_slots(doc,7,Attribute.FILL,[4,7])
    verify_slots(doc,6,Attribute.KIND,[6])
    unsupported(doc,9,Attribute.RGB)
    unsupported(doc,5,Attribute.FILL)
    unsupported(doc,4,Attribute.STROKE)
    unsupported(doc,4,Attribute.WEIGHT)
    unsupported(doc,6,Attribute.WEIGHT)
    unsupported(doc,6,Attribute.PAINT)
    unsupported(doc,0,Attribute(-1))
    var scan = SamePaintScan.from_slot(doc,0,Attribute.FILL,GENERATION)
    assert not scan.advance(doc,GENERATION,1,1)
    doc.layers[0].style.locked = True
    unsupported(doc,0,Attribute.FILL)
    var failed = False
    try:
        _ = scan.advance(doc,GENERATION)
    except:
        failed = True
    assert failed and scan.state == SamePaintState.FAILED
    doc.layers[0].style.locked = False
    var radial = ramp
    radial.radial = True
    radial.sy = 15
    rectangle(doc,0x123456FF,0x773344FF,4,radial)
    var shifted = ramp
    shifted.stops.offsets[0] = 0.500001
    rectangle(doc,0x123456FF,0x773344FF,4,shifted)
    verify_slots(doc,0,Attribute.FILL,[0,1,2])
    verify_slots(doc,0,Attribute.FILL,[0,1,2],255)
    doc.append_mark(Mark(points(12),0))
    rectangle(doc,0)
    verify_slots(doc,12,Attribute.STROKE,[12])
    assert not PaintReference(doc,13).supports(Attribute.STROKE)
    print("PASS select same attributes, gradients, pressure and stroke roles")


def similar_paints() raises:
    var doc = Studio()
    assert_true(doc.change_layer(1, LayerStyle(True, False, 100)))
    doc.current_layer = 1
    # Local per-channel difference, never chained through the second shade.
    for color in [
        UInt32(0x0080FF7F), 0x1070EF8F, 0x0F8FF180, 0x1180FF90,
        0x006FFF6F, 0x0080EE6E, 0x2060DF00, 0xFF8000FF,
    ]:
        doc.append_mark(Mark(points(len(doc.marks)), color, 1))
    doc.append_mark(Mark(points(8), 0x0080FF7F, 0))
    doc.append_mark(Mark(points(9), 0x0080FF7F, 1))
    doc.marks[9].hidden = True
    verify_slots(doc,0,Attribute.RGB,[0],0)
    verify_slots(doc,0,Attribute.RGB,[0,2],15)
    verify_slots(doc,0,Attribute.RGB,[0,1,2],16)
    verify_slots(doc,1,Attribute.RGB,[0,1,3,4,5,6],16)
    verify_slots(doc,0,Attribute.STROKE,[0,1,2],16)
    verify_slots(doc,0,Attribute.OPACITY,[0,1,2,4],16)
    verify_slots(doc,0,Attribute.RGB,[0,1,2,3,4,5,6],254)
    verify_slots(doc,7,Attribute.STROKE,[0,1,2,3,4,5,6,7],255)
    for limit in [-1,256]:
        var rejected = False
        try:
            _ = SamePaintScan.from_slot(doc,0,Attribute.RGB,GENERATION,tolerance=limit)
        except:
            rejected = True
        assert_true(rejected)
    var stale_scan = SamePaintScan.from_slot(doc,0,Attribute.RGB,GENERATION,tolerance=16)
    assert_true(not stale_scan.advance(doc,GENERATION,1,1))
    var stale_result = False
    try:
        _ = stale_scan.advance(doc,GENERATION+1)
    except:
        stale_result = True
    assert_true(stale_result and stale_scan.state == SamePaintState.FAILED)

    var fills = Studio()
    var ramp = Gradient(0x112244FF,0,0,40,0)
    ramp.stops.insert(0,0.5,0x778899FF,128)
    rectangle(fills,0xA0B0C0FF,0x778899FF,4,ramp)
    var close = ramp
    close.stops.colors[0] = 0x748B96FF
    close.end = 0x142247FF
    rectangle(fills,0xA3ADC380,0x778596FF,5,close)
    close.stops.colors[0] = 0x738899FF
    rectangle(fills,0xA0B0C0FF,ramp=close)
    close = ramp
    close.end = 0x112240FF
    rectangle(fills,0xA0B0C0FF,ramp=close)
    rectangle(fills,0xA0B0C0FF)
    fills.append_mark(Mark(points(5,17),0x748B96AA))
    verify_slots(fills,0,Attribute.FILL,[0,1],3)
    verify_slots(fills,0,Attribute.FILL,[0,1,2,3],255)
    verify_slots(fills,4,Attribute.FILL,[4],255)
    verify_slots(fills,0,Attribute.STROKE,[0,1,5],3)
    verify_slots(fills,0,Attribute.STROKE,[0,1,5],255)
    verify_slots(fills,0,Attribute.PAINT,[0],255)
    verify_slots(fills,0,Attribute.WEIGHT,[0],255)
    verify_slots(fills,0,Attribute.KIND,[0,1,2,3,4],255)
    print("PASS independent color and alpha tolerances, ramps, borders, limits and generation")


def sparse_results() raises:
    comptime ROWS = 16384
    comptime MATCHES = SPARSE_SLOTS + 1
    comptime OTHER = UInt32(0x554422FF)
    var doc = Studio()
    for i in range(ROWS):
        doc.append_mark(Mark(points(i), OTHER))

    # Empty and small results never need the layer's worth of indices.
    for count in [0, 1, 3, SPARSE_SLOTS]:
        for i in range(count):
            doc.marks[i].color = RGB
        var small = SamePaintScan(doc, RGB, GENERATION)
        assert_equal(small.retained_bytes(), 0)
        assert_true(small.advance(doc, GENERATION, ROWS, ROWS * 2))
        assert_true(small.retained_bytes() <= 2 * count * size_of[Int]())
        check_equal(oracle(doc, RGB), small.take_result(doc, GENERATION))

    # One more early hit switches to the dense allocation. The final
    # row uses the entire budget, so no copying can happen in that call.
    doc.marks[SPARSE_SLOTS].color = RGB
    var expected = oracle(doc, RGB)
    for mode in range(6):
        var scan = SamePaintScan(doc, RGB, GENERATION)
        assert_true(not scan.advance(doc, GENERATION, ROWS, ROWS * 2))
        assert_equal(scan.position, ROWS)
        assert_equal(scan.hits(), MATCHES)
        assert_equal(scan.retained_bytes(), ROWS * size_of[Int]())
        assert_true(not scan.advance(doc, GENERATION, 1, 1))
        assert_true(not scan.advance(doc, GENERATION, 0, 1))
        assert_true(not scan.advance(doc, GENERATION, 1, 0))
        assert_equal(len(scan._packed), 1)
        assert_equal(scan.retained_bytes(), (ROWS + MATCHES) * size_of[Int]())
        if mode == 0:
            assert_true(not scan.advance(doc, GENERATION, MATCHES - 2, 1))
            assert_true(scan.advance(doc, GENERATION, 1, 1))
            assert_equal(scan.retained_bytes(), MATCHES * size_of[Int]())
            var published = scan.take_result(doc, GENERATION)
            check_equal(expected, published)
            assert_equal(published.candidates, ROWS)
            assert_equal(published.marks_tested, MATCHES)
            assert_equal(scan.retained_bytes(), 0)
        elif mode == 1:
            scan.cancel()
            assert_equal(scan.retained_bytes(), 0)
        else:
            var caught = False
            try:
                if mode == 2:
                    var replacement = Studio()
                    replacement.revision = doc.revision
                    _ = scan.advance(replacement, GENERATION + 1)
                else:
                    if mode == 3:
                        doc.revision += 1
                    elif mode == 4:
                        doc.layers[0].style.locked = True
                    else:
                        doc.release_visibility()
                    _ = scan.advance(doc, GENERATION)
            except:
                caught = True
            assert_true(caught and scan.state == SamePaintState.FAILED)
            doc.layers[0].style.locked = False
            scan.cancel()
            assert_equal(scan.retained_bytes(), 0)
    compare(doc, 1, 1)

    var limited = SamePaintScan(doc, RGB, GENERATION, SPARSE_SLOTS)
    var rejected = False
    try:
        _ = limited.advance(doc, GENERATION)
    except:
        rejected = True
    assert_true(rejected and limited.state == SamePaintState.FAILED)
    assert_equal(limited.hits(), SPARSE_SLOTS)

    # Hidden marks cannot force a whole-layer selection to retain an
    # oversized buffer either.
    for i in range(MATCHES, ROWS):
        doc.marks[i].hidden = True
    var layer = SamePaintScan(doc, OTHER, GENERATION, whole_layer=True)
    assert_true(layer.advance(doc, GENERATION))
    assert_equal(layer.retained_bytes(), MATCHES * size_of[Int]())
    check_equal(expected, layer.take_result(doc, GENERATION))
    for i in range(ROWS):
        doc.marks[i].hidden = False
        doc.marks[i].color = RGB if i >= ROWS - MATCHES else OTHER
    var late = SamePaintScan(doc, RGB, GENERATION)
    assert_true(late.advance(doc, GENERATION, ROWS, ROWS * 2))
    assert_equal(late.retained_bytes(), MATCHES * size_of[Int]())
    check_equal(oracle(doc, RGB), late.take_result(doc, GENERATION))

    # Do not compact while still visiting a long final mark.
    for i in range(ROWS):
        doc.marks[i].color = RGB if i % 3 == 0 else OTHER
    compare(doc, 1, 1)
    for i in range(ROWS):
        doc.marks[i].color = RGB if i < MATCHES else OTHER
    doc.append_mark(Mark(points(ROWS, 8192), RGB))
    doc.release_visibility()
    var tail = SamePaintScan(doc, RGB, GENERATION)
    assert_true(not tail.advance(doc, GENERATION, ROWS + 8, 2 * MATCHES + 8191))
    assert_equal(tail.position, ROWS + 1)
    assert_equal(tail.hits(), MATCHES)
    assert_equal(len(tail._packed), 0)
    assert_true(not tail.advance(doc, GENERATION, 1, 1))
    assert_equal(tail.hits(), MATCHES + 1)
    assert_equal(len(tail._packed), 1)
    assert_true(tail.advance(doc, GENERATION, MATCHES, 1))
    check_equal(oracle(doc, RGB), tail.take_result(doc, GENERATION))
    compare(doc, 1, 1)
    print("PASS sparse, dense, late, hidden and bounded selection publication")


def cost(
    doc: Studio, attr: Attribute, n: Int, label: String,
    slot: Int = 0, whole_layer: Bool = False, tolerance: Int = 0, extra: MatchSet = MatchSet(0),
) raises:
    var t = perf_counter_ns()
    var scan = (
        SamePaintScan(doc, 0, GENERATION, whole_layer=True)
        if whole_layer
        else SamePaintScan.from_properties(
            doc,slot,MatchSet(extra.bits | MatchSet.single(attr).bits),GENERATION,tolerance=tolerance
        )
    )
    var steps = 0
    var slowest = 0
    var sampled = scan.retained_bytes()
    while True:
        var start = perf_counter_ns()
        var done = scan.advance_frame(doc, GENERATION)
        slowest = max(slowest, Int(perf_counter_ns() - start))
        steps += 1
        sampled = max(sampled, scan.retained_bytes())
        if done:
            break
    var bytes = scan.retained_bytes()
    var result = scan.take_result(doc, GENERATION)
    var elapsed = perf_counter_ns() - t
    assert_equal(len(result.slots), n)
    assert_equal(result.slots.capacity() * size_of[Int](), bytes)
    print(label, "matches", n, "us", elapsed // 1000, "slices", steps,
          "max us", slowest // 1000, "slot bytes", bytes, "sampled", sampled)


def inverse_cost(doc: Studio, count: Int) raises:
    var rows = len(doc.marks)
    var prior = List[Int](capacity=count)
    # Keep the first rows, exclude the tail. An oversized reservation for
    # the first 4,097 hits would be easy to miss by measuring only at take.
    for i in range(rows - count, rows):
        prior.append(i)
    var start = perf_counter_ns()
    var scan = SamePaintScan.inverse(doc, prior, GENERATION)
    var steps = 0
    var slowest = 0
    var peak = 0
    while True:
        var t = perf_counter_ns()
        var done = scan.advance(doc, GENERATION, prior=prior)
        slowest = max(slowest, Int(perf_counter_ns() - t))
        peak = max(peak, scan.retained_bytes())
        steps += 1
        if done:
            break
    var result = scan.take_result(doc, GENERATION)
    var elapsed = perf_counter_ns() - start
    assert_equal(len(result.slots), rows - count)
    for i in range(rows - count):
        assert_equal(result.slots[i], i)
    assert_equal(peak, (rows - count) * size_of[Int]())
    print("inverse matches", rows - count, "us", elapsed // 1000, "slices", steps,
          "max us", slowest // 1000, "slot bytes", peak)


def large_scans() raises:
    comptime ROWS = 1000000
    comptime OTHER = UInt32(0x773344FF)
    var doc = Studio()
    for i in range(ROWS):
        doc.append_mark(Mark([InkVertex(Float64(i), 30, 4)], OTHER))
    cost(doc, Attribute.RGB, ROWS, "dense")
    var more = MatchSet.single(Attribute.STROKE).toggled(Attribute.OPACITY).toggled(Attribute.KIND)
    cost(doc, Attribute.RGB, ROWS, "combined", tolerance=4, extra=more)
    cost(doc, Attribute.STROKE, ROWS, "stroke")
    cost(doc, Attribute.RGB, ROWS, "layer", whole_layer=True)
    for count in [ROWS, ROWS - 4097, ROWS // 2, 1]:
        inverse_cost(doc, count)
    cost(doc, Attribute.RGB, ROWS, "near-rgb", tolerance=16)
    cost(doc, Attribute.STROKE, ROWS, "near-stroke", tolerance=16)
    for count in [1, 4096, 4097, 250000, 500000]:
        for i in range(count):
            doc.marks[i].color = RGB
        cost(doc, Attribute.RGB, count, "first")
    for i in range(ROWS):
        doc.marks[i].color = RGB if i >= ROWS - 4097 else OTHER
    cost(doc, Attribute.RGB, 4097, "late", ROWS - 1)
    for i in range(ROWS):
        doc.marks[i].color = RGB if i % 10 == 0 else OTHER
    cost(doc, Attribute.RGB, ROWS // 10, "scattered")
    var fills = Studio()
    var ramp = Gradient(0xF0C012FF, 1, 3, 20, 5)
    ramp.stops.insert(0, 0.5, 0x1412DDFF, 181)
    for _ in range(65536):
        rectangle(fills, 0x773344FF, 0x125e98FF, 7, ramp)
    cost(fills, Attribute.PAINT, 65536, "gradient")
    cost(fills, Attribute.FILL, 65536, "fill")
    cost(fills, Attribute.FILL, 65536, "near-fill", tolerance=16)
    var others = more.toggled(Attribute.RGB).toggled(Attribute.WEIGHT).toggled(Attribute.PAINT)
    cost(fills, Attribute.FILL, 65536, "all-properties", tolerance=16, extra=others)


def invert(doc: Studio, prior: List[Int]) raises -> LassoSelection:
    var scan = SamePaintScan.inverse(doc, prior, GENERATION)
    while not scan.advance(doc, GENERATION, 1, 3, prior):
        pass
    return scan.take_result(doc, GENERATION)


def inversion() raises:
    var doc = Studio()
    assert_true(doc.change_layer(1, LayerStyle(True, False, 100)))
    doc.current_layer = 0
    comptime OTHER = UInt32(0x773344FF)
    for i in range(14):
        var mark = Mark(points(i, 15), RGB if i % 4 == 0 else OTHER, i % 2)
        mark.hidden = i == 6
        doc.append_mark(mark^)
    assert_true(doc.move_marks([2, 10], -212.125, 43.5))
    var before = oracle(doc, RGB)
    var after = oracle(doc, OTHER)
    for cache in [True, False]:
        if not cache:
            doc.release_visibility()
        var all = invert(doc, [])
        assert_equal(len(all.slots), 6)
        assert_equal(len(invert(doc, all.slots).slots), 0)
        check_equal(after, invert(doc, before.slots))
        check_equal(before, invert(doc, after.slots))
        var scan = SamePaintScan.inverse(doc, before.slots, GENERATION)
        assert_true(not scan.advance(doc, GENERATION, 0, 1, before.slots))
        assert_equal(scan.position, 0)
        assert_true(not scan.advance(doc, GENERATION, 3, 8, before.slots))
        assert_true(scan.inverting())
        assert_equal(scan.points_tested, 0 if cache else 8)
        scan.cancel()
        assert_equal(scan.retained_bytes(), 0)
        check_equal(before, oracle(doc, RGB))
    var invalid: List[List[Int]] = [[0, 0], [2, 0], [1], [6], [14]]
    for bad in invalid:
        var failed = False
        try:
            _ = invert(doc, bad)
        except:
            failed = True
        assert_true(failed)
    for mode in range(3):
        var scan = SamePaintScan.inverse(doc, before.slots, GENERATION, 1 if mode == 0 else 6)
        assert_true(not scan.advance(doc, GENERATION, 1, 1, before.slots))
        var failed = False
        try:
            if mode == 1:
                _ = scan.advance(doc, GENERATION, prior=before.slots.copy())
            else:
                _ = scan.advance(doc, GENERATION + UInt64(mode), prior=before.slots)
        except:
            failed = True
        assert_true(failed and scan.state == SamePaintState.FAILED)
    assert_true(doc.change_layer(0, LayerStyle(True, True, 100)))
    assert_equal(len(invert(doc, []).slots), 0)
    print("PASS inverse on interleaved layers, exact bounds, cancellation and stale input")


def mixed_bounds() raises:
    var doc = Studio()
    doc.append_mark(Mark(points(0, 64), RGB))
    doc.append_mark(Mark(points(1, 17), RGB, 0, True))
    doc.append_mark(Mark(points(2, 32), RGB))
    doc.append_mark(Mark(points(3, 100), RGB))
    assert_true(doc.move_marks([0, 1, 2, 3], 137.5, -99.75))
    doc.layers[0].visibility.truncate(3)
    doc.refresh_bounds(2, True)
    var expected = oracle(doc, RGB)
    for whole in [False, True]:
        var scan = SamePaintScan(doc, RGB, GENERATION, whole_layer=whole)
        assert_true(not scan.advance(doc, GENERATION, 3, 16))
        assert_equal(scan.points_tested, 16)
        assert_equal(scan.hits(), 2)
        assert_true(not scan.advance(doc, GENERATION, 2, 16))
        assert_equal(scan.hits(), 3)
        assert_true(scan.advance(doc, GENERATION, 1, 100))
        assert_equal(scan.points_tested, 132)
        check_equal(expected, scan.take_result(doc, GENERATION))
    print("PASS mixed cached, invalidated and uncached selection bounds")


def long_strokes() raises:
    var doc = Studio()
    comptime ROWS = 8192
    for i in range(ROWS):
        doc.append_mark(Mark(points(i,256),RGB))
    cost(doc, Attribute.RGB, ROWS, "strokes-rgb")
    cost(doc, Attribute.RGB, ROWS, "strokes-layer", whole_layer=True)
    doc.release_visibility()
    cost(doc, Attribute.RGB, ROWS, "strokes-no-cache", whole_layer=True)


def main() raises:
    if len(argv()) > 1 and argv()[1] == "--million":
        long_strokes()
        large_scans()
        return
    contracts()
    inversion()
    mixed_bounds()
    sparse_results()
    attributes()
    similar_paints()
