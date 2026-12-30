"""Authoring lifetimes, request delivery, and integrated reset contracts."""

from std.memory import ArcPointer
from moxi.authoring.actions import _Raw, child_action
from moxi import (
    App,
    Color,
    ColumnView,
    CompositionEvent,
    SemanticActionEvent,
    ACTION_PRESS,
    ACTION_INCREMENT,
    TEXT_INPUT_VIEW_KIND,
    BUTTON_KIND,
    Event,
    Point,
    PointerEvent,
    POINTER_DOWN_KIND,
    Rect,
    RecipeRole,
    RequestScopeHandle,
    ResizeEvent,
    Size,
    TASK_CANCELLED,
    TASK_COMPLETED,
    TASK_FAILED,
    TestRenderer,
    TestWindow,
    ThemeOverride,
    WindowBackend,
    WindowConfig,
    dark_theme,
    emerald_theme,
    light_theme,
    test_check,
)
from moxi.authoring import (
    Action,
    CapturedAction,
    deliver,
    HandlerHost,
    Keyed,
    Pane,
    Screen,
    UI,
    complete_action,
    field,
    reset,
    reset_headless,
    schedule_action,
    update_model,
)

struct Leaf(Pane):
    comptime Context = NoneType
    var marker: Int
    var hits: Int

    def __init__(out self, marker: Int = 0):
        self.marker = marker
        self.hits = 0

    def tap(mut self):
        self.hits += 1

    def render(self, mut ui: UI[Self, Self.Context], context: NoneType):
        ui.button("item-" + String(self.marker), Self.tap)

struct Root(Screen):
    var count: Int
    var draft: String
    var leaf: Leaf
    var children: Keyed[Leaf]

    def __init__(out self):
        self.count = 0
        self.draft = "draft"
        self.leaf = Leaf(9)
        self.children = Keyed[Leaf]()
        _ = self.children.append(Leaf(1))
        _ = self.children.append(Leaf(2))

    def edit_draft(mut self, value: String):
        self.draft = value

    def increment(mut self):
        self.count += 1

    def route(mut self, key: Int, action: Action[Keyed[Leaf]]):
        var context = NoneType()
        action(self.children, context)

    def replace_values(mut self):
        self = Root()

    def assign_children(mut self):
        self.children = Keyed[Leaf]()
        _ = self.children.append(Leaf(1))

    def reset_children(mut self):
        self.children.reset()
        _ = self.children.append(Leaf(3))

    def reorder_children(mut self):
        var first = self.children.entries[0]
        self.children.entries[0] = self.children.entries[1]
        self.children.entries[1] = first

    def render(self, mut ui: UI[Self]):
        ui.button("root", Self.increment)
        ui.text_input("Draft", self.draft, Self.edit_draft)
        field["leaf"](ui, self, NoneType(), key=1)
        ui.child(self.children, NoneType(), Self.route, key=2)

def path_button_id(app: App[HandlerHost[Root]], path: String) -> Int:
    for control in app.component.ui.controls:
        if control.active and control.kind == BUTTON_KIND and control.path == path:
            return control.id
    test_check(False)
    return -1

def root_button_id(app: App[HandlerHost[Root]]) -> Int:
    return path_button_id(app, "/p0")

def keyed_button_id(app: App[HandlerHost[Root]], key: Int) -> Int:
    return path_button_id(app, "/k1:2/k1:" + String(key) + "/p0")

