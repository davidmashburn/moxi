"""Prepare a disposable artist with a nearly full outgoing snapshot."""

from std.testing import assert_equal, assert_true
from ymo.any import any_int
from ymo.doc import Doc, Edit, transact, map_set_edit
from live import Live
from peers import MAX_FRAME
from replica import LEFT_WING, RIGHT_WING
from workspace import CORAL, IRIS


@no_inline
def _history(writer: Int, count: Int) raises -> List[UInt8]:
    # One ymo transaction, alternating keys so consecutive deleted items
    # do not fold into one run of assignments to the same map entry.
    var doc = Doc(writer, "ink.fills", "map")
    var edits = List[Edit]()
    for i in range(count):
        var left = i % 2 == 0
        var rgb = CORAL if left else IRIS
        if i + 2 < count:
            rgb -= i + 1
        edits.append(map_set_edit("upper-left" if left else "upper-right", any_int(rgb)))
    _ = transact(doc, edits)
    assert_equal(doc.state(writer), count)
    return doc.encode_update()


@no_inline
def load_history(mut app: Live) raises -> Int:
    var writer = 0x60000001
    if writer == app.w.a.replica._doc.store.client_id:
        writer += 1
    # At this scale clocks and block counts have two-byte varuints, the
    # update length has three. Measure the stride, then check the projection.
    var sample = 2048
    var n = len(_history(writer, sample))
    var stride = len(_history(writer, sample + 1)) - n
    var spare = MAX_FRAME - app._mail._route.frame_size(n)
    assert_true(stride > 0 and spare > 0)
    var count = sample + spare // stride
    assert_true(count < 10000)
    app.w.a.replica.receive(_history(writer, count))
    assert_equal(app.w.a.replica.color(LEFT_WING), CORAL)
    assert_equal(app.w.a.replica.color(RIGHT_WING), IRIS)
    app._local.save(app.w)
    var size = len(app.w.a.replica.update())
    var frame = app._mail._route.frame_size(size)
    print("Imported paints", count, "stride", stride, "update", size, "frame", frame)
    assert_true(frame <= MAX_FRAME and frame + stride > MAX_FRAME)
    assert_equal(len(app._mail._route.send(app.w.a.replica)), frame)
    return frame
