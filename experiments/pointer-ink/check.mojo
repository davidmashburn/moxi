"""Headless input, history and pixel contracts. Optional argument is an evidence directory."""

from std.collections import List
from std.sys import argv
from std.testing import assert_equal, assert_true
from moxi import (
    ColumnView,
    DRAG_UPDATE_KIND,
    Event,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Point,
    Rect,
)
from moxi.event_replay import EventReplay, event_replay_from_json
from moxi.software import SoftwareSceneRenderer
from moxi.targets import WebBackend
from ink import InkSurface, replay
from packets import Action, Device, Packet, Sample, Source, decode, encode

comptime A = Device(0, 3, 1)
comptime B = Device(1, 3, 1)
comptime C = Device(0, 4, 1)


def pads() -> ColumnView:
    var view = ColumnView(Rect(0, 0, 240, 140), 8, 4)
    view.add_canvas(1, "Upper", 40)
    view.add_canvas(2, "Lower", 40)
    view.layout()
    return view^


def point(
    kind: Int,
    owner: Device,
    x: Float32,
    y: Float32,
    generation: Int = 1,
    pointer: Int = 17,
    source: Source = Source.PEN,
) -> Packet:
    var event = WebBackend().pointer(
        kind,
        Point(x, y),
        pointer,
        0 if kind == POINTER_UP_KIND else 1,
    )
    return Packet(event, owner, generation, source)


def correction(owner: Device, id: Int, pressure: Float32, generation: Int = 1) -> Packet:
    var event = Event()
    event.pointer_id = 17
    var packet = Packet(event, owner, generation, Source.PEN, Action.CORRECT)
    packet.samples.append(Sample(id, 0, 0, 0, True, pressure))
    return packet^


def control(action: Action, owner: Device = A) -> Packet:
    return Packet(Event(), owner, 0, Source.PEN, action)


def legacy_routes(view: ColumnView) raises:
    var archive: String
    with open("experiments/event-replay/events.json", "r") as file:
        archive = String(file.read().strip())
    var old = event_replay_from_json(archive)
    assert_equal(old.to_json(), archive)
    var ink = InkSurface()
    for event in old.events:
        assert_equal(ink.legacy(view, event), -1)
    var web = WebBackend()
    var trace = EventReplay()
    var a = Point(10, 10)
    var b = Point(10, 54)
    var outside = Point(500, 500)
    trace.append(web.pointer(POINTER_DOWN_KIND, a, 17, 1))
    trace.append(web.pointer(POINTER_DOWN_KIND, b, 29, 1))
    trace.append(web.pointer(POINTER_MOVE_KIND, outside, 17, 1))
    trace.append(web.pointer(POINTER_UP_KIND, a, 17))
    trace.append(web.pointer(POINTER_MOVE_KIND, outside, 29, 1))
    trace.append(web.pointer(POINTER_UP_KIND, b, 29))
    var decoded = event_replay_from_json(trace.to_json())
    var expected = List[Int]([1, 2, 1, 1, 2, 2])
    for i in range(len(decoded.events)):
        var event = decoded.events[i]
        var observed = ink.legacy(view, event)
        print("legacy", event.pointer_id, "kind", event.kind, "target", observed)
        assert_equal(observed, expected[i])
    ink.finish_frame()
    assert_equal(len(ink.document.strokes), 2)
    assert_true(replay(view, trace.to_json(), legacy=True).document == ink.document)
    for kind in [POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND]:
        assert_equal(ink.legacy(view, web.pointer(kind, a)), 1)
    ink.finish_frame()
    assert_equal(ink.document.strokes[2].points[0].width(), Float32(3))
    assert_equal(ink.legacy(view, web.pointer(POINTER_DOWN_KIND, a)), 1)
    assert_equal(ink.legacy(view, web.pointer(POINTER_DOWN_KIND, b)), -1)
    assert_equal(ink.legacy(view, web.pointer(POINTER_UP_KIND, b)), -1)
    ink.finish_frame()
    assert_equal(len(ink.document.strokes), 3)
    print("PASS existing archive, default mouse and interleaved legacy IDs")


