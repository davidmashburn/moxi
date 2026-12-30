"""Input-boundary recording for App and custom dispatch loops."""

from std.collections import List, Optional
from std.reflection import reflect

from .event import (
    ACTION_KIND,
    CLICK_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    Event,
    KEY_DOWN_KIND,
    KEY_TAB,
    KEY_Y,
    KEY_Z,
    MOD_COMMAND,
    MOD_CONTROL,
    MOD_SHIFT,
    NO_ACTION,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    SCROLL_KIND,
    TEXT_INPUT_KIND,
    TOUCH_BEGIN_KIND,
    TOUCH_END_KIND,
    TOUCH_UPDATE_KIND,
    WINDOW_RESIZED_KIND,
)
from .history import (
    HISTORY_REDO_ACTION,
    HISTORY_UNDO_ACTION,
    History,
    HistoryConfiguration,
    HistoryMode,
    _HistorySettings,
)


def history_command(event: Event) -> Int:
    """Recognize an explicit history action or a platform history shortcut."""
    if event.kind == ACTION_KIND:
        if (
            event.action_id == HISTORY_UNDO_ACTION
            or event.action_id == HISTORY_REDO_ACTION
        ):
            return event.action_id
    elif event.kind == KEY_DOWN_KIND:
        var modifiers = event.modifiers
        if event.key == KEY_Z:
            if modifiers == MOD_COMMAND or modifiers == MOD_CONTROL:
                return HISTORY_UNDO_ACTION
            if modifiers == (MOD_COMMAND | MOD_SHIFT) or modifiers == (
                MOD_CONTROL | MOD_SHIFT
            ):
                return HISTORY_REDO_ACTION
        if event.key == KEY_Y and modifiers == MOD_CONTROL:
            return HISTORY_REDO_ACTION
    return NO_ACTION


struct _DispatchGuard(ImplicitlyCopyable):
    var active: Bool

    def __init__(out self):
        self.active = False

    def __init__(out self, *, copy: Self):
        # Reentry belongs to the recorder running the handler. Its copies can
        # dispatch independently.
        self.active = False