def root_and_copy_lifetimes():
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var target = root_button_id(app)
    var request = schedule_action(app, target, 10, "root", 60.0)
    test_check(request.handle.is_valid())

    update_model(app, Root.increment)
    test_check(app.component.root.count == 1)
    test_check(complete_action(app, request))
    test_check(app.requests.ready_count() == 1)
    test_check(app.component.root.count == 1)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 2)
    test_check(not complete_action(app, request))
    test_check(not app.advance_tasks(0.0))

    var assignment = schedule_action(app, target, 11, "assignment", 60.0)
    update_model(app, Root.replace_values)
    test_check(root_button_id(app) == target)
    test_check(app.component.root.count == 0)
    test_check(complete_action(app, assignment))
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)

    var stale = schedule_action(app, root_button_id(app), 12, "stale", 60.0)
    reset_headless(app, Root())
    test_check(app.component.root.count == 0)
    test_check(root_button_id(app) != target)
    test_check(not complete_action(app, stale))
    test_check(not app.advance_tasks(0.0))
    test_check(app.pending_request_count() == 0)

    var source = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var source_target = root_button_id(source)
    var source_request = schedule_action(source, source_target, 20, "source", 60.0)
    var copy = App(source.component, Rect(0.0, 0.0, 520.0, 320.0))
    test_check(not complete_action(copy, source_request))
    test_check(complete_action(source, source_request))
    test_check(source.advance_tasks(0.0))
    test_check(source.component.root.count == 1)
    test_check(copy.component.root.count == 0)
    var copy_request = schedule_action(copy, root_button_id(copy), 21, "copy", 60.0)
    test_check(complete_action(copy, copy_request))
    test_check(copy.advance_tasks(0.0))
    test_check(copy.component.root.count == 1)
    test_check(source.component.root.count == 1)

def collection_lifetimes_and_reorder():
    var assigned = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var stable = keyed_button_id(assigned, 1)
    var assigned_request = schedule_action(assigned, stable, 30, "assigned", 60.0)
    update_model(assigned, Root.assign_children)
    test_check(keyed_button_id(assigned, 1) == stable)
    test_check(complete_action(assigned, assigned_request))
    test_check(assigned.advance_tasks(0.0))
    test_check(assigned.component.root.children.entries[0].value.hits == 1)

    var reset_app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var old_key = reset_app.component.root.children.entries[0].key
    var old_target = keyed_button_id(reset_app, 1)
    var old_request = schedule_action(reset_app, old_target, 31, "removed", 60.0)
    update_model(reset_app, Root.reset_children)
    test_check(reset_app.component.root.children.entries[0].key != old_key)
    test_check(keyed_button_id(reset_app, 3) != old_target)
    test_check(not complete_action(reset_app, old_request))
    test_check(not reset_app.advance_tasks(0.0))

    var reordered = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var first = keyed_button_id(reordered, 1)
    var second = keyed_button_id(reordered, 2)
    var first_request = schedule_action(reordered, first, 40, "first", 60.0)
    var second_request = schedule_action(reordered, second, 41, "second", 60.0)
    update_model(reordered, Root.reorder_children)
    test_check(keyed_button_id(reordered, 2) == second)
    test_check(keyed_button_id(reordered, 1) == first)
    test_check(complete_action(reordered, first_request))
    test_check(complete_action(reordered, second_request))
    test_check(reordered.advance_tasks(0.0))
    test_check(reordered.component.root.children.entries[0].value.hits == 1)
    test_check(reordered.component.root.children.entries[1].value.hits == 1)


struct ActionCounts(ImplicitlyCopyable):
    var live: Int
    var drops: Int

    def __init__(out self):
        self.live = 0
        self.drops = 0


struct TrackedTap(ImplicitlyCopyable):
    var counts: ArcPointer[ActionCounts]

    def __init__(out self, counts: ArcPointer[ActionCounts]):
        self.counts = counts
        self.counts[].live += 1

    def __init__(out self, *, copy: Self):
        self = Self(copy.counts)

    def __deinit__(deinit self):
        self.counts[].live -= 1
        self.counts[].drops += 1


def tracked_tap(raw: _Raw, mut leaf: Leaf, mut context: NoneType, text: String, checked: Bool):
    test_check(raw.unsafe_bitcast[TrackedTap]()[].counts[].live == 1)
    leaf.tap()


def capture_tracked(mut app: App[HandlerHost[Root]], target: Int, counts: ArcPointer[ActionCounts]) -> CapturedAction[Root]:
    # Instrument just one retained button, using both production route signatures.
    var tap = Action[Leaf](payload=TrackedTap(counts), invoke=tracked_tap)
    var entry = child_action[Keyed[Leaf], NoneType, Leaf, NoneType](1, Keyed[Leaf].route, tap)
    var index = app.component.ui.index(target)
    app.component.ui.controls[index].action = child_action[Root, NoneType, Keyed[Leaf], NoneType](2, Root.route, entry)
    return app.component.capture(target)