def fixture() -> List[Packet]:
    var rows = List[Packet]()
    var down = point(POINTER_DOWN_KIND, A, 20, 28)
    down.samples.append(Sample(0, 100, 20, 28, True, 0))
    rows.append(down^)
    rows.append(point(POINTER_DOWN_KIND, B, 20, 72))
    var batch = point(DRAG_UPDATE_KIND, A, 160, 26)
    batch.samples.append(Sample(1, 110, 60, 28, True, 0))
    batch.samples.append(Sample(2, 115, 100, 28, False, 0))
    batch.samples.append(Sample(3, 120, 130, 18, True, 0.5))
    batch.samples.append(Sample(4, 130, 160, 26, True, 0.75))
    rows.append(batch^)
    rows.append(point(POINTER_MOVE_KIND, B, 85, 83))
    rows.append(point(POINTER_UP_KIND, A, 215, 74))
    rows.append(correction(A, 2, 1))
    rows.append(point(DRAG_UPDATE_KIND, B, 155, 65))
    rows.append(control(Action.FRAME_END))
    rows.append(point(POINTER_UP_KIND, B, 215, 80))
    rows.append(control(Action.FRAME_END))
    return rows^


def render(ink: InkSurface, view: ColumnView) raises -> SoftwareSceneRenderer:
    var renderer = SoftwareSceneRenderer(240, 140)
    renderer.render_scene(ink.scene(view))
    return renderer^


def replay_ink(view: ColumnView, output: String) raises:
    var wire = encode(fixture())
    var rows = decode(wire)
    assert_equal(encode(rows), wire)
    var ink = InkSurface()
    var expected = List[Int]([1, 2, 1, 2, 1, 1, 2, -1, 2, -1])
    for i in range(len(rows)):
        assert_equal(ink.dispatch(view, rows[i]), expected[i])
        if i == 4:
            assert_equal(len(ink.capture.entries), 1)
            assert_equal(len(ink.document.strokes), 0)
            assert_true(render(ink, view).pixel(80, 31).alpha == 0)
        elif i == 5:
            assert_true(render(ink, view).pixel(80, 31).alpha == 1)
        elif i == 7:
            assert_equal(len(ink.document.strokes), 1)
            assert_equal(ink.dispatch(view, correction(A, 2, 0)), -1)
    assert_equal(len(ink.capture.entries), 0)
    assert_equal(len(ink.document.strokes), 2)
    var a = ink.document.strokes[0]
    assert_equal(len(a.points), 6)
    assert_equal(a.points[1].width(), Float32(1))
    assert_equal(a.points[2].width(), Float32(9))
    assert_equal(a.points[2].micros, 115)
    assert_equal(a.points[2].x, Float32(100))
    assert_equal(ink.document.strokes[1].points[1].width(), Float32(3))
    var image = render(ink, view)
    assert_true(image.pixel(80, 31).blue > 0.7)
    assert_true(image.pixel(40, 31).alpha == 0)
    assert_true(image.pixel(85, 83).red > 0.7)
    assert_true(image.pixel(215, 74).alpha == 0)  # A crossed into B, clipped.
    assert_true(ink.history.undo(ink.document))
    assert_equal(len(ink.document.strokes), 1)
    assert_true(render(ink, view).pixel(85, 83).alpha == 0)
    assert_true(ink.history.undo(ink.document))
    assert_true(not ink.history.undo(ink.document))
    assert_true(ink.history.redo(ink.document))
    assert_true(ink.history.redo(ink.document))
    assert_equal(render(ink, view).ppm(), image.ppm())
    if output:
        with open(output + "/interleaved.json", "w") as file:
            file.write(wire)
        with open(output + "/interleaved.json", "r") as file:
            wire = String(file.read())
    var fresh = replay(view, wire)
    assert_true(fresh.document == ink.document)
    assert_equal(render(fresh, view).ppm(), image.ppm())
    if output:
        with open(output + "/ink.ppm", "w") as file:
            file.write(render(fresh, view).ppm())
    print("PASS rich round trip, pressure 0/absent/corrected widths 1/3/9, clip, undo x2, redo x2")
    print("software checksum", image.checksum())


