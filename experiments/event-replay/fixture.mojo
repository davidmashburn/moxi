"""Compare real scheduler delivery with lossless replay through App.dispatch."""

from std.sys import size_of
from std.testing import assert_equal, assert_true
from moxi import (
    App, ButtonControl, ColumnView, Component, COMPOSITION_UPDATE_KIND,
    CompositionEvent, DRAG_BEGIN_KIND, Event, TextInputControl,
    TextInputState, INVALIDATE_ALL, POINTER_CANCEL_KIND, POINTER_MOVE_KIND,
    Point, PointerEvent, Rect, ResizeEvent, Size, TASK_COMPLETED,
    TASK_RESULT_KIND, TaskEvent, TestRenderer,
)
from moxi.event_replay import EventReplay, event_replay_from_json, event_to_json
from moxi.paint import paint_rects_equal

comptime NAME_FIELD_ID = 2
comptime SUBMIT_BUTTON_ID = 4
comptime RESULT_ID = 3
comptime UNKNOWN_KIND = 999
comptime EDIT_ACTION = 101
comptime SUBMIT_ACTION = 102
comptime POINTER = 17
comptime SEARCH = 43


struct Recorder(Component):
    var field: TextInputState
    var last: Event
    var deliveries: Int
    var result: String

    def __init__(out self):
        self.field = TextInputState()
        self.last = Event()
        self.deliveries = 0
        self.result = ""

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8, 4)
        var editor = TextInputControl(NAME_FIELD_ID, self.field.text, self.field.cursor, 44)
        editor.set_composition(
            self.field.composition, self.field.composition_selection_start,
            self.field.composition_selection_end,
        )
        view.add(editor.node())
        view.add(ButtonControl(SUBMIT_BUTTON_ID, "Submit", 40).node())
        view.add_label(RESULT_ID, self.result, 24)
        view.layout()
        view.set_action(NAME_FIELD_ID, EDIT_ACTION)
        view.set_action(SUBMIT_BUTTON_ID, SUBMIT_ACTION)
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        self.last = event
        self.deliveries += 1
        if event.kind == TASK_RESULT_KIND:
            self.result = event.text
            return True
        if event.kind == COMPOSITION_UPDATE_KIND and event.target == NAME_FIELD_ID:
            self.field.set_composition(
                event.text, event.selection_start, event.selection_end,
            )
            return True
        return False


def prepare() raises -> App[Recorder]:
    var app = App[Recorder](Recorder(), Rect(0, 0, 520, 320))
    # Capture on a different control from the keyboard focus. Cancel outside.
    var button = app.view.bounds_for(SUBMIT_BUTTON_ID)
    var point = Point(button.x + 1, button.y + 1)
    assert_true(app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, point, POINTER, 1))))
    assert_true(app.dispatch(Event(PointerEvent(DRAG_BEGIN_KIND, point, POINTER, 1))))
    assert_equal(app.focus_id(), NAME_FIELD_ID)
    assert_equal(app.pressed_id(), SUBMIT_BUTTON_ID)
    app.component.deliveries = 0
    return app^


def original(event: Event) -> Event:
    return event


def inputs() raises -> EventReplay:
    var events = EventReplay()
    events.append(Event(ResizeEvent(Size(640.5, 360.25))))
    events.append(Event(CompositionEvent("かな🙂", 1, 3)))
    events.append(Event(PointerEvent(POINTER_CANCEL_KIND, Point(800, 500), POINTER, 0)))
    return events^


