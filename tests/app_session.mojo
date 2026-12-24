"""Typed App session lifecycle through the real driver and headless backends."""

from std.collections import List
from std.os.path import exists
from temporary_files import check_in_temporary_directory

from moxi import (
    ACTION_KIND, ACTION_PRESS, App, ColumnView, Component, Event, PaintCommand,
    Rect, Renderer, SemanticActionEvent, TestWindow, WindowBackend, test_check,
)
from moxi.session_file import SessionFile, SessionState


comptime COUNTER_LABEL = 1
comptime ACTIVATIONS_LABEL = 2
comptime INCREMENT_BUTTON = 3


struct SavedCounter(SessionState, ImplicitlyCopyable):
    var count: Int

    def __init__(out self):
        self.count = 7

    def __init__(out self, count: Int):
        self.count = count

    def validate(self) raises:
        if self.count < 0:
            raise Error("Count must be nonnegative")


struct Counter(Component):
    var model: SavedCounter
    var activations: Int

    def __init__(out self, count: Int = 7):
        self.model = SavedCounter(count)
        self.activations = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 8, 4)
        view.add_label(COUNTER_LABEL, String(self.model.count), 24)
        view.add_label(ACTIVATIONS_LABEL, String(self.activations), 24)
        view.add_button(INCREMENT_BUTTON, "Increment", 28)
        view.layout()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.kind == ACTION_KIND and event.target == INCREMENT_BUTTON:
            self.model.count += 1
            self.activations += 1
            return True
        return False


struct SessionWindow(WindowBackend):
    """Send a routed action, then close or fail after the changed frame."""
    var input: TestWindow
    var turns: Int
    var fail_run: Bool

    def __init__(out self, edit: Bool = False, fail_run: Bool = False):
        self.input = TestWindow()
        if edit:
            self.input.enqueue(Event(SemanticActionEvent(INCREMENT_BUTTON, ACTION_PRESS)))
        self.turns = 0
        self.fail_run = fail_run

    def is_open(self) -> Bool:
        return self.turns < 2

    def pump(mut self) raises:
        self.turns += 1
        if self.fail_run and self.turns == 2:
            raise Error("Host failed after editing")

    def poll_event(mut self) raises -> Event:
        return self.input.poll_event()

    def clock_nanoseconds(self) -> Int:
        return self.turns * 1_000_000_000

    def wait_for_work(mut self, timeout_seconds: Float32):
        pass


struct SessionRenderer(Renderer):
    """Retain the visible count and transient activation count for each frame."""
    var counts: List[String]
    var activations: List[String]
    var frames: Int
    var fail_frame: Int

    def __init__(out self, fail_frame: Int = -1):
        self.counts = List[String]()
        self.activations = List[String]()
        self.frames = 0
        self.fail_frame = fail_frame

    def begin_frame(mut self) raises:
        self.frames += 1
        if self.frames == self.fail_frame:
            raise Error("Renderer failed")

    def draw(mut self, command: PaintCommand):
        if command.id == COUNTER_LABEL:
            self.counts.append(command.text)
        elif command.id == ACTIVATIONS_LABEL:
            self.activations.append(command.text)


def read_file(path: String) raises -> String:
    with open(path, "r") as file:
        return file.read()


def restored_first_frame_and_fresh_runtime(root: String) raises:
    var session = SessionFile[SavedCounter](root + "/counter.json")
    session.save(SavedCounter(41))
    var bounds = Rect(0, 0, 260, 140)
    var window = SessionWindow(edit=True)
    var renderer = SessionRenderer()
    App[Counter].run_session(Counter(), bounds, window, renderer, session)
    test_check(renderer.frames == 2)
    test_check(renderer.counts[0] == "41" and renderer.counts[1] == "42")
    test_check(renderer.activations[0] == "0" and renderer.activations[1] == "1")
    test_check(session.load().count == 42)
    test_check(read_file(session.path) == '{"count":42}')

    var reopened_window = SessionWindow()
    var reopened_renderer = SessionRenderer()
    App[Counter].run_session(Counter(), bounds, reopened_window, reopened_renderer, session)
    test_check(reopened_renderer.frames == 1)
    test_check(reopened_renderer.counts[0] == "42")
    test_check(reopened_renderer.activations[0] == "0")

    var missing = SessionFile[SavedCounter](root + "/missing.json")
    var fresh_window = SessionWindow(edit=True)
    var fresh_renderer = SessionRenderer()
    App[Counter].run_session(Counter(9), bounds, fresh_window, fresh_renderer, missing)
    test_check(fresh_renderer.counts[0] == "9")
    test_check(missing.load().count == 10)


def failures_preserve_session(root: String) raises:
    var session = SessionFile[SavedCounter](root + "/failure.json")
    var bounds = Rect(0, 0, 260, 140)
    session.save(SavedCounter(30))
    var prior = read_file(session.path)

    var window = SessionWindow(edit=True, fail_run=True)
    var renderer = SessionRenderer()
    var rejected = False
    try:
        App[Counter].run_session(Counter(), bounds, window, renderer, session)
    except:
        rejected = True
    test_check(rejected and renderer.counts[1] == "31")
    test_check(read_file(session.path) == prior)

    window = SessionWindow(edit=True)
    renderer = SessionRenderer(fail_frame=2)
    rejected = False
    try:
        App[Counter].run_session(Counter(), bounds, window, renderer, session)
    except:
        rejected = True
    test_check(rejected and renderer.frames == 2)
    test_check(read_file(session.path) == prior)

    var missing = SessionFile[SavedCounter](root + "/failed-missing.json")
    window = SessionWindow(edit=True, fail_run=True)
    renderer = SessionRenderer()
    rejected = False
    try:
        App[Counter].run_session(Counter(), bounds, window, renderer, missing)
    except:
        rejected = True
    test_check(rejected and not exists(missing.path))

    with open(session.path, "w") as file:
        file.write('{"count":-1}')
    prior = read_file(session.path)
    window = SessionWindow(edit=True)
    renderer = SessionRenderer()
    rejected = False
    try:
        App[Counter].run_session(Counter(), bounds, window, renderer, session)
    except:
        rejected = True
    test_check(rejected and renderer.frames == 0 and window.turns == 0)
    test_check(read_file(session.path) == prior)


def _check_files(root: String) raises:
    restored_first_frame_and_fresh_runtime(root)
    failures_preserve_session(root)


def main() raises:
    check_in_temporary_directory(_check_files)
    print("PASS App session restored first frame, fresh runtime, normal-close save and failure preservation")