def independent_cancel(view: ColumnView) raises:
    var ink = InkSurface()
    assert_equal(ink.dispatch(view, point(POINTER_DOWN_KIND, A, 20, 28)), 1)
    assert_equal(ink.dispatch(view, point(POINTER_DOWN_KIND, B, 20, 72)), 2)
    assert_equal(ink.dispatch(view, point(DRAG_UPDATE_KIND, A, 80, 28)), 1)
    assert_equal(ink.dispatch(view, point(POINTER_UP_KIND, B, 120, 72)), 2)
    ink.finish_frame()
    var before = render(ink, view)
    assert_true(before.pixel(60, 28).alpha == 1 and before.pixel(60, 72).alpha == 1)
    assert_equal(ink.dispatch(view, point(POINTER_CANCEL_KIND, A, 80, 28)), 1)
    ink.finish_frame()
    var after = render(ink, view)
    assert_true(after.pixel(60, 28).alpha == 0 and after.pixel(60, 72).alpha == 1)
    assert_equal(ink.document.strokes[0].contact.owner.seat, B.seat)
    assert_true(ink.history.undo(ink.document))
    assert_true(not ink.history.undo(ink.document))
    assert_true(ink.history.redo(ink.document))
    assert_equal(render(ink, view).ppm(), after.ppm())
    print("PASS A begins, B commits, A cancels, only B is undoable")


def reuse_and_disconnect(view: ColumnView) raises:
    var ink = InkSurface()
    var reconnect = Device(A.seat, A.device, A.epoch + 1)
    var rows = List[Packet]()
    rows.append(point(POINTER_DOWN_KIND, A, 20, 28))
    rows.append(point(POINTER_DOWN_KIND, A, 25, 28, pointer=18))
    rows.append(point(POINTER_DOWN_KIND, B, 20, 72))
    rows.append(point(POINTER_DOWN_KIND, C, 25, 28))
    rows.append(control(Action.DISCONNECT, A))
    rows.append(point(POINTER_DOWN_KIND, reconnect, 30, 28))
    rows.append(control(Action.DISCONNECT, A))
    rows.append(point(POINTER_DOWN_KIND, A, 30, 28))
    rows.append(point(POINTER_UP_KIND, A, 25, 72))
    rows.append(correction(A, 0, 1))
    rows.append(point(POINTER_CANCEL_KIND, reconnect, 25, 72))
    rows.append(point(POINTER_DOWN_KIND, reconnect, 35, 72, 2))
    rows.append(point(POINTER_CANCEL_KIND, reconnect, 25, 72))
    rows.append(point(POINTER_UP_KIND, reconnect, 25, 72))
    rows.append(correction(reconnect, 0, 1))
    rows.append(point(POINTER_DOWN_KIND, reconnect, 20, 28))
    rows.append(point(POINTER_UP_KIND, reconnect, 120, 72, 2))
    rows.append(point(POINTER_DOWN_KIND, reconnect, 35, 28, 3))
    rows.append(correction(reconnect, 0, 1, 2))
    rows.append(point(POINTER_UP_KIND, reconnect, 120, 28, 3))
    rows.append(point(POINTER_MOVE_KIND, C, 120, 72))
    rows.append(point(POINTER_CANCEL_KIND, C, 120, 72))
    rows.append(point(POINTER_UP_KIND, B, 150, 72))
    rows.append(control(Action.FRAME_END))
    var expected = List[Int](
        [
            1,
            1,
            2,
            1,
            -1,
            1,
            -1,
            -1,
            -1,
            -1,
            1,
            2,
            -1,
            -1,
            -1,
            -1,
            2,
            1,
            2,
            1,
            1,
            1,
            2,
            -1,
        ]
    )
    var replay = decode(encode(rows))
    assert_equal(len(replay), len(expected))
    for i in range(len(replay)):
        assert_equal(ink.dispatch(view, replay[i]), expected[i])
        if i == 4:
            assert_equal(len(ink.capture.entries), 2)
        elif i == 18:
            assert_true(not ink.active[len(ink.active) - 1].points[0].has_pressure)
    assert_equal(len(ink.capture.entries), 0)
    assert_equal(len(ink.document.strokes), 3)
    assert_equal(ink.document.strokes[0].points[0].width(), Float32(9))
    assert_equal(ink.document.strokes[1].points[0].width(), Float32(3))
    assert_equal(ink.document.strokes[2].contact.owner.seat, B.seat)
    for count in [2, 1, 0]:
        assert_true(ink.history.undo(ink.document))
        assert_equal(len(ink.document.strokes), count)
    assert_true(not ink.history.undo(ink.document))
    print("PASS disconnect scoped to two contacts, stale epochs and reused generations isolated")