def run(
    mut events: EventReplay,
    adapt: def(Event) thin -> Event,
    *,
    live: Bool,
) raises -> String:
    var app = prepare()
    var renderer = TestRenderer()
    app.render(renderer)
    var trace = String("")
    if live:
        # Use distinct task, key, generation and scope so swaps are observable.
        var scope = app.create_request_scope()
        _ = app.schedule_scoped_request(scope, SEARCH + 1, "other", 60)
        var old = app.schedule_scoped_request(scope, SEARCH, "old", 60)
        var current = app.schedule_scoped_request(scope, SEARCH, "current", 60)
        assert_true(not app.complete_request(old, TASK_COMPLETED, "stale"))
        events.append(Event(TaskEvent(
            current.task_id, TASK_COMPLETED, "ready", current.key,
            current.generation, current.scope_id,
        )))
        assert_true(app.complete_request(current, TASK_COMPLETED, "ready"))

    assert_equal(len(events.events), 4)
    for index in range(len(events.events)):
        var expected = events.events[index]
        var input = adapt(expected)
        assert_equal(event_to_json(input), event_to_json(expected))
        if live and expected.kind == TASK_RESULT_KIND:
            assert_true(app.advance_tasks(0))
        else:
            assert_true(app.dispatch(input))

        # Resize belongs to App. Every subsequent event reaches update once.
        assert_equal(app.component.deliveries, index)
        if index > 0:
            if expected.kind == POINTER_CANCEL_KIND:
                expected.set_target(SUBMIT_BUTTON_ID)
                expected.set_action(SUBMIT_ACTION)
            else:
                expected.set_target(NAME_FIELD_ID)
                expected.set_action(EDIT_ACTION)
            assert_equal(event_to_json(app.component.last), event_to_json(expected))

        assert_equal(app.root_bounds.width, Float32(640.5))
        assert_equal(app.root_bounds.height, Float32(360.25))
        assert_equal(app.focus_id(), NAME_FIELD_ID)
        var captured = SUBMIT_BUTTON_ID if index < 2 else -1
        assert_equal(app.pressed_id(), captured)
        assert_equal(app.hover_id(), captured)
        var field = app.component.field
        assert_equal(field.text, "")
        assert_equal(field.cursor, 0)
        assert_equal(field.anchor, -1)
        assert_equal(field.composition, "かな🙂" if index > 0 else "")
        assert_equal(field.composition_selection_start, 1 if index > 0 else 0)
        assert_equal(field.composition_selection_end, 3 if index > 0 else 0)
        assert_equal(app.component.result, "ready" if index == 3 else "")

        var dirty = app.pending_invalidation()
        assert_equal(dirty.flags, INVALIDATE_ALL)
        var region = app.root_bounds
        if expected.kind == POINTER_CANCEL_KIND:
            region = app.view.bounds_for(SUBMIT_BUTTON_ID)
        assert_true(paint_rects_equal(dirty.bounds, region))
        app.render(renderer)
        assert_true(not app.needs_frame())
        var saw_editor = False
        var saw_result = False
        for i in range(renderer.count()):
            var command = renderer.command(i)
            if command.id == NAME_FIELD_ID:
                assert_equal(command.composition, field.composition)
                assert_equal(command.composition_selection_start, field.composition_selection_start)
                assert_equal(command.composition_selection_end, field.composition_selection_end)
                saw_editor = True
            if command.id == RESULT_ID:
                assert_equal(command.text, app.component.result)
                saw_result = True
        assert_true(saw_editor and saw_result)
        var observed = app.component.last if index > 0 else input
        trace += String(
            "\n", event_to_json(observed), " focus=", app.focus_id(),
            " capture=", app.pressed_id(), " marked=", field.composition,
            " selection=", field.composition_selection_start, "..",
            field.composition_selection_end, " result=", app.component.result,
            " dirty=", dirty.flags, "@", dirty.bounds.x, ",", dirty.bounds.y,
            ",", dirty.bounds.width, ",", dirty.bounds.height,
            " commands=", renderer.count(),
        )
    if live:
        assert_true(not app.advance_tasks(0))
        assert_equal(app.component.deliveries, 3)
    # Repeated resize and an unknown kind must not request another frame.
    assert_true(not app.dispatch(adapt(events.events[0])))
    var unknown = Event()
    unknown.kind = UNKNOWN_KIND
    unknown.text = "opaque"
    unknown.key_repeat = True
    unknown.position.x = -0.0
    assert_equal(event_to_json(adapt(unknown)), event_to_json(unknown))
    assert_true(not app.dispatch(adapt(unknown)))
    unknown.set_target(NAME_FIELD_ID)
    unknown.set_action(EDIT_ACTION)
    assert_equal(event_to_json(app.component.last), event_to_json(unknown))
    assert_equal(app.component.deliveries, 4)
    assert_true(not app.needs_frame())
    return trace^


def check(adapt: def(Event) thin -> Event) raises:
    var events = inputs()
    var reference = run(events, original, live=True)
    # Pin the pre-experiment wire codes and field order independently of the decoder.
    var wire: String
    with open("experiments/event-replay/events.json", "r") as source:
        wire = String(source.read().strip())
    assert_equal(events.to_json(), wire)
    var restored = event_replay_from_json(wire)
    assert_equal(restored.to_json(), wire)
    var replayed = run(restored, adapt, live=False)
    assert_equal(replayed, reference)
    assert_equal(restored.to_json(), wire)
    print("Event bytes", size_of[Event]())
    print("recording", wire)
    print(String("routed", replayed))
