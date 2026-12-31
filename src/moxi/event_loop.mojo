"""Bounded event delivery for instance-driven views."""

from .event import Event, NONE_KIND


trait EventSource:
    def pump(mut self) raises:
        ...

    def poll_event(mut self) raises -> Event:
        ...


trait EventPresenter:
    def dispatch(mut self, event: Event) raises:
        ...

    def publish(mut self) raises:
        """Make updated state visible to the next event, including hit testing."""
        ...


def drain_events[Source: EventSource, Presenter: EventPresenter](
    mut source: Source, mut presenter: Presenter, limit: Int = 64,
) raises:
    """Publish after each dispatch and once more for idle or asynchronous work.

    A failed dispatch or publication leaves subsequent events in the queue.
    The caller decides how long to wait between batches.
    """
    source.pump()
    for _ in range(limit):
        var event = source.poll_event()
        if event.kind == NONE_KIND:
            break
        presenter.dispatch(event)
        presenter.publish()
    presenter.publish()
