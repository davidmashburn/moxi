from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.gradient import Gradient
from moxi_vector.paint_match import Attribute, PaintReference
from std.collections import List
from std.memory import bitcast
from std.testing import assert_true, assert_equal
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle, RGB_MASK
from moxi_vector.bezier import BezierPath
from moxi_vector.visibility import InkBounds
from moxi_vector.lasso import LassoSelection
from moxi_vector.same_paint import SamePaintScan, SamePaintState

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
    # One giant mark must pause inside its vertices, and cancellation must release
    # only private selection storage without changing the document or old result.
    var giant = Studio()
    giant.append_mark(Mark(points(0, 1048576), RGB))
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


def verify_slots(doc: Studio, slot: Int, attr: Attribute, want: List[Int]) raises:
    var scan = SamePaintScan.from_slot(doc,slot,attr,GENERATION)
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
    verify_slots(doc,0,Attribute.RGB,[0,1,2,3,4,7])
    verify_slots(doc,0,Attribute.FILL,[0,1,2])
    verify_slots(doc,0,Attribute.STROKE,[0,1,2,3,5,6])
    verify_slots(doc,6,Attribute.STROKE,[0,1,2,3,5,6])
    verify_slots(doc,0,Attribute.WEIGHT,[0,1,2,5])
    verify_slots(doc,0,Attribute.KIND,[0,1,2,3,4,5,8])
    verify_slots(doc,0,Attribute.OPACITY,[0,1,3,4,5,7,8])
    verify_slots(doc,0,Attribute.PAINT,[0,1])
    verify_slots(doc,5,Attribute.PAINT,[5])
    verify_slots(doc,7,Attribute.PAINT,[4,7])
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
    doc.append_mark(Mark(points(12),0))
    rectangle(doc,0)
    verify_slots(doc,12,Attribute.STROKE,[12])
    assert not PaintReference(doc,13).supports(Attribute.STROKE)
    print("PASS select same attributes, gradients, pressure and stroke roles")


def cost(doc: Studio, attr: Attribute, n: Int) raises:
    var t = perf_counter_ns()
    var scan = SamePaintScan.from_slot(doc,0,attr,GENERATION)
    var steps = 0
    var slowest = 0
    while True:
        var start = perf_counter_ns()
        var done = scan.advance_frame(doc,GENERATION)
        slowest = max(slowest,Int(perf_counter_ns()-start))
        steps += 1
        if done:
            break
    var bytes = scan.retained_bytes()
    var result = scan.take_result(doc,GENERATION)
    var elapsed = perf_counter_ns()-t
    assert len(result.slots) == n
    print("Attribute",attr.value,"matches",n,"us",elapsed//1000,
          "slices",steps,"max us",slowest//1000,"slot bytes",bytes)


def large_scans() raises:
    var doc = Studio()
    for i in range(1000000):
        doc.append_mark(Mark([InkVertex(Float64(i),30,4)],0x773344FF))
    cost(doc,Attribute.RGB,1000000)
    cost(doc,Attribute.STROKE,1000000)
    var fills = Studio()
    var ramp = Gradient(0xF0C012FF,1,3,20,5)
    ramp.stops.insert(0,0.5,0x1412DDFF,181)
    for _ in range(65536):
        rectangle(fills,0x773344FF,0x125e98FF,7,ramp)
    cost(fills,Attribute.PAINT,65536)


def main() raises:
    contracts()
    attributes()
    if len(argv()) > 1 and argv()[1] == "--million":
        large_scans()