def remove_first_key(mut root: Root):
    root.children.remove(1)
    _ = root.children.append(Leaf(3))


def copied_action_lifetime():
    var counts = ArcPointer(ActionCounts())
    var app = App(HandlerHost(Root()), Rect(0, 0, 520, 320))
    var target = keyed_button_id(app, 1)
    var queued = app.component.queue(Event(SemanticActionEvent(target, ACTION_PRESS)))
    var packet = capture_tracked(app, target, counts)
    var survivor = packet
    # Rebuilding replaces the retained descriptor. Release the first capture too.
    update_model(app, Root.reorder_children)
    _ = packet
    test_check(counts[].live == 1)
    var drops = counts[].drops
    test_check(deliver(app, survivor))
    test_check(app.component.root.children.entries[0].value.hits == 0)
    test_check(app.component.root.children.entries[1].value.hits == 1)

    update_model(app, remove_first_key)
    test_check(not deliver(app, survivor))
    test_check(not deliver(app, queued))
    # Even invoking the descriptor directly must not retarget the vacated slot.
    var context = NoneType()
    survivor.action(app.component.root, context)
    for entry in app.component.root.children.entries:
        test_check(entry.value.hits == 0)
    test_check(counts[].live == 1 and counts[].drops == drops)
    _ = survivor  # Mojo releases the last owner at its last use.
    test_check(counts[].live == 0 and counts[].drops == drops + 1)


def sibling_under_pressure(spare: Int, retire_first: Bool, ready_first: Bool):
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var sibling = root_button_id(app)
    var child = keyed_button_id(app, 1)
    var live = schedule_action(app, sibling, 1, "sibling", 60.0)
    var current = schedule_action(app, child, 1, "child", 60.0)
    for _ in range(app.requests.capacity() - spare):
        if ready_first:
            test_check(complete_action(app, current))
        var old = current
        current = schedule_action(app, child, 1, "child", 60.0)
        test_check(current.handle.scope_id == old.handle.scope_id)
        test_check(current.handle.generation == old.handle.generation + 1)
        test_check(not complete_action(app, old))
    var pressure = app.requests.ready_count()
    var retained = app.retained_request_count()
    test_check(len(app.requests.key_states) == 2)
    test_check(len(app.component._pending_requests) == 2)
    test_check(app.pending_request_count() == 2)
    if retire_first:
        update_model(app, Root.reset_children)
    test_check(complete_action(app, live))
    if not retire_first:
        update_model(app, Root.reset_children)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)
    test_check(app.component.root.children.entries[0].value.hits == 0)
    test_check(pressure == 0 and retained == 2)
    test_check(app.requests.dropped_count() == 0)
    test_check(app.retained_request_count() == 0)
    test_check(len(app.requests.tasks.tasks) == 0)
    test_check(len(app.component._pending_requests) == 0)


def replacement_preserves_neighbors():
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var target = root_button_id(app)
    var old = schedule_action(app, target, 1, "old", 60.0)
    var scope = RequestScopeHandle(old.handle.scope_id)
    var prefix = app.schedule_request(0, "prefix", 60.0)
    var first = app.schedule_scoped_request(scope, 2, "first", 60.0)
    var last = app.schedule_request(1, "last", 60.0)
    test_check(app.complete_request(prefix, TASK_COMPLETED))
    test_check(app.complete_request(first, TASK_COMPLETED, "a"))
    test_check(complete_action(app, old))
    test_check(app.complete_request(last, TASK_FAILED, "b"))
    # Inspect the queue directly here, leaving a consumed prefix at replacement.
    test_check(app.requests.pop_ready().matches(prefix))
    var current = schedule_action(app, target, 1, "current", 60.0)
    var a = app.requests.pop_ready()
    var b = app.requests.pop_ready()
    test_check(a.matches(first) and a.payload == "a" and a.status == TASK_COMPLETED)
    test_check(b.matches(last) and b.payload == "b" and b.status == TASK_FAILED)
    test_check(not app.requests.has_ready())

    # A generic request can take over the very same scope/key. Its cancellation
    # of our action and its own stale success both remain observable.
    var external = app.schedule_scoped_request(scope, 1, "generic", 60.0)
    test_check(app.complete_request(external, TASK_COMPLETED, "stale"))
    var latest = schedule_action(app, target, 1, "latest", 0.0)
    var cancelled = app.requests.pop_ready()
    var stale = app.requests.pop_ready()
    test_check(cancelled.matches(current.handle) and cancelled.status == TASK_CANCELLED)
    test_check(stale.matches(external) and stale.payload == "stale")
    test_check(not app.requests.should_deliver(stale))
    test_check(latest.handle.generation == external.generation + 1)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)


