"""High-level component lifecycle for mounting, updating, and rendering."""

from std.collections import List
from std.reflection import reflect

from .component import Component
from .clipboard import ClipboardBackend
from .accessibility import AccessibilitySnapshot, ACTION_PRESS
from .auto_history import AutomaticHistory, history_command
from .history import HISTORY_REDO_ACTION, HISTORY_UNDO_ACTION
from .invalidation import (
    INVALIDATE_ALL,
    INVALIDATE_CONTENT,
    INVALIDATE_LAYOUT,
    INVALIDATE_STRUCTURE,
    Invalidation,
)
from .event import (
    CLICK_KIND,
    COMPOSITION_END_KIND,
    COMPOSITION_UPDATE_KIND,
    CompositionEvent,
    KEY_DOWN_KIND,
    KEY_C,
    KEY_DOWN,
    KEY_LEFT,
    KEY_TAB,
    KEY_RIGHT,
    KEY_UP,
    KEY_V,
    KEY_X,
    MOD_COMMAND,
    MOD_CONTROL,
    MOD_SHIFT,
    NO_ACTION,
    NONE_KIND,
    POINTER_MOVE_KIND,
    POINTER_DOWN_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    TEXT_INPUT_KIND,
    WINDOW_RESIZED_KIND,
    ClickEvent,
    ActionEvent,
    POINTER_CANCEL_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    ACTION_KIND,
    FOCUS_KIND,
    Event,
    FrameEvent,
    TaskEvent,
    PointerEvent,
)
from .geometry import Point, Rect
from .paint import PaintCommands, Renderer
from .column_runtime import ColumnRuntime
from .reactivity import ActionMessage, ActionQueue
from .execution import ExecutionWorkCounters, LocalizedExecution
from .layout import ROW_AXIS
from .scrollbar import (
    SCROLLBAR_HIT_THUMB,
    SCROLLBAR_HIT_TRACK,
    SCROLLBAR_HORIZONTAL,
    SCROLLBAR_VERTICAL,
    ScrollbarState,
)
from .tasks import (
    RequestHandle,
    RequestScopeHandle,
    RequestScheduler,
    TASK_COMPLETED,
    TaskHandle,
    TaskScheduler,
)
from .column_view import ColumnView
from .view_node import CONTAINER_KIND, ROOT_SCROLL_ID, SLIDER_KIND, TEXT_INPUT_VIEW_KIND
from .window import WindowBackend
from .session_file import SessionFile, SessionState


