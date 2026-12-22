"""Headless comparison with the stock Canvas fixture. Optional evidence directory."""

from std.collections import List
from std.sys import argv
from std.testing import assert_equal, assert_true
from moxi import (
    App, Event, Point, Rect, Scene, SoftwareSceneRenderer, scene_from_paint,
    POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND,
)
from moxi_canvas import Camera, CanvasCommand, CanvasDocument, CanvasSnapshot, CanvasView, dispatch_canvas
from moxi_canvas.surface import ID_STRIDE
from baseline import EmptyChild, baseline, check_bounds, fixture, viewport
from packets import Action, Device, Packet, Source, decode, encode
from seats import SeatCanvas

comptime A = Device(0, 3, 1)
comptime B = Device(1, 3, 1)


def point(kind: Int, owner: Device, x: Float32, y: Float32, generation: Int = 1, pointer: Int = -1) -> Packet:
    var event = Event()
    event.kind = kind
    event.position = Point(x, y)
    event.pointer_id = pointer if pointer >= 0 else (11 if owner.seat == 0 else 22)
    return Packet(event, owner, generation, Source.MOUSE)


def pair() raises -> SeatCanvas:
    var board = SeatCanvas(fixture(), Camera(viewport()))
    assert_true(board.join(A))
    assert_true(board.join(B))
    return board^


def trace() -> List[Packet]:
    var rows = List[Packet]()
    rows.append(point(POINTER_DOWN_KIND, A, 50, 50))
    rows.append(point(POINTER_DOWN_KIND, B, 210, 110))
    rows.append(point(POINTER_MOVE_KIND, A, 80, 70))
    rows.append(point(POINTER_MOVE_KIND, B, 250, 140))
    rows.append(point(POINTER_UP_KIND, A, 80, 70))
    rows.append(point(POINTER_UP_KIND, B, 250, 140))
    return rows^


def publication(doc: CanvasDocument, selected: List[Int], mut geometry: String) raises -> Scene:
    var canvas = CanvasView[EmptyChild](doc, viewport())
    for target in selected:
        canvas.state.select(target, True)
    var app = App(canvas, Rect(-20, -100, 440, 430))
    return capture(app, geometry)


def capture(mut app: App[CanvasView[EmptyChild]], mut geometry: String) raises -> Scene:
    var doc = app.component.presentation_document()
    var scene = scene_from_paint(app.paint())
    for obj in doc.objects:
        var id = app.component.control_id(obj.id, ID_STRIDE - 1)
        var bounds = app.view.bounds_for(id)
        assert_equal(bounds.x, obj.bounds.x)
        assert_equal(bounds.y, obj.bounds.y)
        assert_equal(bounds.width, obj.bounds.width)
        assert_equal(bounds.height, obj.bounds.height)
        var matches = 0
        for i in range(scene.count()):
            var command = scene.command(i)
            if command.id == id:
                assert_equal(command.bounds.x, bounds.x)
                assert_equal(command.bounds.y, bounds.y)
                assert_equal(command.bounds.width, bounds.width)
                assert_equal(command.bounds.height, bounds.height)
                geometry += String(obj.id, "\t", id, "\t", command.bounds.x, "\t",
                                   command.bounds.y, "\t", command.bounds.width, "\t",
                                   command.bounds.height, "\n")
                matches += 1
        assert_equal(matches, 1)
    var overlay = app.component.scene()
    for i in range(overlay.count()):
        scene.append(overlay.command(i))
    return scene^


def render(scene: Scene) raises -> SoftwareSceneRenderer:
    var image = SoftwareSceneRenderer(400, 300)
    image.render_scene(scene)
    return image^


def selection(board: SeatCanvas) -> List[Int]:
    var selected = List[Int]()
    for i in range(len(board.seats)):
        ref state = board.seats[i].state
        if state.selected and state.focus not in selected:
            selected.append(state.focus)
    return selected^


def save(output: String, name: String, image: SoftwareSceneRenderer) raises:
    if output:
        with open(output + "/" + name + ".ppm", "w") as file:
            file.write(image.ppm())
    print(name, "software checksum", image.checksum())