struct AutomaticHistory[Model: ImplicitlyCopyable & Equatable & Deinitable](
    ImplicitlyCopyable
):
    """Record changed snapshots around input and group a captured pointer stream.

    The model is the undoable data. Keep focus, viewport, animation, and task
    state outside it. An untracked change to the model rebases snapshot history
    at the next edit, just as an external change does with History.
    """

    var _history: History[Self.Model]
    var _pointer: Optional[Int]
    var _touch: Bool
    var _manual: Bool
    var _dispatch_guard: _DispatchGuard
    var _event_recording: Bool
    var _event_finishes_edit: Bool
    var _interleaved_before: Optional[Self.Model]
    var _interleaved_label: String

    def __init__(
        out self,
        *,
        mode: HistoryMode = HistoryMode.LINEAR,
        limit: Optional[Int] = None,
    ) raises:
        self = Self(History[Self.Model](mode=mode, limit=limit))

    def __init__(out self, history: History[Self.Model]):
        self._history = history
        self._pointer = None
        self._touch = False
        self._manual = False
        self._dispatch_guard = _DispatchGuard()
        self._event_recording = False
        self._event_finishes_edit = False
        self._interleaved_before = None
        self._interleaved_label = ""

    @staticmethod
    def configured[Options: HistoryConfiguration]() -> Self:
        comptime assert (
            Options.mode == HistoryMode.SINGLE
            or Options.mode == HistoryMode.LINEAR
            or Options.mode == HistoryMode.TREE
        ), "Invalid history mode"
        comptime assert Options.limit == 0 or (
            Options.limit > 0 and Options.mode == HistoryMode.LINEAR
        ), "Only linear history can have a positive limit"
        return Self(
            History[Self.Model](_HistorySettings(Options.mode, Options.limit))
        )

    def is_gesture_active(self) -> Bool:
        return Bool(self._pointer)

    def gesture_pointer(self) -> Optional[Int]:
        return self._pointer

    def is_editing(self) -> Bool:
        return self._history.is_editing()

    def can_undo(self, model: Self.Model) -> Bool:
        return not self._manual and self._history._can_undo_snapshot(model)

    def can_redo(self, model: Self.Model) -> Bool:
        return not self._manual and self._history._can_redo_snapshot(model)

    def redo_branches(self, model: Self.Model) -> List[String]:
        if self._manual:
            return List[String]()
        return self._history._redo_snapshot_branches(model)

    def undo(mut self, mut model: Self.Model) -> Bool:
        _ = self.finish_gesture(model)
        return self._history.undo(model)

    def redo(mut self, mut model: Self.Model, branch: Int = -1) -> Bool:
        _ = self.finish_gesture(model)
        if branch == -1:
            return self._history.redo(model)
        return self._history.redo(model, branch)

    def begin(mut self, model: Self.Model, label: String) raises:
        """Start an explicit transaction between dispatches."""
        if self._event_recording:
            raise Error("Begin an explicit edit between automatic dispatches")
        _ = self.finish_gesture(model)
        self._history.begin(model, label)
        self._manual = True

    def commit(mut self, model: Self.Model) raises -> Bool:
        """Commit an explicit transaction."""
        if not self._manual:
            raise Error("No explicit history edit is active")
        self._manual = False
        return self._history._commit(model)

    def cancel(mut self, mut model: Self.Model) raises:
        """Roll back an explicit transaction."""
        if not self._manual:
            raise Error("No explicit history edit is active")
        self._history.cancel(model)
        self._manual = False

    def finish_gesture(mut self, model: Self.Model) -> Bool:
        """Retain captured changes and release the gesture on close or cancel.
        """
        if not self._pointer or self._event_recording:
            return False
        self._pointer = None
        if not self._history.is_editing():
            return False
        return self._history._commit(model)

    def before_event(mut self, model: Self.Model, event: Event) -> Bool:
        """Open a capture before dispatch. Returns any edit committed first."""
        if self._manual:
            return False

        var kind = event.kind
        var starts_pointer = (
            kind == POINTER_DOWN_KIND or kind == TOUCH_BEGIN_KIND
        )
        var is_drag = (
            kind == DRAG_BEGIN_KIND
            or kind == DRAG_UPDATE_KIND
            or kind == DROP_KIND
        )
        var is_touch = (
            kind == TOUCH_BEGIN_KIND
            or kind == TOUCH_UPDATE_KIND
            or kind == TOUCH_END_KIND
        )
        var is_pointer = (
            starts_pointer
            or is_drag
            or is_touch
            or kind == POINTER_MOVE_KIND
            or kind == POINTER_UP_KIND
            or kind == POINTER_CANCEL_KIND
        )
        var ends_pointer = (
            kind == POINTER_UP_KIND
            or kind == POINTER_CANCEL_KIND
            or kind == TOUCH_END_KIND
            or kind == DROP_KIND
        )
        var is_discrete = (
            kind == CLICK_KIND
            or (kind == KEY_DOWN_KIND and event.key != KEY_TAB)
            or kind == TEXT_INPUT_KIND
            or kind == ACTION_KIND
            or kind == SCROLL_KIND
        )
        var matches_pointer = self._pointer and (
            kind == CLICK_KIND
            or (
                event.pointer_id == self._pointer.value()
                and (self._touch == is_touch or kind == POINTER_CANCEL_KIND)
            )
        )
        if self._pointer and is_discrete and kind != CLICK_KIND:
            # Only a real edit should split the drag. Keep the pointer so
            # later movement can start a fresh segment after that edit.
            self._event_recording = True
            self._interleaved_before = Optional(model)
            self._interleaved_label = "Edit"
            return False

        var finalized = False
        if self._pointer and (
            kind == WINDOW_RESIZED_KIND
            or (starts_pointer and matches_pointer)
        ):
            finalized = self.finish_gesture(model)
            matches_pointer = False

        if not self._pointer and (starts_pointer or kind == DRAG_BEGIN_KIND):
            self._pointer = Optional(event.pointer_id)
            self._touch = is_touch
            matches_pointer = True

        self._event_recording = (
            matches_pointer and (is_pointer or kind == CLICK_KIND)
        ) or (not self._pointer and (is_discrete or kind == DROP_KIND))
        self._event_finishes_edit = self._event_recording and (
            not self._pointer or ends_pointer or kind == CLICK_KIND
        )

        if self._event_recording and not self._history.is_editing():
            var default_label = "Pointer gesture" if self._pointer else "Edit"
            self._history._begin(model, default_label)
        elif not self._event_recording and self._history.is_editing():
            self._interleaved_before = Optional(model)
        return finalized

    def label_event(mut self, label: String):
        """Set a nonempty label on the edit currently capturing input."""
        if self._event_recording and label:
            if self._interleaved_before:
                self._interleaved_label = label
            else:
                self._history._label = label

    def _is_recording_event(self) -> Bool:
        return self._event_recording

    def after_event(mut self, model: Self.Model) -> Bool:
        """Record a changed discrete edit or finish a completed gesture."""
        if self._interleaved_before and self._event_recording:
            self._event_recording = False
            var before = self._interleaved_before.value()
            self._interleaved_before = None
            if model == before:
                return False
            if self._history.is_editing():
                _ = self._history._commit(before)
            self._history._begin(before, self._interleaved_label)
            return self._history._commit(model)

        if self._interleaved_before:
            if model != self._interleaved_before.value():
                # A full snapshot cannot separate this background mutation
                # from a gesture in progress. Resume from the new baseline.
                self._history._finish_edit()
            self._interleaved_before = None

        var finishes_edit = self._event_finishes_edit
        self._event_recording = False
        self._event_finishes_edit = False
        if not finishes_edit:
            return False
        if self._pointer:
            return self.finish_gesture(model)
        return self._history._commit(model)

    def abort_event(mut self, mut model: Self.Model) raises:
        """Roll back capture after an exception from a custom handler."""
        if self._event_recording and self._interleaved_before:
            model = self._interleaved_before.value()
            self._interleaved_before = None
            self._event_recording = False
            return
        if self._event_recording:
            self._pointer = None
            self._event_recording = False
            self._event_finishes_edit = False
            self._history.cancel(model)
        else:
            _ = self.after_event(model)


