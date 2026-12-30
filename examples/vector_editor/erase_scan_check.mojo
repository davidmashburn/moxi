"""Exercise the app eraser as well as failure and budget behavior of the cursor."""
from std.testing import assert_equal, assert_true
from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.erase_scan import ProgressiveEraser
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio
from moxi_vector.shapes import shape_path, ShapeKind
from eraser import Eraser


def add_circle(mut document: Studio, x: Float64) raises:
    var path = shape_path(ShapeKind.ELLIPSE, x, 0, x+32, 32, ellipse_segments=4)
    document.append_curve(path^, UInt32(0x253656FF), 1, 0)


def main() raises:
    var doc = Studio()
    add_circle(doc, 0)
    add_circle(doc, 60)
    var scan = ProgressiveEraser(doc, 0, 16, 1, max_segments=1)
    assert_true(scan.enqueue(0, 16))
    assert_true(not scan.enqueue(60, 16))
    assert_true(not scan.advance(doc, 0, 0))
    assert_equal(scan.position, 2)
    assert_true(not scan.advance(doc))
    assert_true(scan.enqueue(60, 16))
    scan.seal()
    assert_true(not scan.advance(doc, 1, 8192))
    assert_true(scan.advance(doc))
    var hits = scan.take_result(doc)
    assert_equal(len(hits), 2)
    assert_equal(hits[0], 0)
    assert_equal(hits[1], 1)
    assert_equal(doc.visible_count(), 2)
    var failed = False
    try:
        _ = scan.take_result(doc)
    except:
        failed = True
    assert_true(failed)
    var stale = ProgressiveEraser(doc, 0, 16, 1)
    stale.seal()
    var revision = doc.revision
    assert_true(doc.visibility_bytes > 0)
    doc.release_visibility()
    doc.release_visibility()
    assert_equal(doc.visibility_bytes, 0)
    assert_equal(doc.revision, revision)
    assert_equal(doc.layers[0].visibility.retained_bytes(), 0)
    failed = False
    try:
        _ = stale.advance(doc)
    except:
        failed = True
    assert_true(failed)
    var fail_limit = ProgressiveEraser(doc, 0, 16, 1, max_results=1)
    _ = fail_limit.enqueue(60, 16)
    fail_limit.seal()
    failed = False
    try:
        _ = fail_limit.advance(doc)
    except:
        failed = True
    assert_true(failed)
    assert_equal(doc.visible_count(), 2)

    var count = 100000 if len(argv()) > 1 and argv()[1] == "--large" else 8192
    for _ in range(count-2):
        add_circle(doc, 0)
    var tool = Eraser()
    var tap = InkSample(1, 0, 16)
    assert_true(not tool.begin(doc, tap, 1))
    assert_true(tool.pending)
    assert_true(not tool.advance(doc))
    tool.cancel(doc)
    assert_equal(doc.visible_count(), count)
    assert_true(not tool.begin(doc, tap, 1))
    assert_true(not tool.sweep(doc, tap))
    tool.seal(doc)
    var frames = 0
    var slowest: UInt64 = 0
    while True:
        var start = perf_counter_ns()
        var done = tool.advance(doc)
        slowest = max(slowest, UInt64(perf_counter_ns()-start))
        frames += 1
        if done:
            break
        assert_true(frames < count and not tool.failed and not doc.marks[count-1].hidden)
    assert_equal(len(tool.hits), count-1)
    assert_equal(tool.hits[0], count-1)
    assert_equal(tool.hits[len(tool.hits)-1], 0)
    assert_true(not doc.marks[1].hidden)
    tool.finish(doc)
    assert_equal(doc.visible_count(), 1)
    doc.undo()
    assert_equal(doc.visible_count(), count)
    doc.redo()
    assert_equal(doc.visible_count(), 1)
    print("PASS eraser rollback, invalidation, queue, dense commit, undo/redo", count, frames, "max ns", slowest)
