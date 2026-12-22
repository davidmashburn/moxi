"""Nightly-only adapter at the replay boundary. The public dispatcher stays intact."""

from std.sys import size_of
from std.testing import assert_equal
from moxi import (
    Event, ResizeEvent, Size, TASK_RESULT_KIND, TASK_FAILED, TaskEvent, WINDOW_RESIZED_KIND,
)
from moxi.event_replay import event_to_json
from fixture import check


union Payload:
    case resize(ResizeEvent)
    case completion(TaskEvent)


struct Envelope:
    var target: Int
    var action_id: Int
    var payload: Payload

    def __init__(out self, event: Event, var payload: Payload):
        self.target = event.target
        self.action_id = event.action_id
        self.payload = payload^

    @no_inline
    def expand(self, var row: Event) -> Event:
        # Recorded rows also own inactive fields. Write only the active ones.
        row.set_target(self.target)
        row.set_action(self.action_id)
        match self.payload:
            case .resize(resize):
                row.kind = WINDOW_RESIZED_KIND
                row.size = resize.size
            case .completion(task):
                row.kind = TASK_RESULT_KIND
                row.task_id = task.task_id
                row.task_status = task.status
                row.text = task.payload
                row.request_key = task.request_key
                row.request_generation = task.request_generation
                row.request_scope_id = task.request_scope_id
        return row^


def from_resize(event: Event) -> Envelope:
    return Envelope(event, Payload.resize(ResizeEvent(event.size)))


def from_completion(event: Event) -> Envelope:
    var task = TaskEvent(
        event.task_id, event.task_status, event.text, event.request_key,
        event.request_generation, event.request_scope_id,
    )
    return Envelope(event, Payload.completion(task))


def adapt(event: Event) -> Event:
    if event.kind == WINDOW_RESIZED_KIND:
        return from_resize(event).expand(event)
    if event.kind == TASK_RESULT_KIND:
        return from_completion(event).expand(event)
    return event


def main() raises:
    # A blank destination prevents the original row from hiding lost fields.
    var resize = Event(ResizeEvent(Size(7.5, 8.25)))
    resize.set_target(23)
    resize.set_action(55)
    assert_equal(event_to_json(from_resize(resize).expand(Event())), event_to_json(resize))
    var done = Event(TaskEvent(12, TASK_FAILED, "error detail", 14, 15, 16))
    done.set_target(17)
    done.set_action(18)
    assert_equal(event_to_json(from_completion(done).expand(Event())), event_to_json(done))
    resize.key_repeat = True
    done.position.x = -0.0
    done.click_count = 2
    assert_equal(event_to_json(adapt(resize)), event_to_json(resize))
    assert_equal(event_to_json(adapt(done)), event_to_json(done))
    check(adapt)
    print("Envelope bytes", size_of[Envelope]())