def merged_mouse(view: ColumnView) raises:
    var ink = InkSurface()
    var rows = List[Packet]()
    var merged = Source.MERGED_MOUSE
    rows.append(point(POINTER_DOWN_KIND, A, 20, 28, 1, 17, merged))
    rows.append(point(POINTER_DOWN_KIND, B, 20, 72, 2, 29, merged))
    rows.append(point(POINTER_MOVE_KIND, B, 100, 72, 2, 29, merged))
    rows.append(point(POINTER_UP_KIND, B, 100, 72, 2, 29, merged))
    rows.append(point(POINTER_MOVE_KIND, A, 100, 28, 1, 17, merged))
    rows.append(point(POINTER_UP_KIND, A, 125, 28, 1, 17, merged))
    var expected = List[Int]([1, -1, -1, -1, 1, 1])
    var replay = decode(encode(rows))
    for i in range(len(replay)):
        assert_equal(replay[i].event.pointer_id, 0)
        assert_equal(replay[i].contact.owner.seat, 0)
        assert_equal(ink.dispatch(view, replay[i]), expected[i])
        assert_true(len(ink.capture.entries) <= 1)
    ink.finish_frame()
    assert_equal(len(ink.document.strokes), 1)
    assert_equal(len(ink.document.strokes[0].points), 3)
    # Same generation and ID as well. An ambiguous second down must not
    # graft B's drag or release onto A's preview.
    for owner in [A, B]:
        _ = ink.dispatch(view, point(POINTER_DOWN_KIND, owner, 20, 28, 3, 0, merged))
    assert_equal(ink.dispatch(view, point(POINTER_MOVE_KIND, B, 90, 72, 3, 0, merged)), -1)
    assert_equal(ink.dispatch(view, point(POINTER_UP_KIND, B, 120, 72, 3, 0, merged)), -1)
    ink.finish_frame()
    assert_equal(len(ink.capture.entries), 0)
    assert_equal(len(ink.document.strokes), 1)
    print("PASS merged mouse has one pointer, indistinguishable double-down cancels safely")


def rejection(view: ColumnView) raises:
    var ink = InkSurface()
    assert_equal(ink.dispatch(view, point(POINTER_MOVE_KIND, A, 20, 28)), -1)
    assert_equal(ink.dispatch(view, point(POINTER_DOWN_KIND, A, 20, 28)), 1)
    var invalid = List[Packet]()
    var batch = point(POINTER_MOVE_KIND, A, 80, 28)
    batch.samples.append(Sample(1, 100, 40, 28, True, 1))
    batch.samples.append(Sample(2, 99, 80, 28, True, 1))
    invalid.append(batch^)
    var patch = correction(A, 0, 1)
    patch.samples.append(Sample(5, 0, 0, 0, True, 0))
    invalid.append(patch^)
    invalid.append(correction(A, 0, 1.1))
    for i in range(len(invalid)):
        var rejected = False
        try:
            _ = ink.dispatch(view, invalid[i])
        except:
            rejected = True
        assert_true(rejected)
        assert_equal(len(ink.active[0].points), 1)
        assert_true(not ink.active[0].points[0].has_pressure)
    assert_equal(ink.dispatch(view, correction(A, 0, 0.5)), 1)
    assert_equal(ink.active[0].points[0].width(), Float32(5))
    var disabled = pads()
    disabled.set_enabled(1, False)
    assert_equal(ink.dispatch(disabled, point(POINTER_UP_KIND, A, 20, 28)), -1)
    ink.finish_frame()
    assert_equal(len(ink.capture.entries), 0)
    assert_true(not ink.history.can_undo(ink.document))
    var wire = encode(fixture())
    for bad in [
        "[2,[]]",
        "[1,[[]]]",
        wire + "x",
        wire.replace("[0,100,1101004800,1105199104,1,", "[0,100,1101004800,1105199104,2,"),
    ]:
        var rejected = False
        try:
            _ = decode(bad)
        except:
            rejected = True
        assert_true(rejected)
    print("PASS hover ignored, malformed packets atomic, disabled target canceled")


def main() raises:
    var view = pads()
    independent_cancel(view)
    legacy_routes(view)
    replay_ink(view, argv()[1] if len(argv()) > 1 else "")
    reuse_and_disconnect(view)
    merged_mouse(view)
    rejection(view)