def _dispatch_field[
    Owner: Deinitable,
    Field: Deinitable,
    index: Int,
](ref owner: Owner) -> ref[owner] Field:
    return rebind[Field](reflect[Owner].field_ref[index](owner))


def dispatch_with_history[
    Owner: Deinitable,
    Model: ImplicitlyCopyable & Equatable & Deinitable,
    model_field: StringLiteral = "model",
    history_field: StringLiteral = "history",
](
    mut owner: Owner,
    event: Event,
    handler: def(mut Owner, Event) raises thin -> Bool,
    *,
    label: String = "",
    redo_branch: Int = -1,
) raises -> Bool:
    """Run one custom dispatch through typed automatic history and commands.

    Nested dispatch through the same recorder raises before handling input.
    """
    comptime model = reflect[Owner].field_index[model_field]()
    comptime history = reflect[Owner].field_index[history_field]()
    comptime assert (
        model != history
    ), "Model and history must be distinct fields"
    comptime assert (
        reflect[Owner].field_types()[model] == Model
    ), "The captured field must match Model"
    comptime assert (
        reflect[Owner].field_types()[history] == AutomaticHistory[Model]
    ), "The history field must be AutomaticHistory[Model]"
    comptime Recorder = AutomaticHistory[Model]
    comptime state = _dispatch_field[Owner, Model, model]
    comptime slot = _dispatch_field[Owner, Recorder, history]
    if slot(owner)._dispatch_guard.active:
        raise Error("Cannot reenter automatic history dispatch")

    # Reflected fields share the owner's origin. Move the recorder aside only
    # while it needs access to the model, then return it before invoking the
    # handler with access to the whole owner.
    var recorder = Recorder()
    swap(recorder, slot(owner))
    var command = history_command(event)
    if command == HISTORY_UNDO_ACTION or command == HISTORY_REDO_ACTION:
        var restored = (
            recorder.undo(state(owner))
            if command == HISTORY_UNDO_ACTION
            else recorder.redo(state(owner), redo_branch)
        )
        swap(recorder, slot(owner))
        return restored

    var finalized = recorder.before_event(state(owner), event)
    recorder.label_event(label)
    recorder._dispatch_guard.active = True
    swap(recorder, slot(owner))
    var dispatched: Bool
    try:
        dispatched = handler(owner, event)
    except error:
        swap(recorder, slot(owner))
        recorder._dispatch_guard.active = False
        try:
            recorder.abort_event(state(owner))
        finally:
            swap(recorder, slot(owner))
        raise error
    swap(recorder, slot(owner))
    recorder._dispatch_guard.active = False
    var recorded = recorder.after_event(state(owner))
    swap(recorder, slot(owner))
    return dispatched or finalized or recorded