def compare(output: String) raises:
    var board = pair()
    var stock = baseline()
    var wire = encode(trace())
    if output:
        with open(output + "/overlap.json", "w") as file:
            file.write(wire)
        with open(output + "/overlap.json", "r") as file:
            wire = String(file.read())
    var rows = decode(wire)
    assert_equal(encode(rows), encode(trace()))
    var draft = String()
    for i in range(len(rows)):
        _ = dispatch_canvas(stock, rows[i].event)
        assert_equal(board.dispatch(rows[i]), 1 + i % 2)
        var preview = board.preview()
        var a = preview.world_bounds(1)
        var b = preview.world_bounds(2)
        print("row", i, "preview A", a.x, a.y, "B", b.x, b.y,
              "selection", board.seats[0].state.selected, board.seats[1].state.selected,
              "cursor", board.shared.history.cursor)
        if i == 3:
            check_bounds(board.document, 1, 40, 40)
            check_bounds(board.document, 2, 200, 100)
            check_bounds(preview, 1, 70, 60)
            check_bounds(preview, 2, 240, 130)
            assert_equal(board.shared.history.cursor, 0)
            assert_true(board.seats[0].dragging() and board.seats[1].dragging())
            assert_equal(board.seats[0].state.selected, List[Int]([1]))
            assert_equal(board.seats[1].state.selected, List[Int]([2]))
            var header = String("node\tpanel\tx\ty\twidth\theight\n")
            var single = header
            var dual = header
            var before = render(capture(stock, single))
            var scene = publication(preview, selection(board), dual)
            var after = render(scene)
            if output:
                with open(output + "/single.tsv", "w") as file:
                    file.write(single)
                with open(output + "/dual.tsv", "w") as file:
                    file.write(dual)
            save(output, "single", before)
            save(output, "dual", after)
            board.paint_selections(scene, CanvasSnapshot(preview, board.shared.camera))
            var marked = render(scene)
            assert_true(marked.pixel(84, 61).blue > 0.9)
            assert_true(marked.pixel(298, 131).red > 0.9)
            assert_true(marked.pixel(307, 131).red > 0.9)
            save(output, "selections", marked)
            draft = after.ppm()
            # Probe both vacated areas and newly occupied panel interiors,
            # away from headers, corners, selection handles and minimap.
            assert_true(before.pixel(50, 100).blue > after.pixel(50, 100).blue)
            assert_true(before.pixel(135, 100).blue < after.pixel(135, 100).blue)
            assert_true(after.pixel(210, 155).blue < after.pixel(310, 155).blue)
        elif i == 4:
            check_bounds(board.document, 1, 70, 60)
            check_bounds(board.document, 2, 200, 100)
            check_bounds(preview, 2, 240, 130)
            assert_equal(board.shared.history.cursor, 1)
            assert_true(board.seats[1].dragging())
    check_bounds(stock.component.document, 1, 40, 40)
    check_bounds(stock.component.document, 2, 240, 130)
    assert_equal(stock.component.state.history.cursor, 1)
    check_bounds(board.document, 1, 70, 60)
    check_bounds(board.document, 2, 240, 130)
    assert_equal(board.shared.history.cursor, 2)
    assert_equal(len(board.shared.history.before), 2)
    var geometry = String()
    assert_true(render(publication(board.document, selection(board), geometry)).ppm() == draft)
    assert_true(board.travel(CanvasCommand.UNDO))
    check_bounds(board.document, 1, 70, 60)
    check_bounds(board.document, 2, 200, 100)
    assert_true(board.travel(CanvasCommand.UNDO))
    check_bounds(board.document, 1, 40, 40)
    check_bounds(board.document, 2, 200, 100)
    assert_true(not board.travel(CanvasCommand.UNDO))
    assert_true(board.travel(CanvasCommand.REDO))
    assert_true(board.travel(CanvasCommand.REDO))
    assert_true(not board.travel(CanvasCommand.REDO))
    assert_true(render(publication(board.document, selection(board), geometry)).ppm() == draft)
    print("PASS paired replay, captured panels, pixels, two undo/redo steps")


