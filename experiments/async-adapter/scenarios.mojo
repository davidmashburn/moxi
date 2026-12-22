"""Replay adapter completion orders through Moxi's UI event loop."""

from std.collections import List

from moxi import (
    App,
    ColumnView,
    Component,
    Event,
    Rect,
    RequestHandle,
    RequestResult,
    TASK_COMPLETED,
    TASK_TIMED_OUT,
    TestWindow,
    WindowConfig,
)
from moxi.event import FRAME_TICK_KIND, TASK_RESULT_KIND


comptime REQUEST_KEY = 7
comptime QUEUED_KEY = 8
comptime FALLBACK_DELAY_SECONDS = Float32(60.0)


struct ScenarioComponent(Component):
    var frame_count: Int
    var result_count: Int
    var deadline_id: Int
    var last_result: RequestResult

    def __init__(out self):
        self.frame_count = 0
        self.result_count = 0
        self.deadline_id = -1
        self.last_result = RequestResult()

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8.0, 4.0)
        view.add_label(1, self.last_result.payload, 24.0)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.kind == FRAME_TICK_KIND:
            self.frame_count += 1
            return False
        if event.kind != TASK_RESULT_KIND:
            return False
        if event.request_key < 0:
            self.deadline_id = event.task_id
            return False
        self.result_count += 1
        self.last_result = RequestResult(
            event.request_key,
            event.request_generation,
            event.task_id,
            event.task_status,
            event.text,
            event.request_scope_id,
        )
        return True


comptime ScenarioApp = App[ScenarioComponent]


trait CompletionDriver:
    def start(mut self, mut app: ScenarioApp, handle: RequestHandle, payload: String) raises:
        ...

    def finish(
        mut self, mut app: ScenarioApp, handle: RequestHandle,
    ) raises -> Bool:
        """Release one operation and return whether Moxi queued its result."""
        ...


struct PendingCompletion(ImplicitlyCopyable):
    var task_id: Int
    var payload: String

    def __init__(out self, task_id: Int, payload: String):
        self.task_id = task_id
        self.payload = payload


struct DeterministicDriver(CompletionDriver):
    var pending: List[PendingCompletion]

    def __init__(out self):
        self.pending = List[PendingCompletion]()

    def start(mut self, mut app: ScenarioApp, handle: RequestHandle, payload: String) raises:
        self.pending.append(PendingCompletion(handle.task_id, payload))

    def finish(
        mut self, mut app: ScenarioApp, handle: RequestHandle,
    ) raises -> Bool:
        for index in range(len(self.pending)):
            if self.pending[index].task_id == handle.task_id:
                var completion = self.pending.pop(index)
                return app.complete_request(handle, TASK_COMPLETED, completion.payload)
        raise Error("No deterministic completion for request " + String(handle.task_id))


def _check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def _check_pending_frame(mut app: ScenarioApp, handle: RequestHandle) raises:
    var frame_count = app.component.frame_count
    var result_count = app.component.result_count
    _ = app.tick(0.125)
    _check(app.component.frame_count == frame_count + 1, "UI frame did not advance")
    _check(app.component.result_count == result_count, "UI delivered while work was pending")
    _check(app.request_is_current(handle), "Pending request stopped being current")


def _check_delivery(
    mut app: ScenarioApp, handle: RequestHandle, total: Int, status: Int, payload: String,
) raises:
    _check(app.component.result_count == total - 1, "Completion mutated UI before a tick")
    _check(app.tick(0.0), "UI delivery did not invalidate the view")
    _check(app.component.result_count == total, "UI received the wrong number of results")
    _check(app.component.last_result.matches(handle), "UI received the wrong request identity")
    _check(app.component.last_result.status == status, "UI received the wrong status")
    _check(app.component.last_result.payload == payload, "UI received the wrong payload")
    _check(not app.request_is_current(handle), "Delivered request stayed current")


def _check_quiet(mut app: ScenarioApp, total: Int) raises:
    _check(not app.tick(0.0), "Suppressed work invalidated the view")
    _check(app.component.result_count == total, "Suppressed work mutated the component")