def replacement_at_capacity():
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var target = root_button_id(app)
    test_check(app.requests.set_capacity(1))
    var ready = schedule_action(app, target, 1, "ready", 60.0)
    test_check(complete_action(app, ready))
    var pending = schedule_action(app, target, 2, "pending", 60.0)
    var rejected = schedule_action(app, target, 1, "rejected", 60.0)
    test_check(not rejected.handle.is_valid())
    test_check(app.requests.dropped_count() == 1)
    # Replacing pending work needs neither a spare pending nor a ready slot.
    var next_pending = schedule_action(app, target, 2, "replace", 60.0)
    test_check(next_pending.handle.generation == pending.handle.generation + 1)
    test_check(app.requests.dropped_count() == 1)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)
    test_check(complete_action(app, next_pending))
    test_check(app.advance_tasks(0.0))
    var retry = schedule_action(app, target, 1, "retry", 0.0)
    test_check(retry.handle.generation == ready.handle.generation + 1)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 3)


def retry_before_drain():
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var target = root_button_id(app)
    test_check(app.requests.set_capacity(1))
    var ready = schedule_action(app, target, 1, "ready", 60.0)
    test_check(complete_action(app, ready))
    var scope = app.create_request_scope()
    var filler = app.schedule_scoped_request(scope, 2, "filler", 60.0)
    test_check(filler.is_valid())
    var rejected = schedule_action(app, target, 1, "rejected", 60.0)
    test_check(not rejected.handle.is_valid())
    test_check(app.requests.dropped_count() == 1)
    test_check(app.requests.discard_scope(scope))
    var retry = schedule_action(app, target, 1, "retry", 60.0)
    test_check(retry.handle.generation == ready.handle.generation + 1)
    test_check(complete_action(app, retry))
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)
    test_check(app.requests.dropped_count() == 1)
    test_check(not app.advance_tasks(0.0))
    test_check(app.retained_request_count() == 0)