def conflict() raises:
    var board = pair()
    # Both seats deliberately have pointer ID 11. B releases first even
    # though A owns the visible preview while the two gestures overlap.
    assert_equal(board.dispatch(point(POINTER_DOWN_KIND, A, 50, 50)), 1)
    assert_equal(board.dispatch(point(POINTER_DOWN_KIND, B, 60, 50, 1, 11)), 1)
    _ = board.dispatch(point(POINTER_MOVE_KIND, A, 80, 70))
    _ = board.dispatch(point(POINTER_MOVE_KIND, B, 50, 90, 1, 11))
    check_bounds(board.preview(), 1, 70, 60)
    assert_equal(board.dispatch(point(POINTER_UP_KIND, B, 50, 90, 1, 11)), 1)
    assert_equal(board.conflicts, 1)
    assert_true(not board.seats[0].dragging())
    assert_true(board.seats[0].state.is_selected(1) and board.seats[1].state.is_selected(1))
    assert_equal(board.dispatch(point(POINTER_UP_KIND, A, 80, 70)), -1)
    check_bounds(board.preview(), 1, 30, 80)
    assert_equal(board.shared.history.cursor, 1)
    assert_true(board.travel(CanvasCommand.UNDO))
    check_bounds(board.document, 1, 40, 40)
    assert_true(not board.travel(CanvasCommand.UNDO))
    print("PASS same pointer ID, same node, B wins revision, A canceled, one undo")


def cancel_and_disconnect() raises:
    var rows = trace()
    for unplug in range(2):
        var board = pair()
        for i in range(4):
            _ = board.dispatch(rows[i])
        if unplug:
            var off = Packet(Event(), A, 0, Source.MOUSE, Action.DISCONNECT)
            _ = board.dispatch(off)
            assert_true(not board.seats[0].connected)
            assert_true(not board.seats[0].state.selected)
            assert_true(not board.join(A))
            var fresh = Device(A.seat, A.device, A.epoch + 1)
            assert_true(board.join(fresh))
            assert_equal(board.dispatch(point(POINTER_DOWN_KIND, fresh, 50, 50)), 1)
            assert_equal(board.dispatch(rows[2]), -1)
            assert_equal(board.dispatch(rows[4]), -1)
            _ = board.dispatch(off)
            assert_true(board.seats[0].connected and board.seats[0].dragging())
            check_bounds(board.preview(), 1, 40, 40)
            _ = board.dispatch(point(POINTER_CANCEL_KIND, fresh, 0, 0))
        else:
            assert_equal(board.dispatch(point(POINTER_CANCEL_KIND, A, 0, 0)), 1)
            assert_true(board.seats[0].state.is_selected(1))
            assert_equal(board.dispatch(rows[4]), -1)
        assert_equal(board.shared.history.cursor, 0)
        check_bounds(board.preview(), 1, 40, 40)
        check_bounds(board.preview(), 2, 240, 130)
        # B keeps its original grab offset outside the viewport.
        assert_equal(board.dispatch(point(POINTER_MOVE_KIND, B, 430, 90)), 2)
        assert_equal(board.dispatch(point(POINTER_UP_KIND, B, 430, 90)), 2)
        check_bounds(board.document, 1, 40, 40)
        check_bounds(board.document, 2, 420, 80)
        assert_equal(board.shared.history.cursor, 1)
    print("PASS independent cancel/unplug, stale epoch, other capture outside viewport")


def retirement() raises:
    var board = pair()
    var rows = trace()
    for i in range(4):
        _ = board.dispatch(rows[i])
    assert_true(board.retire(1))
    assert_true(not board.retire(1))
    assert_true(not board.seats[0].dragging() and not board.seats[0].state.selected)
    assert_true(1 not in board.document.object_index)
    assert_equal(board.dispatch(rows[4]), -1)
    assert_equal(board.dispatch(rows[5]), 2)
    check_bounds(board.document, 2, 240, 130)
    assert_equal(board.shared.history.cursor, 2)
    assert_true(board.travel(CanvasCommand.UNDO))
    assert_true(board.travel(CanvasCommand.UNDO))
    check_bounds(board.document, 1, 40, 40)
    # Undo resurrected the same numeric ID. Old down, move and up must
    # neither revive the old capture nor end a new one.
    assert_equal(board.dispatch(rows[0]), -1)
    assert_equal(board.dispatch(point(POINTER_DOWN_KIND, A, 50, 50, 2)), 1)
    assert_equal(board.dispatch(rows[2]), -1)
    assert_equal(board.dispatch(rows[4]), -1)
    check_bounds(board.preview(), 1, 40, 40)
    assert_equal(board.dispatch(point(POINTER_MOVE_KIND, A, 55, 55, 2)), 1)
    assert_equal(board.dispatch(point(POINTER_UP_KIND, A, 55, 55, 2)), 1)
    check_bounds(board.document, 1, 45, 45)
    assert_equal(board.shared.history.cursor, 1)
    assert_true(not board.travel(CanvasCommand.REDO))
    print("PASS retirement, resurrection, stale generation, surviving B, redo truncation")