def run_scenarios[Driver: CompletionDriver](mut driver: Driver) raises:
    var bounds = Rect(0.0, 0.0, 320.0, 180.0)
    var app = ScenarioApp(ScenarioComponent(), bounds)

    var old = app.schedule_request(REQUEST_KEY, "old", FALLBACK_DELAY_SECONDS)
    _check(old.is_valid(), "Old request failed to schedule")
    driver.start(app, old, "o")
    _check_pending_frame(app, old)
    var replacement = app.schedule_request(REQUEST_KEY, "replacement", FALLBACK_DELAY_SECONDS)
    _check(replacement.is_valid(), "Replacement failed to schedule")
    _check(replacement.generation == old.generation + 1, "Replacement failed to advance generation")
    driver.start(app, replacement, "r")
    _check_pending_frame(app, replacement)
    _check(driver.finish(app, replacement), "Replacement was rejected")
    _check_delivery(app, replacement, 1, TASK_COMPLETED, "r")
    _check(not driver.finish(app, old), "Superseded request was accepted")
    _check_quiet(app, 1)
    print("Replacement delivered before older completion")

    var timed_out = app.schedule_request(REQUEST_KEY, "timed out", FALLBACK_DELAY_SECONDS)
    _check(timed_out.is_valid(), "Timed request failed to schedule")
    driver.start(app, timed_out, "t")
    var deadline = app.schedule_task("adapter deadline", 0.25)
    _check(deadline.is_valid(), "Deadline timer failed to schedule")
    _check_pending_frame(app, timed_out)
    _check(app.component.deadline_id == -1, "Deadline fired early")
    _check_pending_frame(app, timed_out)
    _check(app.component.deadline_id == deadline.id, "Deadline did not fire")
    _check(app.complete_request(timed_out, TASK_TIMED_OUT, "d"), "Timeout was rejected")
    _check_delivery(app, timed_out, 2, TASK_TIMED_OUT, "d")
    _check(not driver.finish(app, timed_out), "Timed-out operation was accepted")
    _check_quiet(app, 2)
    print("Deadline fired and late success was rejected")

    var scope = app.create_request_scope()
    var detached = app.schedule_scoped_request(scope, REQUEST_KEY, "detached", FALLBACK_DELAY_SECONDS)
    var queued = app.schedule_scoped_request(scope, QUEUED_KEY, "queued", FALLBACK_DELAY_SECONDS)
    _check(detached.is_valid() and queued.is_valid(), "Scoped requests failed to schedule")
    driver.start(app, detached, "s")
    driver.start(app, queued, "q")
    _check_pending_frame(app, queued)
    _check(driver.finish(app, queued), "Live scoped completion was rejected")
    _check(app.cancel_request_scope(scope), "Request scope failed to close")
    _check(not app.request_scope_is_active(scope), "Request scope stayed active")
    _check(not driver.finish(app, detached), "Detached scope completion was accepted")
    _check_quiet(app, 2)
    print("Closed scope suppressed queued and late completions")

    # The test host owns the request scope associated with this window lifetime.
    var window = TestWindow()
    var config = WindowConfig("Async adapter", bounds.width, bounds.height)
    window.open(config)
    _check(window.is_open(), "Test window failed to open")
    var window_scope = app.create_request_scope()
    var disposed = app.schedule_scoped_request(
        window_scope, REQUEST_KEY, "disposed window", FALLBACK_DELAY_SECONDS,
    )
    _check(disposed.is_valid(), "Window request failed to schedule")
    driver.start(app, disposed, "w")
    _check_pending_frame(app, disposed)
    window.close()
    _check(not window.is_open(), "Test window stayed open")
    _check(app.cancel_request_scope(window_scope), "Window request scope failed to close")

    window.open(config)
    _check(window.is_open(), "Test window failed to reopen")
    var next_scope = app.create_request_scope()
    _check(next_scope.id != window_scope.id, "Reopened window reused the disposed scope")
    var next = app.schedule_scoped_request(
        next_scope, REQUEST_KEY, "reopened window", FALLBACK_DELAY_SECONDS,
    )
    _check(next.is_valid(), "Reopened window request failed to schedule")
    driver.start(app, next, "n")
    _check(not driver.finish(app, disposed), "Disposed-window completion was accepted")
    _check_quiet(app, 2)
    _check_pending_frame(app, next)
    _check(driver.finish(app, next), "Reopened-window completion was rejected")
    _check_delivery(app, next, 3, TASK_COMPLETED, "n")
    _check_quiet(app, 3)
    window.close()
    _check(app.cancel_request_scope(next_scope), "Reopened window request scope failed to close")
    _check(app.retained_request_count() == 0, "Request metadata survived the replay")
    _check(app.pending_request_count() == 0, "Requests remained pending after the replay")
    print("Disposed window rejected late completion and reopened window delivered")
    print("Request events delivered:", app.component.result_count)
    print("UI frames dispatched:", app.component.frame_count)
