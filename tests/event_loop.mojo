"""Bounded dispatch, ordered publication and failure behavior."""
from moxi.event import CLICK_KIND, Event
from moxi.event_loop import EventSource, EventPresenter, drain_events
from std.testing import assert_equal, assert_true


@fieldwise_init
struct Queue(EventSource):
    var available: Int
    var consumed: Int
    var pumps: Int

    def pump(mut self) raises:
        self.pumps += 1

    def poll_event(mut self) raises -> Event:
        var event = Event()
        if self.consumed < self.available:
            self.consumed += 1
            event.kind = CLICK_KIND
            event.target = self.consumed
        return event


@fieldwise_init
struct Recorder(EventPresenter):
    var latest: Int
    var visible: Int
    var publications: Int
    var fail_at: Int

    def dispatch(mut self, event: Event) raises:
        assert_equal(self.visible + 1, event.target)
        self.latest = event.target

    def publish(mut self) raises:
        if self.latest == self.fail_at:
            raise Error("Publication refused")
        self.visible = self.latest
        self.publications += 1


def main() raises:
    var queue = Queue(65, 0, 0)
    var view = Recorder(0, 0, 0, -1)
    drain_events(queue, view)
    assert_equal(view.visible, 64)
    assert_equal(view.publications, 65)
    drain_events(queue, view)
    assert_equal(view.visible, 65)
    assert_equal(view.publications, 67)
    drain_events(queue, view)
    assert_equal(view.publications, 68)
    assert_equal(queue.pumps, 3)
    queue.available = 68
    view.fail_at = 66
    var failed = False
    try:
        drain_events(queue, view)
    except:
        failed = True
    assert_true(failed)
    assert_equal(queue.consumed, 66)
    assert_equal(view.visible, 65)