def rebase() raises:
    var board = pair()
    var rows = trace()
    for i in range(5):
        _ = board.dispatch(rows[i])
    assert_equal(board.dispatch(point(POINTER_MOVE_KIND, B, 260, 150)), 2)
    check_bounds(board.preview(), 2, 250, 140)
    _ = board.dispatch(point(POINTER_CANCEL_KIND, B, 260, 150))
    check_bounds(board.document, 1, 70, 60)
    check_bounds(board.document, 2, 200, 100)
    assert_equal(board.shared.history.cursor, 1)
    # Changing the history cursor during a new drag invalidates capture.
    _ = board.dispatch(point(POINTER_DOWN_KIND, B, 210, 110, 2))
    assert_true(board.seats[1].dragging())
    assert_true(board.travel(CanvasCommand.UNDO))
    assert_equal(board.dispatch(point(POINTER_UP_KIND, B, 260, 150, 2)), -1)
    assert_true(board.travel(CanvasCommand.REDO))
    check_bounds(board.document, 1, 70, 60)
    print("PASS motion and cancel after peer commit, undo interrupts capture")


def zoom_and_click() raises:
    var camera = Camera(viewport())
    camera.zoom = 2
    var board = SeatCanvas(fixture(), camera)
    assert_true(board.join(A) and board.join(B))
    assert_equal(board.dispatch(point(POINTER_DOWN_KIND, A, 90, 90)), 1)
    _ = board.dispatch(point(POINTER_MOVE_KIND, A, 130, 110))
    check_bounds(board.preview(), 1, 60, 50)
    # B hits only the translated header. A click is not a winning edit.
    assert_equal(board.dispatch(point(POINTER_DOWN_KIND, B, 265, 110)), 1)
    assert_equal(board.dispatch(point(POINTER_UP_KIND, B, 265, 110)), 1)
    assert_true(board.seats[0].dragging())
    assert_equal(board.shared.history.cursor, 0)
    assert_equal(board.dispatch(point(POINTER_UP_KIND, A, 130, 110)), 1)
    check_bounds(board.document, 1, 60, 50)
    assert_equal(board.shared.history.cursor, 1)
    assert_equal(board.conflicts, 0)
    print("PASS zoomed preview hit, click preserves peer gesture and revision")


def ordinary() raises:
    var board = SeatCanvas(fixture(), Camera(viewport()), merged=True)
    assert_true(not board.join(B))
    var stock = baseline()
    var rows = trace()
    for i in range(0, 6, 2):
        var event = rows[i].event
        event.pointer_id = 0
        _ = dispatch_canvas(stock, event)
        assert_equal(board.mouse(event), 1)
        var expected = stock.component.presentation_document()
        var actual = board.preview()
        for obj in expected.objects:
            check_bounds(actual, obj.id, obj.bounds.x, obj.bounds.y)
        assert_equal(board.seats[0].state.selected, stock.component.state.selected)
        assert_equal(board.shared.history.cursor, stock.component.state.history.cursor)
    assert_equal(board.shared.history.cursor, 1)
    check_bounds(board.document, 1, 70, 60)
    # A click below Canvas's drag threshold selects without an edit.
    _ = board.mouse(rows[1].event)
    _ = board.mouse(point(POINTER_MOVE_KIND, B, 211, 111).event)
    _ = board.mouse(point(POINTER_UP_KIND, B, 211, 111).event)
    assert_true(board.seats[0].state.is_selected(2))
    assert_equal(board.shared.history.cursor, 1)
    _ = board.mouse(rows[1].event)
    _ = board.mouse(rows[3].event)
    assert_equal(board.mouse(rows[1].event), -1)
    assert_equal(board.mouse(rows[5].event), -1)
    check_bounds(board.document, 2, 200, 100)
    assert_true(board.travel(CanvasCommand.UNDO))
    check_bounds(board.document, 1, 40, 40)
    assert_true(not board.travel(CanvasCommand.UNDO))
    print("PASS one mouse matches stock, click and ambiguous double-down add no history")


def main() raises:
    compare(argv()[1] if len(argv()) > 1 else "")
    conflict()
    cancel_and_disconnect()
    retirement()
    rebase()
    zoom_and_click()
    ordinary()