def request_statuses_and_bounded_storage():
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var target = root_button_id(app)
    var superseded = schedule_action(app, target, 50, "old", 60.0)
    var current = schedule_action(app, target, 50, "new", 60.0)
    test_check(not complete_action(app, superseded))
    test_check(complete_action(app, current, TASK_FAILED))
    test_check(not app.advance_tasks(0.0))
    test_check(app.component.root.count == 0)

    var cancelled = schedule_action(app, target, 51, "cancelled", 60.0)
    test_check(complete_action(app, cancelled, TASK_CANCELLED))
    test_check(not app.advance_tasks(0.0))
    test_check(not complete_action(app, cancelled))

    var done = schedule_action(app, target, 52, "done", 60.0)
    test_check(complete_action(app, done))
    test_check(not complete_action(app, done))
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)
    test_check(not app.advance_tasks(0.0))

    var background = app.schedule_request(900, "background", 60.0)
    var owned = schedule_action(app, target, 53, "owned", 60.0)
    reset_headless(app, Root())
    test_check(app.request_is_current(background))
    test_check(not complete_action(app, owned))
    test_check(not app.advance_tasks(0.0))
    test_check(app.request_is_current(background))
    test_check(app.complete_request(background, TASK_COMPLETED))
    test_check(not app.advance_tasks(0.0))
    test_check(not app.request_is_current(background))

    for _ in range(1000):
        var churn_target = root_button_id(app)
        var churned = schedule_action(app, churn_target, 100, "churn", 60.0)
        reset_headless(app, Root())
        test_check(not complete_action(app, churned))
        _ = app.advance_tasks(0.0)
    test_check(app.requests.mounted_scope_count() == 0)
    test_check(app.requests.retained_count() == 0)
    test_check(len(app.requests.tasks.tasks) == 0)
    test_check(len(app.component._request_scopes) == 0)
    test_check(len(app.component._pending_requests) == 0)

    var overflow_target = root_button_id(app)
    var capacity = app.requests.capacity()
    for index in range(capacity * 2 + 4):
        var overflow = schedule_action(
            app, overflow_target, 1000 + index, "overflow", 60.0
        )
        test_check(complete_action(app, overflow))
    test_check(app.requests.ready_count() == capacity)
    test_check(app.requests.dropped_count() == capacity + 4)
    test_check(len(app.component._pending_requests) <= capacity + 1)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == capacity)
    test_check(app.pending_request_count() == 0)
    test_check(app.retained_request_count() == 0)
    test_check(len(app.requests.tasks.tasks) == 0)
    test_check(len(app.component._pending_requests) == 0)

    # A caller can close a scope using the existing App scheduler API. A later
    # submission for the still-mounted control must allocate a live scope.
    reset_headless(app, Root())
    target = root_button_id(app)
    var closed = schedule_action(app, target, 8, "closed", 60.0)
    test_check(app.cancel_request_scope(RequestScopeHandle(closed.handle.scope_id)))
    var reopened = schedule_action(app, target, 8, "reopened", 0.0)
    test_check(reopened.handle.is_valid())
    test_check(reopened.handle.scope_id != closed.handle.scope_id)
    test_check(app.advance_tasks(0.0))
    test_check(app.component.root.count == 1)

struct UnsupportedWindow(WindowBackend):
    def __init__(out self):
        pass

    def supports_input_reset(self) -> Bool:
        return False

def integrated_reset_and_backend_guard() raises:
    var app = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var window = TestWindow()
    window.open(WindowConfig("authoring", 320.0, 180.0))
    window.enqueue(Event(ResizeEvent(Size(320.0, 180.0))))
    var old_target = root_button_id(app)
    var bounds = app.view.bounds_for(old_target)
    test_check(app.dispatch(Event(PointerEvent(
        POINTER_DOWN_KIND, Point(bounds.x + 1.0, bounds.y + 1.0)
    ))))
    test_check(app.pressed_id() == old_target)
    app.remember_scroll(700, 12.0)
    var old_bounds = app.root_bounds
    var renderer = TestRenderer()
    reset(app, Root(), window, renderer)
    test_check(window.opened)
    test_check(window.config.title == "authoring")
    test_check(window.config.width == 320.0 and window.config.height == 180.0)
    test_check(window.pending_count() == 1)
    test_check(app.root_bounds.width == old_bounds.width)
    test_check(len(app.scroll_ids) == 0 and len(app.scroll_values) == 0)
    test_check(app.pressed_id() == -1)
    var new_target = root_button_id(app)
    test_check(new_target != old_target)
    test_check(app.focus_id() == new_target)
    test_check(renderer.last_accessibility_count > 0)

    var guarded = App(HandlerHost(Root()), Rect(0.0, 0.0, 520.0, 320.0))
    var guarded_target = root_button_id(guarded)
    var guarded_request = schedule_action(guarded, guarded_target, 70, "guarded", 60.0)
    var unsupported = UnsupportedWindow()
    var guarded_renderer = TestRenderer()
    var rejected = False
    try:
        reset(guarded, Root(), unsupported, guarded_renderer)
    except:
        rejected = True
    test_check(rejected)
    test_check(root_button_id(guarded) == guarded_target)
    test_check(guarded.request_is_current(guarded_request.handle))
    test_check(guarded.component.root.count == 0)


