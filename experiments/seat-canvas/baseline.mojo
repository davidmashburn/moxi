"""Replay overlapping pointer IDs through the existing single-session canvas."""

from moxi import App, ColumnView, Component, Event, Point, Rect
from moxi.event import POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND
from moxi_canvas import (
    CanvasCommand, CanvasDocument, CanvasObject, CanvasView, SessionKind,
    dispatch_canvas, invoke_canvas,
)


comptime OBJECT_A = 1
comptime OBJECT_B = 2
comptime POINTER_A = 11
comptime POINTER_B = 22
comptime MOUSE = 0


def viewport() -> Rect:
    return Rect(0, 0, 400, 300)


def fixture() raises -> CanvasDocument:
    var document = CanvasDocument()
    document.add(CanvasObject(OBJECT_A, Rect(40, 40, 80, 80), "A"))
    document.add(CanvasObject(OBJECT_B, Rect(200, 100, 80, 80), "B"))
    return document^


struct EmptyChild(Component):
    def __init__(out self):
        pass

    def build(self, bounds: Rect) -> ColumnView:
        return ColumnView(bounds, 0, 0)


def baseline() raises -> App[CanvasView[EmptyChild]]:
    var surface = CanvasView[EmptyChild](fixture(), viewport())
    # Account for the margins around CanvasView's viewport in its root layout.
    var canvas = viewport()
    return App(surface, Rect(canvas.x - 20, canvas.y - 100, canvas.width + 40, canvas.height + 130))


def check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def check_bounds(document: CanvasDocument, object_id: Int, x: Float32, y: Float32) raises:
    var bounds = document.world_bounds(object_id)
    check(bounds.x == x and bounds.y == y and bounds.width == 80 and bounds.height == 80,
          String("unexpected rectangle ", object_id, " at ", bounds.x, ",", bounds.y,
                 " with size ", bounds.width, "×", bounds.height))


def report(canvas: CanvasView[EmptyChild], label: String):
    var a = canvas.document.world_bounds(OBJECT_A)
    var b = canvas.document.world_bounds(OBJECT_B)
    var preview = canvas.presentation_document()
    var draft_a = preview.world_bounds(OBJECT_A)
    var draft_b = preview.world_bounds(OBJECT_B)
    print(label, "committed A", a.x, a.y, a.width, a.height,
          "B", b.x, b.y, b.width, b.height,
          "preview A", draft_a.x, draft_a.y, "B", draft_b.x, draft_b.y,
          "selection", canvas.state.selected, "pointer", canvas.state.pointer,
          "history cursor", canvas.state.history.cursor,
          "entries", len(canvas.state.history.titles))


def step(mut app: App[CanvasView[EmptyChild]], label: String, kind: Int, pointer_id: Int, x: Float32, y: Float32):
    var event = Event()
    event.kind = kind
    event.pointer_id = pointer_id
    event.position = Point(x, y)
    _ = dispatch_canvas(app, event)
    report(app.component, label)


def check_selection(canvas: CanvasView[EmptyChild], object_id: Int) raises:
    check(len(canvas.state.selected) == 1 and canvas.state.is_selected(object_id),
          String("unexpected selection, expected ", object_id))


def check_history(mut app: App[CanvasView[EmptyChild]], object_id: Int) raises:
    check_selection(app.component, object_id)
    check(app.component.state.session == SessionKind.IDLE and app.component.state.pointer == -1,
          "pointer up should end the session")
    check(app.component.state.history.cursor == 1 and len(app.component.state.history.titles) == 1,
          "expected one committed history entry")
    print("history title", app.component.state.history.titles[0])
    check(invoke_canvas(app, CanvasCommand.UNDO), "undo should apply")
    report(app.component, "undo")
    check_bounds(app.component.document, OBJECT_A, 40, 40)
    check_bounds(app.component.document, OBJECT_B, 200, 100)
    check(app.component.state.history.cursor == 0, "undo should rewind the history cursor")
    check_selection(app.component, object_id)
    check(invoke_canvas(app, CanvasCommand.REDO), "redo should apply")
    report(app.component, "redo")
    check(app.component.state.history.cursor == 1, "redo should restore the history cursor")
    check_selection(app.component, object_id)


def overlap() raises:
    var app = baseline()
    report(app.component, "overlap start")
    step(app, "down A", POINTER_DOWN_KIND, POINTER_A, 50, 50)
    check_selection(app.component, OBJECT_A)
    check(app.component.state.pointer == POINTER_A, "first down should own the session")
    step(app, "down B", POINTER_DOWN_KIND, POINTER_B, 210, 110)
    check_selection(app.component, OBJECT_B)
    check(app.component.state.pointer == POINTER_B, "second down should replace the first session")
    step(app, "move A", POINTER_MOVE_KIND, POINTER_A, 80, 70)
    check(not app.component.state.active, "first pointer should no longer drive the preview")
    step(app, "move B", POINTER_MOVE_KIND, POINTER_B, 250, 140)
    check_bounds(app.component.presentation_document(), OBJECT_A, 40, 40)
    check_bounds(app.component.presentation_document(), OBJECT_B, 240, 130)
    step(app, "up A", POINTER_UP_KIND, POINTER_A, 80, 70)
    check(app.component.state.pointer == POINTER_B and app.component.state.history.cursor == 0,
          "first release should leave B's preview and history untouched")
    check_bounds(app.component.document, OBJECT_B, 200, 100)
    step(app, "up B", POINTER_UP_KIND, POINTER_B, 250, 140)
    check_bounds(app.component.document, OBJECT_A, 40, 40)
    check_bounds(app.component.document, OBJECT_B, 240, 130)
    check_history(app, OBJECT_B)
    check_bounds(app.component.document, OBJECT_A, 40, 40)
    check_bounds(app.component.document, OBJECT_B, 240, 130)


def ordinary_mouse() raises:
    var app = baseline()
    report(app.component, "mouse start")
    step(app, "down mouse", POINTER_DOWN_KIND, MOUSE, 50, 50)
    step(app, "move mouse", POINTER_MOVE_KIND, MOUSE, 80, 70)
    check_bounds(app.component.presentation_document(), OBJECT_A, 70, 60)
    check_bounds(app.component.presentation_document(), OBJECT_B, 200, 100)
    check_bounds(app.component.document, OBJECT_A, 40, 40)
    step(app, "up mouse", POINTER_UP_KIND, MOUSE, 80, 70)
    check_bounds(app.component.document, OBJECT_A, 70, 60)
    check_bounds(app.component.document, OBJECT_B, 200, 100)
    check_history(app, OBJECT_A)
    check_bounds(app.component.document, OBJECT_A, 70, 60)
    check_bounds(app.component.document, OBJECT_B, 200, 100)


def main() raises:
    overlap()
    ordinary_mouse()
    print("single-session canvas baseline passed")