struct App[ComponentType: Component & Deinitable]:
    """Own a component, its current view, and its retained runtime."""

    comptime _HistoryModel = Self.ComponentType.history_options.State
    comptime _HistoryStorage = (
        AutomaticHistory[Self._HistoryModel]
        if Self.ComponentType.history_options.enabled
        else NoneType
    )

    var component: Self.ComponentType
    var root_bounds: Rect
    var view: ColumnView
    var runtime: ColumnRuntime
    var clipboard: String
    var pending: Invalidation
    var tasks: TaskScheduler
    var requests: RequestScheduler
    var scroll_ids: List[Int]
    var scroll_values: List[Float32]
    var _press_pointer_id: Int
    var scrollbar_pointer_id: Int
    var scrollbar_target_id: Int
    var scrollbar_grab_offset: Float32
    var scrollbar_dragging: Bool
    var localized_enabled: Bool
    var local_execution: LocalizedExecution
    var animation_frames_requested: Bool
    var force_repaint_requested: Bool
    var _history: Self._HistoryStorage
    var _undo_enabled: Bool
    var _redo_enabled: Bool
    var _view_rebuilt_since_begin: Bool

    def __init__(out self, component: Self.ComponentType, bounds: Rect):
        self.component = component
        self.root_bounds = bounds
        self.runtime = ColumnRuntime()
        self.view = self.component.build(bounds)
        self.clipboard = ""
        self.pending = Invalidation()
        self.pending.invalidate(INVALIDATE_ALL, bounds)
        self.tasks = TaskScheduler()
        self.requests = RequestScheduler()
        self.animation_frames_requested = False
        self.force_repaint_requested = False
        self.scroll_ids = List[Int]()
        self.scroll_values = List[Float32]()
        self._press_pointer_id = -1
        self.scrollbar_pointer_id = -1
        self.scrollbar_target_id = -1
        self.scrollbar_grab_offset = 0.0
        self.scrollbar_dragging = False
        self.localized_enabled = self.component.supports_localized_execution()
        if self.localized_enabled:
            self.view = self.component.localized_view(bounds)
        self.local_execution = LocalizedExecution()
        _ = self.local_execution.add_scope(0)
        _ = self.local_execution.add_dependency(0, 0)
        _ = self.local_execution.invalidate_scope(0)
        _ = self.local_execution.take_dirty(0)
        comptime if Self.ComponentType.history_options.enabled:
            self._history = rebind[Self._HistoryStorage](
                AutomaticHistory[Self._HistoryModel].configured[Self.ComponentType.history_options]()
            )
        else:
            self._history = rebind[Self._HistoryStorage](None)
        self._undo_enabled = False
        self._redo_enabled = False
        self._view_rebuilt_since_begin = False
        self._configure_history_controls()
        self.runtime.reconcile(self.view)

    def _history_recorder[origin: Origin](ref[origin] self) -> ref[self._history] AutomaticHistory[Self._HistoryModel]:
        return rebind[AutomaticHistory[Self._HistoryModel]](self._history)

    def _history_model[origin: Origin](ref[origin] self) -> ref[self.component] Self._HistoryModel:
        comptime index = reflect[Self.ComponentType].field_index["model"]()
        comptime assert reflect[Self.ComponentType].field_types()[index] == Self._HistoryModel, "HistoryOptions must match component.model's type"
        return rebind[Self._HistoryModel](reflect[Self.ComponentType].field_ref[index](self.component))

    def can_undo(self) -> Bool:
        comptime if Self.ComponentType.history_options.enabled:
            return self._history_recorder().can_undo(self._history_model())
        else:
            return False

    def can_redo(self) -> Bool:
        comptime if Self.ComponentType.history_options.enabled:
            return self._history_recorder().can_redo(self._history_model())
        else:
            return False

    def redo_branches(self) -> List[String]:
        comptime if Self.ComponentType.history_options.enabled:
            return self._history_recorder().redo_branches(self._history_model())
        else:
            return List[String]()

    def undo(mut self) -> Bool:
        """Restore the parent snapshot and rebuild the view."""
        return self._apply_history_command(HISTORY_UNDO_ACTION)

    def redo(mut self, branch: Int = -1) -> Bool:
        """Restore the preferred child or choose a zero-based redo branch."""
        return self._apply_history_command(HISTORY_REDO_ACTION, branch)

    def _apply_history_command(mut self, command: Int, branch: Int = -1) -> Bool:
        comptime if Self.ComponentType.history_options.enabled:
            var canceled_capture = False
            var pointer = self._history_recorder().gesture_pointer()
            if pointer:
                canceled_capture = self.dispatch(Event(PointerEvent(
                    POINTER_CANCEL_KIND, Point(0.0, 0.0), pointer.value(), 0
                )))
            var changed = (
                self._history_recorder().undo(self._history_model())
                if command == HISTORY_UNDO_ACTION
                else self._history_recorder().redo(self._history_model(), branch)
            )
            if changed:
                self.rebuild()
            return changed or canceled_capture
        else:
            return False

    def begin_history_edit(mut self, label: String) raises:
        """Group subsequent mutations and events into an explicit edit."""
        comptime if Self.ComponentType.history_options.enabled:
            self._history_recorder().begin(self._history_model(), label)
            self._view_rebuilt_since_begin = False
            _ = self._refresh_history_controls()
        else:
            raise Error("The component has not enabled automatic history")

    def commit_history_edit(mut self) raises -> Bool:
        comptime if Self.ComponentType.history_options.enabled:
            var changed = self._history_recorder().commit(self._history_model())
            # A direct mutation can return the model to its starting value
            # after a dispatched event has already shown an intermediate one.
            if changed or self._view_rebuilt_since_begin:
                self.rebuild()
            else:
                _ = self._refresh_history_controls()
            return changed
        else:
            raise Error("The component has not enabled automatic history")

    def cancel_history_edit(mut self) raises:
        comptime if Self.ComponentType.history_options.enabled:
            self._history_recorder().cancel(self._history_model())
            self.rebuild()
        else:
            raise Error("The component has not enabled automatic history")

    def _configure_history_controls(mut self):
        comptime if Self.ComponentType.history_options.enabled:
            self._undo_enabled = self.can_undo()
            self._redo_enabled = self.can_redo()
            self.view.set_history_enabled(self._undo_enabled, self._redo_enabled)

    def _refresh_history_controls(mut self) -> Bool:
        if self._undo_enabled == self.can_undo() and self._redo_enabled == self.can_redo():
            return False
        self._configure_history_controls()
        self.runtime.reconcile(self.view)
        self.pending.invalidate(INVALIDATE_ALL, self.root_bounds)
        return True

    def update(mut self, event: ClickEvent) -> Bool:
        """Compatibility spelling for dispatching a pointer click."""
        return self.dispatch(Event(event))

    def update(mut self, event: Event) -> Bool:
        """Compatibility spelling for dispatching a routed event."""
        return self.dispatch(event)

    def tick(mut self, delta_seconds: Float32) -> Bool:
        """Deliver a frame tick and any task results ready at that time."""
        var changed = self.dispatch(Event(FrameEvent(delta_seconds)))
        return self.advance_tasks(delta_seconds) or changed

    def advance_tasks(mut self, delta_seconds: Float32) -> Bool:
        """Advance work without asking an idle component to animate."""
        var changed = False
        self.tasks.advance(delta_seconds)
        while self.tasks.has_ready():
            var result = self.tasks.pop_ready()
            var task_changed = self.dispatch(Event(
                TaskEvent(result.task_id, result.status, result.payload)
            ))
            changed = changed or task_changed
        self.requests.advance(delta_seconds)
        self.component.reconcile_requests(self.requests)
        while self.requests.has_ready():
            var result = self.requests.pop_ready()
            if self.requests.should_deliver(result):
                var request_changed = self.dispatch(Event(TaskEvent(
                    result.task_id,
                    result.status,
                    result.payload,
                    result.key,
                    result.generation,
                    result.scope_id,
                )))
                changed = changed or request_changed
        self.component.reconcile_requests(self.requests)
        return changed

    def request_animation_frames(mut self, enabled: Bool = True):
        """Opt the host loop into periodic frame ticks until disabled.

        Tasks always advance to their own deadlines. Components that animate
        request this cadence explicitly so an otherwise idle app can wait.
        """
        self.animation_frames_requested = enabled

    def needs_frame(self) -> Bool:
        """Return whether an unconsumed invalidation needs publication."""
        return not self.pending.is_empty()

    def next_wakeup_seconds(self) -> Float32:
        """Return the earliest task or request deadline, excluding animation."""
        var next = self.tasks.next_wakeup_seconds()
        var request = self.requests.next_wakeup_seconds()
        if request >= 0.0 and (next < 0.0 or request < next):
            next = request
        return next

    def frame_wait_seconds(
        self, elapsed_since_tick: Float32, frame_interval: Float32
    ) -> Float32:
        """Merge invalidation, scheduler and animation wake requirements."""
        if self.needs_frame():
            return 0.0
        var next = self.next_wakeup_seconds()
        if self.animation_frames_requested:
            var animation = max(Float32(0.0), frame_interval - elapsed_since_tick)
            if next < 0.0 or animation < next:
                next = animation
        return next

    def advance_driver_time(
        mut self,
        now: Int,
        mut last_time: Int,
        mut last_tick: Int,
        frame_interval: Float32,
    ) -> Bool:
        """Advance work at every wake and animation only at its deadline."""
        var delta = Float32(max(0, now - last_time)) / 1_000_000_000.0
        last_time = now
        var changed = self.advance_tasks(delta)
        var tick_elapsed = Float32(max(0, now - last_tick)) / 1_000_000_000.0
        if self.animation_frames_requested and tick_elapsed >= frame_interval:
            changed = self.dispatch(Event(FrameEvent(tick_elapsed))) or changed
            last_tick = now
        return changed

    def host_wait_seconds(
        self,
        now: Int,
        last_time: Int,
        last_tick: Int,
        frame_interval: Float32,
    ) -> Float32:
        """Return the next wait duration after accounting for frame work."""
        var elapsed = Float32(max(0, now - last_time)) / 1_000_000_000.0
        var wait = self.frame_wait_seconds(
            Float32(max(0, last_time - last_tick)) / 1_000_000_000.0,
            frame_interval,
        )
        if wait >= 0.0:
            wait = max(Float32(0.0), wait - elapsed)
        return wait

    def wait_for_host_work[WindowType: WindowBackend](
        self,
        mut window: WindowType,
        last_time: Int,
        last_tick: Int,
        frame_interval: Float32,
    ) raises:
        var wait = self.host_wait_seconds(window.clock_nanoseconds(), last_time, last_tick, frame_interval)
        window.wait_for_work(wait)

    def schedule_task(
        mut self,
        label: String,
        delay_seconds: Float32,
        payload: String = "",
    ) -> TaskHandle:
        """Schedule deterministic work; adapters may replace its result."""
        return self.tasks.schedule(label, delay_seconds, payload)

    def cancel_task(mut self, handle: TaskHandle) -> Bool:
        """Cancel a pending task and deliver its result on the next tick."""
        return self.tasks.cancel(handle)

    def schedule_request(
        mut self,
        key: Int,
        label: String,
        delay_seconds: Float32,
        payload: String = "",
    ) -> RequestHandle:
        """Schedule the current generation for a logical request key."""
        return self.requests.request(key, label, delay_seconds, payload)

    def create_request_scope(mut self) -> RequestScopeHandle:
        """Create a request lifetime scope for a mounted child or surface."""
        return self.requests.create_scope()

    def mount_request_scope(mut self, owner_key: Int) -> RequestScopeHandle:
        """Mount or reuse a request scope for one keyed child surface."""
        return self.requests.mount_scope(owner_key)

    def request_scope_for_owner(self, owner_key: Int) -> RequestScopeHandle:
        """Return the active request scope for a keyed child surface."""
        return self.requests.scope_for_owner(owner_key)

    def unmount_request_scope(mut self, owner_key: Int) -> Bool:
        """Close a keyed child scope and suppress its detached completions."""
        return self.requests.unmount_scope(owner_key)

    def mounted_request_scope_count(self) -> Int:
        """Return the number of active keyed child request scopes."""
        return self.requests.mounted_scope_count()

    def schedule_scoped_request(
        mut self,
        scope: RequestScopeHandle,
        key: Int,
        label: String,
        delay_seconds: Float32,
        payload: String = "",
    ) -> RequestHandle:
        """Schedule a request owned by one explicit lifetime scope."""
        return self.requests.request_in_scope(
            scope,
            key,
            label,
            delay_seconds,
            payload,
        )

    def cancel_request(mut self, handle: RequestHandle) -> Bool:
        """Cancel one request generation and deliver its result on tick."""
        return self.requests.cancel(handle)

    def cancel_request_key(mut self, key: Int) -> Bool:
        """Cancel the current request associated with a logical key."""
        return self.requests.cancel_key(key)

    def cancel_scoped_request_key(
        mut self,
        scope: RequestScopeHandle,
        key: Int,
    ) -> Bool:
        """Cancel the current request for a scoped logical key."""
        return self.requests.cancel_key_in_scope(scope, key)

    def cancel_request_scope(mut self, scope: RequestScopeHandle) -> Bool:
        """Close a scope and invalidate all of its pending requests."""
        return self.requests.cancel_scope(scope)

    def complete_request(
        mut self,
        handle: RequestHandle,
        status: Int = TASK_COMPLETED,
        payload: String = "",
    ) -> Bool:
        """Inject an adapter completion for a still-current request."""
        return self.requests.complete(handle, status, payload)

    def request_is_current(self, handle: RequestHandle) -> Bool:
        """Return whether a request handle is still current for its key."""
        return self.requests.is_current(handle)

    def request_scope_is_active(self, scope: RequestScopeHandle) -> Bool:
        """Return whether a request scope can still deliver completions."""
        return self.requests.scope_is_active(scope)

    def pending_request_count(self) -> Int:
        return self.requests.pending_count()

    def retained_request_count(self) -> Int:
        return self.requests.retained_count()

    def forget_task(mut self, handle: TaskHandle) -> Bool:
        """Release a terminal task record when the application no longer needs it."""
        return self.tasks.forget(handle)

    def register_execution_scope(
        mut self,
        scope_id: Int,
        parent_id: Int = -1,
    ) -> Bool:
        """Register a component state scope for localized invalidation."""
        return self.local_execution.add_scope(scope_id, parent_id)

    def register_execution_dependency(
        mut self,
        component_id: Int,
        scope_id: Int,
    ) -> Bool:
        """Connect a component to only the state scope it consumes."""
        return self.local_execution.add_dependency(component_id, scope_id)

    def invalidate_execution_scope(mut self, scope_id: Int) -> Bool:
        """Mark dependent components dirty without broad invalidation."""
        return self.local_execution.invalidate_scope(scope_id)

    def take_execution_dirty(mut self, component_id: Int) -> Bool:
        """Consume one localized rebuild token after running a typed builder."""
        return self.local_execution.take_dirty(component_id)

    def execution_build_count(self, component_id: Int) -> Int:
        return self.local_execution.build_count(component_id)

    def execution_work_counters(self) -> ExecutionWorkCounters:
        """Return root lifecycle work, including explicit fallback events."""
        return self.local_execution.work_counters()

    def dispatch_action(mut self, message: ActionMessage) -> Bool:
        """Deliver a typed action without inventing a pointer target."""
        var event = Event(ActionEvent(message.id, message.payload))
        comptime if Self.ComponentType.history_options.enabled:
            var command = history_command(event)
            if command != NO_ACTION:
                return self._apply_history_command(command)
            _ = self._history_recorder().before_event(self._history_model(), event)
            self._label_history_event(event)
        var changed = self._dispatch_action(event)
        return self._after_history_event() or changed

    def _dispatch_action(mut self, event: Event) -> Bool:
        var localized_result = self.try_localized(event)
        if localized_result != 0:
            return localized_result == 2
        var updated = self.component.update(event, self.view)
        if updated:
            self.rebuild()
        return updated

    def dispatch_actions(mut self, mut queue: ActionQueue) -> Bool:
        """Drain an explicit action queue through the component lifecycle."""
        var changed = False
        while queue.has_next():
            var next = queue.dequeue()
            changed = self.dispatch_action(next) or changed
        return changed

    def task_status(self, handle: TaskHandle) -> Int:
        return self.tasks.status(handle)

    def pending_task_count(self) -> Int:
        return self.tasks.pending_count()

    def ready_task_count(self) -> Int:
        return self.tasks.ready_count()

    def dispatch(mut self, event: Event) -> Bool:
        """Route an event through focus, hit-testing, and component state."""
        comptime if Self.ComponentType.history_options.enabled:
            var command = history_command(event)
            if command != NO_ACTION:
                return self._apply_history_command(command)
            _ = self._history_recorder().before_event(self._history_model(), event)
        var changed = self._dispatch(event)
        return self._after_history_event() or changed

    def _label_history_event(mut self, event: Event):
        comptime if Self.ComponentType.history_options.enabled:
            if self._history_recorder()._is_recording_event():
                self._history_recorder().label_event(self.component.history_label(event))

    def _after_history_event(mut self) -> Bool:
        comptime if Self.ComponentType.history_options.enabled:
            var changed = self._history_recorder().after_event(self._history_model())
            return self._refresh_history_controls() or changed
        else:
            return False

    def _dispatch(mut self, event: Event) -> Bool:
        if event.kind == WINDOW_RESIZED_KIND:
            return self.resize(
                Rect(
                    self.root_bounds.x,
                    self.root_bounds.y,
                    event.size.width,
                    event.size.height,
                )
            )

        if event.kind == FOCUS_KIND:
            # Focus is runtime state, never a component action or pointer press.
            if event.target < 0:
                return False
            var previous_focus = self.runtime.focus_id()
            if not event.focused and previous_focus != event.target:
                return False
            var changed = self.runtime.set_focus(event.target if event.focused else -1)
            if changed and previous_focus != -1:
                if self.end_composition(previous_focus):
                    self.rebuild()
            return changed

        if event.kind == KEY_DOWN_KIND and self.is_clipboard_command(event):
            self._label_history_event(event)
            return self.dispatch_clipboard(event)

        var routed = event
        var focus_changed = False
        var pointer_changed = False
        var rebuilt = False
        var retained = False
        var component_dispatched = False
        var updated = False
        # A retained control has one press owner. Another pointer cannot
        # retarget, finish or cancel that gesture.
        if (
            self.runtime.pressed_view_id() != -1
            and self._press_pointer_id != event.pointer_id
            and (
                event.kind == POINTER_DOWN_KIND or event.kind == POINTER_MOVE_KIND
                or event.kind == POINTER_UP_KIND or event.kind == POINTER_CANCEL_KIND
                or event.kind == DRAG_BEGIN_KIND or event.kind == DRAG_UPDATE_KIND
                or event.kind == DROP_KIND
            )
        ):
            return False
        var scrollbar_handled = False
        var pointer_intercepted = (
            event.kind == CLICK_KIND
            or event.kind == POINTER_DOWN_KIND
            or event.kind == POINTER_MOVE_KIND
            or event.kind == POINTER_UP_KIND
            or event.kind == POINTER_CANCEL_KIND
            or event.kind == DRAG_BEGIN_KIND
            or event.kind == DRAG_UPDATE_KIND
            or event.kind == DROP_KIND
        ) and self.component.intercepts_pointer(event)

        if event.kind == CLICK_KIND and not pointer_intercepted:
            # A synthetic click has no matching up event. Respect the overlay
            # without acquiring a drag or delivering a click to its background.
            scrollbar_handled = self.scrollbar_target_at(event.position) != -1
        elif event.kind == POINTER_DOWN_KIND and not pointer_intercepted:
            var scrollbar_target = self.scrollbar_target_at(event.position)
            if scrollbar_target != -1:
                var scrollbar = self.scrollbar_state_for(scrollbar_target)
                var track = self.scrollbar_track_for(scrollbar_target)
                var hit = scrollbar.hit_test(track, event.position)
                if hit == SCROLLBAR_HIT_THUMB:
                    var geometry = scrollbar.geometry(track)
                    self.scrollbar_pointer_id = event.pointer_id
                    self.scrollbar_target_id = scrollbar_target
                    self.scrollbar_dragging = True
                    if scrollbar.orientation == SCROLLBAR_VERTICAL:
                        self.scrollbar_grab_offset = (
                            event.position.y - geometry.thumb.y
                        )
                    else:
                        self.scrollbar_grab_offset = (
                            event.position.x - geometry.thumb.x
                        )
                    scrollbar_handled = True
                elif hit == SCROLLBAR_HIT_TRACK:
                    self.scrollbar_pointer_id = event.pointer_id
                    self.scrollbar_target_id = scrollbar_target
                    self.scrollbar_grab_offset = 0.0
                    self.scrollbar_dragging = False
                    if scrollbar.handle_track_click(track, event.position):
                        self.remember_scroll(
                            scrollbar_target,
                            scrollbar.offset,
                        )
                        self.view.set_scroll_offset(
                            scrollbar_target,
                            scrollbar.offset,
                        )
                        self.view.layout()
                        self.runtime.reconcile(self.view)
                        pointer_changed = True
                    scrollbar_handled = True
                if scrollbar_handled:
                    pointer_changed = True
                    pointer_changed = self.runtime.set_hover(-1) or pointer_changed
        elif (
            self.scrollbar_pointer_id >= 0
            and event.pointer_id == self.scrollbar_pointer_id
            and (
                event.kind == POINTER_MOVE_KIND
                or event.kind == POINTER_UP_KIND
                or event.kind == POINTER_CANCEL_KIND
                or event.kind == DRAG_BEGIN_KIND
                or event.kind == DRAG_UPDATE_KIND
                or event.kind == DROP_KIND
            )
        ):
            scrollbar_handled = True
            var scrollbar_target = self.scrollbar_target_id
            if event.kind == DRAG_BEGIN_KIND:
                pointer_changed = True
            elif (
                event.kind == POINTER_MOVE_KIND
                or event.kind == DRAG_UPDATE_KIND
            ):
                if self.scrollbar_dragging:
                    var scrollbar = self.scrollbar_state_for(scrollbar_target)
                    var track = self.scrollbar_track_for(scrollbar_target)
                    var next = scrollbar.offset_for_thumb_position(
                        track,
                        event.position,
                        self.scrollbar_grab_offset,
                    )
                    var current = self.view.scroll_offset_for(scrollbar_target)
                    if next != current:
                        self.remember_scroll(scrollbar_target, next)
                        self.view.set_scroll_offset(scrollbar_target, next)
                        self.view.layout()
                        self.runtime.reconcile(self.view)
                        pointer_changed = True
                pointer_changed = self.runtime.set_hover(-1) or pointer_changed
            elif (
                event.kind == POINTER_UP_KIND
                or event.kind == POINTER_CANCEL_KIND
                or event.kind == DROP_KIND
            ):
                self.scrollbar_pointer_id = -1
                self.scrollbar_target_id = -1
                self.scrollbar_grab_offset = 0.0
                self.scrollbar_dragging = False
                pointer_changed = True

        if event.kind == CLICK_KIND or event.kind == POINTER_DOWN_KIND:
            var target = (
                -1
                if scrollbar_handled
                else self.runtime.hit_test(event.position)
            )
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            var previous_focus = self.runtime.focus_id()
            if (
                not pointer_intercepted
                and (event.kind == POINTER_DOWN_KIND or target != -1)
            ):
                focus_changed = self.runtime.set_focus(target)
                if focus_changed and previous_focus != -1:
                    if self.end_composition(previous_focus):
                        self.rebuild()
                        rebuilt = True
            if event.kind == POINTER_DOWN_KIND:
                self._press_pointer_id = event.pointer_id
                pointer_changed = self.runtime.press(target) or pointer_changed
                if pointer_intercepted:
                    pointer_changed = self.runtime.set_hover(-1) or pointer_changed
        elif event.kind == POINTER_MOVE_KIND:
            var hover_target = self.runtime.hit_test(event.position)
            if self.scrollbar_target_at(event.position) != -1:
                # Painted scrollbars sit above the widget stream. Do not let
                # a control behind the track light up while the pointer is
                # over the affordance.
                hover_target = -1
            var captured_target = self.runtime.pressed_view_id()
            var target = (
                -1
                if scrollbar_handled
                else (captured_target if captured_target != -1 else hover_target)
            )
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            if not scrollbar_handled and not pointer_intercepted:
                pointer_changed = self.runtime.set_hover(hover_target) or pointer_changed
        elif event.kind == POINTER_UP_KIND:
            var hover_target = self.runtime.hit_test(event.position)
            if self.scrollbar_target_at(event.position) != -1:
                # Releasing over an overlay scrollbar is outside the pressed
                # control, so the click must be cancelled rather than sent
                # through the painted track.
                hover_target = -1
            var captured_target = self.runtime.pressed_view_id()
            var target = (
                -1
                if scrollbar_handled
                else (captured_target if captured_target != -1 else hover_target)
            )
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            if not scrollbar_handled and not pointer_intercepted:
                pointer_changed = self.runtime.set_hover(hover_target) or pointer_changed
            var activated = False
            if pointer_intercepted:
                # A scene popup is not present in the retained hit-test tree;
                # the underlying target can therefore differ between press
                # and release. Let the popup inspect a synthetic click while
                # suppressing the underlying control's activation.
                _ = self.runtime.cancel_press()
                routed.kind = CLICK_KIND
                pointer_changed = True
            elif captured_target != -1 and hover_target != captured_target:
                # Pointer capture keeps the release routed to the original
                # control, but leaving its bounds cancels activation.
                _ = self.runtime.cancel_press()
                pointer_changed = True
            else:
                activated = self.runtime.release(target)
            if activated:
                routed.kind = CLICK_KIND
                pointer_changed = True
        elif event.kind == POINTER_CANCEL_KIND:
            var target = self.runtime.pressed_view_id()
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            pointer_changed = self.runtime.set_hover(-1) or pointer_changed
            pointer_changed = self.runtime.cancel_press() or pointer_changed
        elif event.kind == DRAG_BEGIN_KIND:
            # Preserve pointer capture across the transition from a native
            # mouse drag to the backend-neutral drag stream. A drag can begin
            # outside the original control while still belonging to it.
            var target = self.runtime.pressed_view_id()
            if target == -1 and not scrollbar_handled:
                target = self.runtime.hit_test(event.position)
            if scrollbar_handled:
                target = -1
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            if self.runtime.pressed_view_id() == -1:
                self._press_pointer_id = event.pointer_id
                pointer_changed = self.runtime.press(target) or pointer_changed
        elif event.kind == DRAG_UPDATE_KIND:
            var captured_target = self.runtime.pressed_view_id()
            var hover_target = self.runtime.hit_test(event.position)
            if self.scrollbar_target_at(event.position) != -1:
                hover_target = -1
            var target = captured_target
            if target == -1 and not scrollbar_handled:
                target = self.runtime.hit_test(event.position)
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            if not scrollbar_handled and not pointer_intercepted:
                pointer_changed = self.runtime.set_hover(hover_target) or pointer_changed
        elif event.kind == DROP_KIND:
            var captured_target = self.runtime.pressed_view_id()
            var target = captured_target
            if target == -1 and not scrollbar_handled:
                target = self.runtime.hit_test(event.position)
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            pointer_changed = self.runtime.cancel_press() or pointer_changed
        elif event.kind == SCROLL_KIND:
            var target = self.runtime.scroll_target(event.position)
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
            self._label_history_event(routed)
            # Embedded canvases get first refusal. Moving the outer portal
            # before a child sees its wheel event can make one gesture affect
            # two viewports and invalidate the child's pointer coordinates.
            component_dispatched = True
            var localized_result = self.try_localized(routed)
            if localized_result != 0:
                rebuilt = localized_result == 2
            else:
                retained = self.component.update_retained(routed, self.view)
                if not retained:
                    updated = self.component.update(routed, self.view)
            if localized_result == 0 and not updated and not retained and target != -1:
                var current = self.scroll_offset_for(target)
                var delta = event.scroll_delta.y
                if (
                    self.view.scroll_axis_for(target) == ROW_AXIS
                    and event.scroll_delta.x != 0.0
                ):
                    delta = event.scroll_delta.x
                var next = current + delta
                var maximum = self.view.scroll_max_offset(target)
                if next < 0.0:
                    next = 0.0
                if next > maximum:
                    next = maximum
                if next != current:
                    self.remember_scroll(target, next)
                    self.view.set_scroll_offset(target, next)
                    self.view.layout()
                    self.runtime.reconcile(self.view)
                    pointer_changed = True
        elif event.kind == ACTION_KIND:
            # Application actions may be addressed to a concrete view (for
            # example from accessibility) or to the currently focused view.
            # Preserve the action id; it is not the view's optional action id.
            var target = event.target
            if target == -1:
                target = self.runtime.focus_id()
            routed.set_target(target)
            routed.set_action(event.action_id)
        elif (
            event.kind == TEXT_INPUT_KIND
            or event.kind == COMPOSITION_UPDATE_KIND
            or event.kind == COMPOSITION_END_KIND
        ):
            # Native accessibility setters may address a text field directly,
            # while keyboard/IME events continue to follow keyboard focus.
            var target = event.target
            if target == -1:
                target = self.runtime.focus_id()
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
        elif event.kind == KEY_DOWN_KIND:
            if event.key == KEY_TAB:
                var previous_focus = self.runtime.focus_id()
                var moved = self.runtime.move_focus(
                    (event.modifiers & MOD_SHIFT) != 0
                )
                if moved and previous_focus != -1:
                    if self.end_composition(previous_focus):
                        self.rebuild()
                        rebuilt = True
                if moved:
                    self._reveal_keyboard_focus()
                return moved or rebuilt
            if self.can_move_focus_direction(event.key):
                var previous_focus = self.runtime.focus_id()
                var moved = self.runtime.move_focus_direction(event.key)
                if moved:
                    if previous_focus != -1:
                        if self.end_composition(previous_focus):
                            self.rebuild()
                    self._reveal_keyboard_focus()
                    return True
            var target = self.runtime.focus_id()
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))
        else:
            var target = self.runtime.focus_id()
            routed.set_target(target)
            routed.set_action(self.runtime.action_for(target))

        if not component_dispatched:
            comptime if Self.ComponentType.history_options.enabled:
                if (
                    routed.is_activation()
                    and not pointer_intercepted
                    and (event.kind != ACTION_KIND or event.target != -1)
                ):
                    var command = self.runtime.action_for(routed.target)
                    if command == HISTORY_UNDO_ACTION or command == HISTORY_REDO_ACTION:
                        var history_changed = self._after_history_event()
                        var navigated = self._apply_history_command(command)
                        if focus_changed or pointer_changed:
                            self.pending.invalidate(INVALIDATE_ALL, self.retained_region(routed))
                        return navigated or history_changed or focus_changed or pointer_changed or rebuilt
                self._label_history_event(routed)
            var localized_result = self.try_localized(routed)
            if localized_result != 0:
                rebuilt = localized_result == 2
            else:
                retained = self.component.update_retained(routed, self.view)
                if not retained:
                    updated = self.component.update(routed, self.view)
        if retained:
            _ = self.local_execution.invalidate_scope(0)
            _ = self.local_execution.discard_dirty(0)
            _ = self.local_execution.clear_scope(0)
        if updated:
            if self.component.intercepts_pointer(routed):
                pointer_changed = self.runtime.set_hover(-1) or pointer_changed
            var reset_id = self.component.scroll_reset_target(routed)
            if reset_id != -1:
                self.reset_scroll(reset_id)
            self.rebuild()
        var changed = focus_changed or pointer_changed or rebuilt or updated or retained
        if changed and not rebuilt and not updated:
            self.pending.invalidate(INVALIDATE_ALL, self.retained_region(routed))
        return changed

    def retained_region(self, event: Event) -> Rect:
        """Return the dirty region for an update that rebuilt no view.

        A retained update settles inside the node it was routed to, so the
        pending region is that node's bounds. Unrouted events keep the root
        region because their owner is not known here.
        """
        var target = event.target
        if target == -1:
            return self.root_bounds
        var bounds = self.view.bounds_for(target)
        if bounds.width <= 0.0 or bounds.height <= 0.0:
            return self.root_bounds
        return bounds

    def end_composition(mut self, target: Int) -> Bool:
        """Cancel marked text when focus leaves a text-input control."""
        if target == -1:
            return False
        var event = Event(CompositionEvent())
        event.set_target(target)
        event.set_action(self.runtime.action_for(target))
        var localized_result = self.try_localized(event)
        if localized_result != 0:
            return localized_result == 2
        return self.component.update(event, self.view)

    def try_localized(mut self, event: Event) -> Int:
        """Dispatch through a component-owned keyed lane when available."""
        if not self.localized_enabled:
            return 0
        var result = self.component.localized_dispatch(event, self.view)
        if result == 2:
            self.rebuild_localized()
            self.local_execution.record_build(
                self.component.localized_last_child_nodes(),
                self.component.localized_last_child_commands(),
            )
        return result

    def can_move_focus_direction(self, key: Int) -> Bool:
        """Return whether an arrow key may perform semantic focus navigation."""
        if (
            key != KEY_LEFT
            and key != KEY_RIGHT
            and key != KEY_UP
            and key != KEY_DOWN
        ):
            return False
        var kind = self.runtime.focused_kind()
        if kind == SLIDER_KIND or self.component.owns_arrow_keys(self.runtime.focus_id()):
            return False
        if (
            kind == TEXT_INPUT_VIEW_KIND
            and (key == KEY_LEFT or key == KEY_RIGHT or self.runtime._focused_text_frame())
        ):
            return False
        return True

    def is_clipboard_command(self, event: Event) -> Bool:
        """Return whether an event is a command/control clipboard shortcut."""
        if (event.modifiers & (MOD_COMMAND | MOD_CONTROL)) == 0:
            return False
        return event.key == KEY_C or event.key == KEY_X or event.key == KEY_V

    def dispatch_clipboard(mut self, event: Event) -> Bool:
        """Apply a portable clipboard command through the component hooks."""
        var target = self.runtime.focus_id()
        if target == -1:
            return False
        var changed = False
        if event.key == KEY_C:
            self.clipboard = self.component.clipboard_copy(target, self.view)
            return False
        if event.key == KEY_X:
            self.clipboard = self.component.clipboard_cut(target, self.view)
            changed = self.clipboard.count_codepoints() > 0
        elif event.key == KEY_V:
            var clipboard = self.clipboard
            changed = self.component.clipboard_paste(target, clipboard, self.view)
        if changed:
            self.rebuild()
        return changed

    def clipboard_text(self) -> String:
        """Return the App-level clipboard contents."""
        return self.clipboard

    def set_clipboard(mut self, text: String):
        """Set the App-level clipboard used by portable paste commands."""
        self.clipboard = text

    def dispatch_with_clipboard[ClipboardType: ClipboardBackend](
        mut self,
        event: Event,
        mut clipboard: ClipboardType,
    ) raises -> Bool:
        """Dispatch an event while synchronizing command shortcuts to a backend."""
        if not (event.kind == KEY_DOWN_KIND and self.is_clipboard_command(event)):
            return self.dispatch(event)
        if event.key == KEY_V:
            self.set_clipboard(clipboard.paste())
        elif self.runtime.focus_id() == -1:
            # No Copy or Cut hook will run. The cached text may predate a
            # newer backend value, and even a successful Copy returns False.
            return self.dispatch(event)
        var changed = self.dispatch(event)
        if event.key == KEY_C or event.key == KEY_X:
            var copied = self.clipboard_text()
            if copied.count_codepoints() > 0:
                clipboard.copy(copied)
        return changed

    def resize(mut self, bounds: Rect) -> Bool:
        """Update the root geometry and rebuild if the size changed."""
        if (
            self.root_bounds.x == bounds.x
            and self.root_bounds.y == bounds.y
            and self.root_bounds.width == bounds.width
            and self.root_bounds.height == bounds.height
        ):
            return False
        self.root_bounds = bounds
        self.rebuild()
        return True

    def rebuild(mut self):
        """Rebuild the declarative view and reconcile retained children."""
        self.local_execution.record_root_fallback()
        _ = self.local_execution.invalidate_scope(0)
        self.view = self.component.build(self.root_bounds)
        self.apply_scroll_offsets()
        comptime if Self.ComponentType.history_options.enabled:
            self._view_rebuilt_since_begin = True
        self._configure_history_controls()
        self.runtime.reconcile(self.view)
        self.component.reconcile_requests(self.requests)
        if (
            self.scrollbar_pointer_id >= 0
            and self.view.scroll_max_offset(self.scrollbar_target_id) <= 0.0
        ):
            # A rebuild can remove or shrink the portal whose thumb owns the
            # pointer. Do not let a later mouse-up get swallowed by a dead
            # capture and leave the next gesture in the wrong state.
            self.scrollbar_pointer_id = -1
            self.scrollbar_target_id = -1
            self.scrollbar_grab_offset = 0.0
            self.scrollbar_dragging = False
        _ = self.local_execution.take_dirty(0)
        self.pending.invalidate(INVALIDATE_ALL, self.root_bounds)

    def rebuild_localized(mut self):
        """Recompose the parent around retained keyed child views."""
        self.view = self.component.localized_view(self.root_bounds)
        self.apply_scroll_offsets()
        comptime if Self.ComponentType.history_options.enabled:
            self._view_rebuilt_since_begin = True
        self._configure_history_controls()
        self.runtime.reconcile(self.view)
        self.component.reconcile_requests(self.requests)
        if (
            self.scrollbar_pointer_id >= 0
            and self.view.scroll_max_offset(self.scrollbar_target_id) <= 0.0
        ):
            self.scrollbar_pointer_id = -1
            self.scrollbar_target_id = -1
            self.scrollbar_grab_offset = 0.0
            self.scrollbar_dragging = False
        self.local_execution.record_parent_build()
        self.pending.invalidate(INVALIDATE_ALL, self.root_bounds)

    def _reveal_keyboard_focus(mut self):
        """Scroll vertically from the focused control out to the root."""
        var index = self.runtime.retained_index(self.runtime.focus_id())
        if index < 0 or self.view.published_geometry:
            return
        var bounds = self.runtime.widgets[index].bounds
        var top = bounds.y
        var bottom = top + bounds.height
        var parent_id = self.runtime.widgets[index].parent_id
        var changed = False
        for _ in range(self.runtime.widget_count() + 1):
            if bottom <= top:
                # A fixed clip can hide the entire control. Keep its eligibility
                # and avoid scrolling outer containers toward invisible content.
                break
            var id = ROOT_SCROLL_ID
            var viewport = self.runtime.root_bounds
            var clips = self.runtime.clip_to_bounds
            if parent_id != -1:
                id = parent_id
                index = self.runtime.retained_index(id)
                if index < 0:
                    break
                viewport = self.runtime.widgets[index].bounds
                clips = self.runtime.widgets[index].clip_children
                parent_id = self.runtime.widgets[index].parent_id
            var maximum = self.view.scroll_max_offset(id)
            var end = viewport.y + viewport.height
            if maximum > 0.0 and self.view.scroll_axis_for(id) != ROW_AXIS:
                # Move only as far as necessary. For a control taller than the
                # viewport, keep the viewport inside the control if possible.
                var start_delta = top - viewport.y
                var end_delta = bottom - end
                var delta = max(min(start_delta, end_delta), 0.0) + min(
                    max(start_delta, end_delta), 0.0
                )
                var current = self.view.scroll_offset_for(id)
                var next = min(max(current + delta, 0.0), maximum)
                if next != current:
                    self.remember_scroll(id, next)
                    self.view.set_scroll_offset(id, next)
                    # Account for this translation before checking the next
                    # ancestor so the whole chain needs just one layout pass.
                    top -= next - current
                    bottom -= next - current
                    changed = True
            if id == ROOT_SCROLL_ID:
                break
            if clips or maximum > 0.0:
                top = max(top, viewport.y)
                bottom = min(bottom, end)
        if changed:
            self.view.layout()
            self.runtime.reconcile(self.view)
            self.pending.invalidate(INVALIDATE_ALL, self.root_bounds)

    def scroll_offset_for(self, id: Int) -> Float32:
        """Return the app-owned persistent offset for a scroll container id."""
        for index in range(len(self.scroll_ids)):
            if self.scroll_ids[index] == id:
                return self.scroll_values[index]
        return self.view.scroll_offset_for(id)

    def scrollbar_track_for(self, id: Int) -> Rect:
        """Return the paint-space track used by one retained scrollbar."""
        var bounds = self.root_bounds
        if id != ROOT_SCROLL_ID:
            bounds = self.view.bounds_for(id)
        var axis = self.view.scroll_axis_for(id)
        if axis == ROW_AXIS:
            return Rect(
                bounds.x + 4.0,
                bounds.y + bounds.height - 12.0,
                bounds.width - 8.0,
                8.0,
            )
        return Rect(
            bounds.x + bounds.width - 12.0,
            bounds.y + 4.0,
            8.0,
            bounds.height - 8.0,
        )

    def scrollbar_state_for(self, id: Int) -> ScrollbarState:
        """Build the portable geometry state for one painted scrollbar."""
        var axis = self.view.scroll_axis_for(id)
        var orientation = (
            SCROLLBAR_HORIZONTAL if axis == ROW_AXIS else SCROLLBAR_VERTICAL
        )
        var bounds = self.root_bounds
        if id != ROOT_SCROLL_ID:
            bounds = self.view.bounds_for(id)
        var viewport = bounds.width if axis == ROW_AXIS else bounds.height
        var maximum = self.view.scroll_max_offset(id)
        var state = ScrollbarState(orientation, 18.0)
        state.set_metrics(viewport + maximum, viewport)
        _ = state.set_offset(self.view.scroll_offset_for(id))
        return state

    def scrollbar_target_at(self, position: Point) -> Int:
        """Return the topmost painted scrollbar under a pointer position."""
        var result = -1
        for index in range(self.view.child_count()):
            var node = self.view.child(index)
            if node.kind != CONTAINER_KIND:
                continue
            if self.view.scroll_max_offset(node.id) <= 0.0:
                continue
            if (
                self.view.point_is_visible(node, position)
                and self.scrollbar_track_for(node.id).contains(position)
            ):
                result = node.id
        if (
            self.view.scroll_max_offset(ROOT_SCROLL_ID) > 0.0
            and self.scrollbar_track_for(ROOT_SCROLL_ID).contains(position)
        ):
            result = ROOT_SCROLL_ID
        return result

    def remember_scroll(mut self, id: Int, offset: Float32):
        """Record an offset so a later component rebuild preserves it."""
        for index in range(len(self.scroll_ids)):
            if self.scroll_ids[index] == id:
                self.scroll_values[index] = offset
                return
        self.scroll_ids.append(id)
        self.scroll_values.append(offset)

    def reset_scroll(mut self, id: Int):
        """Reset an app-retained scroll offset before a component rebuild."""
        for index in range(len(self.scroll_ids)):
            if self.scroll_ids[index] == id:
                self.scroll_values[index] = 0.0
        self.view.set_scroll_offset(id, 0.0)

    def apply_scroll_offsets(mut self):
        """Reapply offsets retained independently of declarative component state."""
        # Establish the current viewport/content extents before clamping an
        # offset retained from an earlier declaration.
        self.view.layout()
        for index in range(len(self.scroll_ids)):
            var id = self.scroll_ids[index]
            var maximum = self.view.scroll_max_offset(id)
            var value = self.scroll_values[index]
            if value < 0.0:
                value = 0.0
            if value > maximum:
                value = maximum
            self.scroll_values[index] = value
            self.view.set_scroll_offset(id, value)
        self.view.layout()

    def paint(mut self) -> PaintCommands:
        """Return the current backend-neutral frame command stream."""
        var commands = self.runtime.paint()
        if commands.has_dirty_region():
            var flags = INVALIDATE_CONTENT
            if commands.removed_count() > 0:
                flags |= INVALIDATE_STRUCTURE
            self.pending.invalidate(flags, commands.dirty_region())
        return commands^

    def render[RendererType: Renderer](mut self, mut renderer: RendererType) raises:
        """Paint the current frame through any Moxi renderer."""
        var commands = self.paint()
        if not self.pending.is_empty() and not self.pending.has(
            INVALIDATE_CONTENT | INVALIDATE_LAYOUT | INVALIDATE_STRUCTURE
        ):
            renderer.update_accessibility(self.accessibility())
            self.clear_invalidation()
            return
        renderer.begin_frame()
        if renderer.supports_incremental():
            for index in range(commands.removed_count()):
                renderer.clear_region(commands.removed_region(index))
            for index in range(commands.count()):
                var command = commands.command(index)
                var needs_draw = command.is_changed()
                if self.force_repaint_requested and not needs_draw:
                    var forced_region = command.bounds.intersection(self.pending.bounds)
                    if command.has_clip:
                        forced_region = forced_region.intersection(command.clip_bounds)
                    needs_draw = forced_region.width > 0.0 and forced_region.height > 0.0
                    if needs_draw:
                        command.has_clip = True
                        command.clip_bounds = forced_region
                if needs_draw:
                    renderer.draw(command)
        else:
            for index in range(commands.count()):
                renderer.draw(commands.command(index))
        renderer.update_accessibility(self.accessibility())
        renderer.end_frame()
        self.clear_invalidation()

    @staticmethod
    def run_session[
        Model: SessionState & Deinitable,
        WindowType: WindowBackend,
        RendererType: Renderer,
    ](
        component: Self.ComponentType,
        bounds: Rect,
        mut window: WindowType,
        mut renderer: RendererType,
        session: SessionFile[Model],
    ) raises:
        """Restore ``component.model``, run a fresh App, then save on success.

        The component's ``model`` field must have the session's exact schema
        type. Restoration precedes the first view build; all other component
        fields and runtime state begin with the supplied component's values.
        The existing host and renderer follow the ordinary ``run`` lifecycle.
        A restore or run failure propagates without writing the session file.
        """
        comptime index = reflect[Self.ComponentType].field_index["model"]()
        comptime assert (
            reflect[Self.ComponentType].field_types()[index] == Model
        ), "App.run_session requires component.model to match SessionFile's state type"
        var restored = component
        _ = session.restore(rebind[Model](reflect[Self.ComponentType].field_ref[index](restored)))
        var application = Self(restored^, bounds)
        application.run(window, renderer)
        session.save(rebind[Model](reflect[Self.ComponentType].field_ref[index](application.component)))

    def run[
        WindowType: WindowBackend,
        RendererType: Renderer,
    ](
        mut self,
        mut window: WindowType,
        mut renderer: RendererType,
    ) raises:
        """Drive input, timers and requested animation without painting idle."""
        var last_time = window.clock_nanoseconds()
        var last_tick = last_time
        _ = self.tick(0.0)
        comptime if Self.ComponentType.history_options.enabled:
            window.set_history(self.can_undo(), self.can_redo())
        self.render(renderer)
        var interval = max(Float32(0.001), window.frame_interval_seconds())
        while window.is_open():
            window.pump()
            if not window.is_open():
                break
            var now = window.clock_nanoseconds()
            var changed = self.advance_driver_time(now, last_time, last_tick, interval)
            var event = window.poll_event()
            while event.kind != NONE_KIND:
                changed = self.dispatch(event) or changed
                event = window.poll_event()
            if changed or self.needs_frame():
                comptime if Self.ComponentType.history_options.enabled:
                    window.set_history(self.can_undo(), self.can_redo())
                self.render(renderer)
            if window.is_open():
                self.wait_for_host_work(window, last_time, last_tick, interval)
        comptime if Self.ComponentType.history_options.enabled:
            _ = self._history_recorder().finish_gesture(self._history_model())

    def run_with_clipboard[
        WindowType: WindowBackend,
        RendererType: Renderer,
        ClipboardType: ClipboardBackend,
    ](
        mut self,
        mut window: WindowType,
        mut renderer: RendererType,
        mut clipboard: ClipboardType,
    ) raises:
        """Run the event loop while synchronizing clipboard shortcuts."""
        var last_time = window.clock_nanoseconds()
        var last_tick = last_time
        _ = self.tick(0.0)
        comptime if Self.ComponentType.history_options.enabled:
            window.set_history(self.can_undo(), self.can_redo())
        self.render(renderer)
        var interval = max(Float32(0.001), window.frame_interval_seconds())
        while window.is_open():
            window.pump()
            if not window.is_open():
                break
            var now = window.clock_nanoseconds()
            var changed = self.advance_driver_time(now, last_time, last_tick, interval)
            var event = window.poll_event()
            while event.kind != NONE_KIND:
                changed = self.dispatch_with_clipboard(event, clipboard) or changed
                event = window.poll_event()
            if changed or self.needs_frame():
                comptime if Self.ComponentType.history_options.enabled:
                    window.set_history(self.can_undo(), self.can_redo())
                self.render(renderer)
            if window.is_open():
                self.wait_for_host_work(window, last_time, last_tick, interval)
        comptime if Self.ComponentType.history_options.enabled:
            _ = self._history_recorder().finish_gesture(self._history_model())

    def hit_test(self, position: Point) -> Int:
        """Return the focusable view id under a point, or -1."""
        return self.runtime.hit_test(position)

    def focus_id(self) -> Int:
        """Return the currently focused view id, or -1."""
        return self.runtime.focus_id()

    def hover_id(self) -> Int:
        """Return the currently hovered view id, or -1."""
        return self.runtime.hover_id()

    def pressed_id(self) -> Int:
        """Return the currently pressed view id, or -1."""
        return self.runtime.pressed_view_id()

    def action_id(self, target: Int) -> Int:
        """Return the stable action associated with a routed target."""
        return self.runtime.action_for(target)

    def accessibility(self) -> AccessibilitySnapshot:
        """Return backend-neutral semantics for the current view tree."""
        return self.runtime.accessibility()

    def view_is_valid(self) -> Bool:
        """Return whether the currently mounted view passed tree validation."""
        return not self.runtime.validation_failed()

    def pending_invalidation(self) -> Invalidation:
        """Return the merged invalidation awaiting the next render."""
        return self.pending

    def clear_invalidation(mut self):
        """Mark the current invalidation as consumed by a renderer."""
        self.pending.clear()
        self.force_repaint_requested = False

    def invalidate(mut self, flags: Int, bounds: Rect):
        """Request a redraw for a backend-neutral region and reason set."""
        self.pending.invalidate(flags, bounds)
        if (flags & (INVALIDATE_CONTENT | INVALIDATE_LAYOUT | INVALIDATE_STRUCTURE)) != 0:
            self.force_repaint_requested = True