struct LoopWindow(WindowBackend):
    var input: TestWindow
    var turns: Int

    def __init__(out self, target: Int):
        self.input = TestWindow()
        self.input.enqueue(Event(SemanticActionEvent(target, ACTION_PRESS)))
        self.turns = 0

    def is_open(self) -> Bool:
        return self.turns < 3

    def pump(mut self):
        self.turns += 1

    def clock_nanoseconds(self) -> Int:
        return self.turns * 1_000_000_000

    def poll_event(mut self) raises -> Event:
        return self.input.poll_event()

    def wait_for_work(mut self, timeout_seconds: Float32):
        pass


def existing_app_loop_and_editing_state() raises:
    var app = App(HandlerHost(Root()), Rect(0, 0, 520, 320))
    var target = root_button_id(app)
    var pending = schedule_action(app, target, 1, "timer", 1.0)
    var window = LoopWindow(target)
    var renderer = TestRenderer()
    app.run(window, renderer)
    test_check(app.component.root.count == 2)
    test_check(not complete_action(app, pending))
    test_check(len(app.component._pending_requests) == 0)
    test_check(renderer.last_accessibility_count > 0)

    var editor_target = -1
    for item in app.component.ui.controls:
        if item.kind == TEXT_INPUT_VIEW_KIND:
            editor_target = item.id
    var composition = Event(CompositionEvent("marked", 1, 2))
    composition.set_target(editor_target)
    test_check(app.update(composition))
    var index = app.component.ui.index(editor_target)
    var cursor = app.component.ui.controls[index].editor.cursor
    update_model(app, Root.increment)
    index = app.component.ui.index(editor_target)
    test_check(app.component.ui.controls[index].editor.composition == "marked")
    test_check(app.component.ui.controls[index].editor.cursor == cursor)
    test_check(app.component.root.draft == "draft")
    reset_headless(app, Root())
    test_check(app.component.ui.index(editor_target) < 0)
    test_check(not app.update(composition))

struct LabelPane(Pane):
    comptime Context = NoneType

    def __init__(out self):
        pass

    def edit(mut self, value: String):
        pass

    def toggle(mut self, value: Bool):
        pass

    def render(self, mut ui: UI[Self, Self.Context], context: NoneType):
        ui.text_input("Visible editor", "one", Self.edit, hint="Enter your name")
        ui.text_input("Named editor", "two", Self.edit, show_label=False)
        ui.checkbox("Visible check", True, Self.toggle)
        ui.checkbox("Named check", False, Self.toggle, show_label=False)

struct LabelRoot(Screen):
    def __init__(out self):
        pass

    def route(mut self, key: Int, action: Action[LabelPane]):
        pass

    def route_context(mut self, mut context: NoneType, key: Int, action: Action[LabelPane]):
        pass

    def render(self, mut ui: UI[Self]):
        ui.child(LabelPane(), NoneType(), Self.route, key=1)
        ui.child(LabelPane(), NoneType(), Self.route_context, key=2)

def visible_and_accessible_labels():
    var app = App(HandlerHost(LabelRoot()), Rect(0, 0, 520, 600))
    # Both child-routing overloads preserve visible text and accessible names.
    test_check(app.view.child_count() == 10)
    for offset in range(0, 10, 5):
        test_check(app.view.child(offset).text == "Visible editor")
        test_check(app.view.child(offset + 1).semantics.label == "Visible editor")
        test_check(app.view.child(offset + 1).semantics.hint == "Enter your name")
        test_check(app.view.child(offset + 2).text == "two")
        test_check(app.view.child(offset + 2).semantics.label == "Named editor")
        test_check(app.view.child(offset + 3).text == "Visible check")
        test_check(app.view.child(offset + 3).semantics.label == "Visible check")
        test_check(app.view.child(offset + 4).text == "")
        test_check(app.view.child(offset + 4).semantics.label == "Named check")

struct ThemedPane(Pane):
    comptime Context = NoneType

    def __init__(out self):
        pass

    def tap(mut self):
        pass

    def tap_context(mut self, mut context: NoneType):
        pass

    def render(self, mut ui: UI[Self, Self.Context], context: NoneType):
        ui.button("Child primary", Self.tap, role=RecipeRole.primary())
        ui.button("Child destructive", Self.tap_context, False, role=RecipeRole.destructive())

struct ThemedRoot(Screen):
    var count: Int

    def __init__(out self):
        self.count = 0

    def increment(mut self):
        self.count += 1

    def route(mut self, key: Int, action: Action[ThemedPane]):
        pass

    def route_context(mut self, mut context: NoneType, key: Int, action: Action[ThemedPane]):
        pass

    def render(self, mut ui: UI[Self]):
        ui.button("Primary " + String(self.count), Self.increment, role=RecipeRole.primary())
        ui.button("Ordinary", Self.increment)
        ui.child(ThemedPane(), NoneType(), Self.route, key=1)
        ui.child(ThemedPane(), NoneType(), Self.route_context, key=2)

def check_authoring_color(actual: Color, expected: Color):
    test_check(actual.red == expected.red and actual.green == expected.green)
    test_check(actual.blue == expected.blue and actual.alpha == expected.alpha)

def persistent_host_theme_and_recipe_roles():
    var bounds = Rect(0, 0, 520, 600)
    var light = light_theme()
    var app = App(HandlerHost(ThemedRoot(), theme=light), bounds)
    test_check(app.view.has_explicit_theme)
    test_check(app.view.child_count() == 6)
    check_authoring_color(app.view.surface_style.fill, light.surface.fill)
    check_authoring_color(app.view.child(0).style.fill, light.tokens.colors.primary)
    check_authoring_color(app.view.child(1).style.fill, light.button.fill)
    # Both child routes and both callback signatures preserve the recipe role.
    for offset in range(2, 6, 2):
        check_authoring_color(app.view.child(offset).style.fill, light.tokens.colors.primary)
        check_authoring_color(app.view.child(offset + 1).style.fill, light.tokens.colors.destructive)
        test_check(not app.view.child(offset + 1).enabled)
        test_check(not app.view.child(offset + 1).semantics.enabled)
    var target = app.view.child(0).id
    _ = app.dispatch(Event(SemanticActionEvent(target, ACTION_INCREMENT)))
    test_check(app.component.root.count == 0)
    test_check(app.dispatch(Event(SemanticActionEvent(target, ACTION_PRESS))))
    test_check(app.component.root.count == 1)
    test_check(app.view.child(0).id == target)
    test_check(app.view.child(0).text == "Primary 1")
    check_authoring_color(app.view.child(0).style.fill, light.tokens.colors.primary)
    check_authoring_color(app.view.surface_style.fill, light.surface.fill)
    var copied = app.component
    copied.refresh()
    check_authoring_color(copied.build(bounds).child(0).style.fill, light.tokens.colors.primary)
    reset_headless(app, ThemedRoot())
    check_authoring_color(app.view.child(0).style.fill, light.tokens.colors.primary)
    test_check(app.view.has_explicit_theme)

    var inherited = HandlerHost(ThemedRoot()).build(bounds)
    test_check(not inherited.has_explicit_theme)
    var parent = ColumnView(bounds, 0, 0)
    parent.set_theme(emerald_theme())
    parent.add_component_view_to(-1, 100, inherited, 1000)
    check_authoring_color(parent.child(1).style.fill, emerald_theme().tokens.colors.primary)
    check_authoring_color(parent.child(2).style.fill, emerald_theme().button.fill)
    parent.add_component_view_to(-1, 200, app.component.build(bounds), 2000)
    parent.set_theme(dark_theme())
    check_authoring_color(parent.child(1).style.fill, dark_theme().tokens.colors.primary)
    check_authoring_color(parent.child(8).style.fill, light.tokens.colors.primary)

    var blue = Color(0.1, 0.3, 0.7, 1)
    var tinted = App(HandlerHost(ThemedRoot(), theme_override=ThemeOverride(primary=blue)), bounds)
    var save = tinted.view.child(0).id
    test_check(tinted.dispatch(Event(SemanticActionEvent(save, ACTION_PRESS))))
    test_check(tinted.view.child(0).text == "Primary 1")
    check_authoring_color(tinted.view.child(0).style.fill, blue)
    reset_headless(tinted, ThemedRoot())
    var mounted = ColumnView(bounds, 0, 0)
    mounted.add_component_view_to(-1, 300, tinted.component.build(bounds), 3000)
    mounted.set_theme(light)
    check_authoring_color(mounted.child(1).style.fill, blue)
    check_authoring_color(mounted.child(1).style.text, light.tokens.colors.primary_text)
    check_authoring_color(mounted.child(2).style.fill, light.button.fill)

def reset_preserves_unrelated_queue_capacity():
    var app = App(HandlerHost(Root()), Rect(0, 0, 520, 320))
    var owned = schedule_action(app, root_button_id(app), 1, "owned", 60.0)
    # Reset must not leave a cancellation result occupying the shared queue.
    reset_headless(app, Root())
    test_check(not complete_action(app, owned))
    test_check(app.requests.ready_count() == 0)
    for key in range(app.requests.capacity()):
        var unrelated = app.schedule_request(key, "unrelated", 60.0)
        test_check(app.complete_request(unrelated, TASK_COMPLETED))
    test_check(app.requests.ready_count() == app.requests.capacity())
    test_check(app.requests.dropped_count() == 0)
    for key in range(app.requests.capacity()):
        var result = app.requests.pop_ready()
        test_check(result.key == key and app.requests.should_deliver(result))
    test_check(len(app.requests.tasks.tasks) == 0)

def embedded_model_reset():
    # A parent can retire one host without replacing App's shared scheduler.
    var app = App(HandlerHost(Root()), Rect(0, 0, 520, 320))
    var target = root_button_id(app)
    var action = app.component.capture(target)
    var event = Event(SemanticActionEvent(target, ACTION_PRESS))
    var queued = app.component.queue(event)
    var owned = schedule_action(app, target, 91, "owned", 60.0)
    var sibling = app.schedule_request(92, "sibling", 60.0)
    test_check(app.complete_request(owned.handle, TASK_COMPLETED))
    test_check(app.complete_request(sibling, TASK_COMPLETED))
    app.component.reset_model(Root())
    app.rebuild()
    test_check(root_button_id(app) > target)
    test_check(not app.component.accepts(queued))
    test_check(not app.component.deliver_action(action))
    test_check(not app.dispatch(event))
    test_check(app.component.root.count == 0)
    test_check(not complete_action(app, owned))
    test_check(app.requests.ready_count() == 1)
    var result = app.requests.pop_ready()
    test_check(result.key == 92 and app.requests.should_deliver(result))

def interleaved_control_ids():
    # Embedded slots may share an unbounded allocation space by residue.
    var left = HandlerHost(Root(), id_stride=5)
    var right = HandlerHost(Root(), id_stride=5)
    for lifetime in range(250):
        for control in left.ui.controls:
            test_check(control.id % 5 == 1)
            for other in right.ui.controls:
                test_check(control.id != other.id + 1)
        left.reset_model(Root())
        if lifetime % 3 == 0:
            right.reset_model(Root())
    test_check(left.ui.next_id > 1000)


def main() raises:
    root_and_copy_lifetimes()
    collection_lifetimes_and_reorder()
    copied_action_lifetime()
    sibling_under_pressure(0, False, False)
    sibling_under_pressure(1, False, False)
    sibling_under_pressure(0, True, False)
    sibling_under_pressure(0, False, True)
    replacement_preserves_neighbors()
    replacement_at_capacity()
    retry_before_drain()
    request_statuses_and_bounded_storage()
    integrated_reset_and_backend_guard()
    existing_app_loop_and_editing_state()
    visible_and_accessible_labels()
    persistent_host_theme_and_recipe_roles()
    reset_preserves_unrelated_queue_capacity()
    embedded_model_reset()
    interleaved_control_ids()
    print("PASS authoring lifetimes, request delivery, and reset contracts")
