"""Exercise automatic history through App and custom dispatch entry points."""

from std.collections import List

from moxi import (
    ACTION_KIND,
    ACTION_PRESS,
    App,
    ActionEvent,
    ActionMessage,
    AutomaticHistory,
    CLICK_KIND,
    ColumnView,
    Component,
    DRAG_UPDATE_KIND,
    Event,
    FRAME_TICK_KIND,
    KEY_DOWN_KIND,
    TASK_RESULT_KIND,
    FocusEvent,
    FrameEvent,
    HISTORY_REDO_ACTION,
    HISTORY_UNDO_ACTION,
    HistoryMode,
    HistoryOptions,
    KEY_ENTER,
    KEY_Y,
    KEY_Z,
    KeyEvent,
    MOD_COMMAND,
    MOD_CONTROL,
    MOD_OPTION,
    MOD_SHIFT,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    Point,
    PointerEvent,
    Rect,
    ScrollEvent,
    SemanticActionEvent,
    TaskEvent,
    TextInputEvent,
    TEXT_INPUT_KIND,
    dispatch_with_history,
)

comptime EDIT = 1
comptime UNDO = 2
comptime REDO = 3
comptime INCREMENT = 100
comptime NO_OP = 101
comptime REENTER = 102
comptime REENTER_UNDO = 103
comptime REENTER_UNCAUGHT = 104
comptime COPY_DURING_DISPATCH = 105
comptime REPLACE_MODEL = "Replace model"


struct Document[Mode: HistoryMode = HistoryMode.TREE, Limit: Int = 0](
    Component
):
    comptime history_options = HistoryOptions[Int, Self.Mode, Self.Limit]

    var model: Int
    var background_events: Int
    var user_events: Int

    def __init__(out self):
        self.model = 10
        self.background_events = 0
        self.user_events = 0

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 4.0, 4.0)
        view.add_button(EDIT, String(self.model), 30)
        view.set_action(EDIT, INCREMENT)
        view.add_undo_button(UNDO)
        view.add_redo_button(REDO)
        view.layout()
        return view^

    def history_label(self, event: Event) -> String:
        if event.kind == TEXT_INPUT_KIND:
            return "Type text"
        if event.action_id == INCREMENT:
            return "Increment"
        if event.kind == CLICK_KIND:
            return "Click"
        return "Document edit"

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.kind == FRAME_TICK_KIND or event.kind == TASK_RESULT_KIND:
            self.background_events += 1
            if event.text == REPLACE_MODEL:
                self.model = 50
            return False
        if event.kind == DRAG_UPDATE_KIND:
            self.model += 1
            return True
        if (
            event.kind == TEXT_INPUT_KIND
            or event.action_id == INCREMENT
            and (event.kind == ACTION_KIND or event.kind == CLICK_KIND)
        ):
            self.model += 1
            return True
        if event.kind == KEY_DOWN_KIND:
            self.user_events += 1
        return False


def check(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def point_for(view: ColumnView, id: Int) -> Point:
    var bounds = view.bounds_for(id)
    return Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)


def check_commands_and_branches() raises:
    var app = App(Document(), Rect(0, 0, 240, 160))
    var edit = point_for(app.view, EDIT)
    var undo = point_for(app.view, UNDO)
    var redo = point_for(app.view, REDO)
    check(
        not app.can_undo() and not app.can_redo(),
        "not app.can_undo() and not app.can_redo()",
    )
    check(
        app.hit_test(undo) == -1 and app.hit_test(redo) == -1,
        "app.hit_test(undo) == -1 and app.hit_test(redo) == -1",
    )

    _ = app.dispatch(Event(FrameEvent(1)))
    _ = app.dispatch(Event(TaskEvent(1, 1)))
    _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, edit)))
    check(
        app.component.background_events == 2 and not app.can_undo(),
        "app.component.background_events == 2 and not app.can_undo()",
    )
    check(
        app.dispatch(Event(PointerEvent(CLICK_KIND, edit))),
        "app.dispatch(Event(PointerEvent(CLICK_KIND, edit)))",
    )
    check(
        app.component.model == 11
        and app.can_undo()
        and app.hit_test(undo) == UNDO,
        (
            "app.component.model == 11 and app.can_undo() and"
            " app.hit_test(undo) == UNDO"
        ),
    )

    check(
        app.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND))),
        "Command-Z undoes the click",
    )
    check(
        app.component.model == 10
        and app.can_redo()
        and app.hit_test(redo) == REDO,
        (
            "app.component.model == 10 and app.can_redo() and"
            " app.hit_test(redo) == REDO"
        ),
    )
    check(
        not app.dispatch(Event(ActionEvent(NO_OP))),
        "A no-op action reports no change",
    )
    check(
        app.can_redo() and app.redo_branches()[0] == "Increment",
        "The no-op preserves the labeled redo branch",
    )
    _ = app.dispatch(Event(KeyEvent(KEY_Z, MOD_COMMAND | MOD_OPTION)))
    check(
        app.component.user_events == 1 and app.component.model == 10,
        "An extra modifier lets the original key event reach the component",
    )

    check(
        app.dispatch(Event(KeyEvent(KEY_Y, MOD_CONTROL))),
        "Control-Y redoes the click",
    )
    check(
        app.component.model == 11 and not app.can_redo(),
        "app.component.model == 11 and not app.can_redo()",
    )
    check(
        app.dispatch(Event(PointerEvent(CLICK_KIND, undo))),
        "Clicking the Undo button restores the baseline",
    )
    check(
        app.component.model == 10 and app.can_redo(),
        "app.component.model == 10 and app.can_redo()",
    )
    check(
        app.dispatch(Event(SemanticActionEvent(REDO, ACTION_PRESS))),
        "An accessibility press activates the Redo button",
    )
    check(app.component.model == 11, "app.component.model == 11")
    check(
        app.dispatch_action(ActionMessage(HISTORY_UNDO_ACTION)),
        "A typed action can invoke Undo",
    )
    check(app.component.model == 10, "app.component.model == 10")
    check(
        app.dispatch(Event(KeyEvent(KEY_Z, MOD_CONTROL | MOD_SHIFT))),
        "Control-Shift-Z redoes the click",
    )
    check(app.component.model == 11, "app.component.model == 11")
    check(
        app.dispatch(Event(KeyEvent(KEY_Z, MOD_CONTROL))),
        "Control-Z undoes the click",
    )
    check(app.component.model == 10, "app.component.model == 10")

    check(
        app.dispatch(Event(TextInputEvent("x"))),
        "Typing records a separate edit",
    )
    check(
        app.dispatch(Event(ActionEvent(HISTORY_UNDO_ACTION))),
        "An explicit event can invoke Undo",
    )
    var branches = app.redo_branches()
    check(
        len(branches) == 2
        and branches[0] == "Increment"
        and branches[1] == "Type text",
        (
            'len(branches) == 2 and branches[0] == "Increment" and branches[1]'
            ' == "Type text"'
        ),
    )
    check(
        app.redo(0) and app.component.model == 11,
        "The first branch remains selectable",
    )
    check(app.undo(), "Undo returns to the branch point")
    check(
        app.dispatch(Event(ActionEvent(HISTORY_REDO_ACTION))),
        "An explicit event can invoke Redo",
    )
    check(
        app.component.model == 11, "Explicit redo restores the preferred branch"
    )
    check(app.undo(), "Prepare keyboard activation of the redo control")
    _ = app.dispatch(Event(FocusEvent(REDO)))
    _ = app.dispatch(Event(ActionEvent(ACTION_PRESS)))
    check(
        app.component.model == 10,
        (
            "An application action sharing the press id leaves the focused"
            " control alone"
        ),
    )
    check(
        app.dispatch(Event(KeyEvent(KEY_ENTER))),
        "Enter activates the focused redo control",
    )
    check(
        app.component.model == 11,
        "Keyboard control activation restores the model",
    )


def check_gestures_and_explicit_edits() raises:
    var app = App(Document(), Rect(0, 0, 240, 160))
    var point = Point(10, 150)
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, point)))
    _ = app.dispatch(Event(FrameEvent(0.1)))
    _ = app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    check(
        app.component.model == 12 and app.undo(),
        "Both drag updates apply before undo",
    )
    check(
        app.component.model == 10 and not app.can_undo(),
        "The entire drag takes one undo step",
    )
    check(
        app.redo() and app.component.model == 12,
        "Redo restores both drag updates",
    )

    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(POINTER_CANCEL_KIND, point)))
    check(
        app.undo() and app.component.model == 12,
        "A canceled capture retains earlier movement as one step",
    )

    app.begin_history_edit("Custom edit")
    _ = app.dispatch(Event(ActionEvent(INCREMENT)))
    _ = app.dispatch_action(ActionMessage(INCREMENT))
    check(
        app.commit_history_edit() and app.component.model == 14,
        "The explicit transaction commits both actions",
    )
    check(
        app.undo() and app.component.model == 12,
        "A canceled capture retains earlier movement as one step",
    )
    check(
        app.redo_branches()[1] == "Custom edit",
        "The explicit transaction keeps its label",
    )

    app.begin_history_edit("Cancel")
    app.component.model = 99
    app.cancel_history_edit()
    check(
        app.component.model == 12 and app.can_redo(),
        "Cancel rolls back the model and preserves redo",
    )


def check_interrupted_drag(interruption: Event, edits: Bool) raises:
    var app = App(Document(), Rect(0, 0, 240, 160))
    var point = Point(10, 150)
    var drag = Event(PointerEvent(DRAG_UPDATE_KIND, point))
    _ = app.dispatch(Event(ActionEvent(INCREMENT)))
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(drag)
    _ = app.dispatch(interruption)
    _ = app.dispatch(drag)
    _ = app.dispatch(drag)
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    if edits:
        check(app.component.model == 15, "Both drag segments and text apply")
        check(app.undo() and app.component.model == 13, "Undo resumed motion")
        check(app.undo() and app.component.model == 12, "Undo just the text")
        check(app.redo_branches()[0] == "Type text", "Keep the text label")
    else:
        check(app.component.model == 14, "Ignored input leaves motion intact")
    check(app.undo() and app.component.model == 11, "Undo to the prior edit")
    check(app.undo() and app.component.model == 10, "Keep earlier history")
    check(app.redo() and app.redo(), "Replay the prior edit and drag")
    if edits:
        check(app.redo() and app.redo(), "Replay text and resumed motion")
        check(app.component.model == 15, "Restore the full interrupted drag")
    else:
        check(app.component.model == 14, "One redo restores all motion")


def check_no_op_preview() raises:
    var app = App(Document(), Rect(0, 0, 240, 160))
    _ = app.dispatch(Event(TextInputEvent("x")))
    check(app.undo(), "Prepare a labeled redo choice")

    var builds = app.execution_work_counters().root_fallbacks
    app.begin_history_edit("Empty")
    check(
        not app.commit_history_edit()
        and app.execution_work_counters().root_fallbacks == builds,
        "An empty edit needs no rebuild",
    )

    app.begin_history_edit("Preview")
    _ = app.dispatch_action(ActionMessage(INCREMENT))
    check(app.view.child(0).text == "11", "Show the intermediate value")
    app.component.model = 10
    check(not app.commit_history_edit(), "Returning to the start records no edit")
    check(
        app.component.model == 10 and app.view.child(0).text == "10",
        "The view must no longer show the intermediate value",
    )
    check(
        not app.can_undo()
        and app.redo_branches() == List[String](["Type text"])
        and app.redo()
        and app.component.model == 11,
        "The preview leaves the original redo choice intact",
    )


def check_background_rebase() raises:
    var app = App(Document(), Rect(0, 0, 240, 160))
    var point = Point(10, 150)
    _ = app.dispatch(Event(ActionEvent(INCREMENT)))
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, point)))
    _ = app.dispatch(Event(TaskEvent(1, 1, REPLACE_MODEL)))
    check(
        app.component.model == 50 and not app.can_undo(),
        "A background replacement invalidates existing snapshots",
    )
    _ = app.dispatch(Event(PointerEvent(DRAG_UPDATE_KIND, point)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point)))
    check(
        app.undo() and app.component.model == 50,
        "A continued gesture uses the new model baseline",
    )
    check(
        not app.can_undo(),
        "The background model replacement is never a history step",
    )


def check_modes() raises:
    var single = App(Document[HistoryMode.SINGLE](), Rect(0, 0, 240, 160))
    var linear = App(Document[HistoryMode.LINEAR, 2](), Rect(0, 0, 240, 160))
    for _ in range(3):
        _ = single.dispatch(Event(ActionEvent(INCREMENT)))
        _ = linear.dispatch(Event(ActionEvent(INCREMENT)))
    check(
        single.undo() and not single.can_undo(),
        "Single mode keeps one edit",
    )
    check(
        linear.undo() and linear.undo() and not linear.can_undo(),
        "Bounded linear mode keeps two edits",
    )


struct RawEditor:
    var model: Int
    var history: AutomaticHistory[Int]
    var rejected_nested_dispatch: Bool

    def __init__(out self) raises:
        self.model = 0
        self.history = AutomaticHistory[Int]()
        self.rejected_nested_dispatch = False

    def on_event(mut self, event: Event) raises -> Bool:
        self.model += 1
        if event.action_id == NO_OP:
            raise Error("Interrupted edit")
        if event.action_id == REENTER or event.action_id == REENTER_UNDO:
            var nested_action = (
                HISTORY_UNDO_ACTION
                if event.action_id == REENTER_UNDO
                else INCREMENT
            )
            try:
                _ = dispatch_with_history[Self, Int](
                    self, Event(ActionEvent(nested_action)), Self.on_event
                )
            except:
                self.rejected_nested_dispatch = True
            self.model += 1
        elif event.action_id == REENTER_UNCAUGHT:
            _ = dispatch_with_history[Self, Int](
                self, Event(ActionEvent(INCREMENT)), Self.on_event
            )
        elif event.action_id == COPY_DURING_DISPATCH:
            var detached = Self()
            detached.model = self.model
            detached.history = self.history
            _ = dispatch_with_history[Self, Int](
                detached, Event(ActionEvent(INCREMENT)), Self.on_event
            )
            check(
                detached.model == self.model + 1,
                "A copied recorder can dispatch independently",
            )
        return True


def check_raw_rollback() raises:
    var editor = RawEditor()
    _ = dispatch_with_history[RawEditor, Int](
        editor,
        Event(ActionEvent(INCREMENT)),
        RawEditor.on_event,
        label="Increment",
    )
    var undo = Event(KeyEvent(KEY_Z, MOD_CONTROL))
    _ = dispatch_with_history[RawEditor, Int](editor, undo, RawEditor.on_event)
    var aborted = False
    try:
        _ = dispatch_with_history[RawEditor, Int](
            editor, Event(ActionEvent(NO_OP)), RawEditor.on_event
        )
    except:
        aborted = True
    check(
        aborted and editor.model == 0,
        "A failed custom handler restores the captured model",
    )
    check(
        editor.history.can_redo(editor.model),
        "Failed custom dispatch preserves redo",
    )

    var point = Point(10, 10)
    _ = dispatch_with_history[RawEditor, Int](
        editor, Event(PointerEvent(POINTER_DOWN_KIND, point)), RawEditor.on_event
    )
    aborted = False
    try:
        _ = dispatch_with_history[RawEditor, Int](
            editor, Event(ActionEvent(NO_OP)), RawEditor.on_event
        )
    except:
        aborted = True
    check(
        aborted and editor.model == 1 and editor.history.is_gesture_active(),
        "A failed action rolls back only its own change during a drag",
    )
    _ = dispatch_with_history[RawEditor, Int](
        editor, Event(PointerEvent(POINTER_UP_KIND, point)), RawEditor.on_event
    )
    check(editor.model == 2, "The release still reaches the handler")
    check(
        editor.history.undo(editor.model) and editor.model == 0,
        "One undo covers the gesture across a failed action",
    )


def check_raw_reentry() raises:
    for action in [REENTER, REENTER_UNDO]:
        var editor = RawEditor()
        _ = dispatch_with_history[RawEditor, Int](
            editor, Event(ActionEvent(action)), RawEditor.on_event
        )
        check(editor.rejected_nested_dispatch, "Nested dispatch must raise")
        check(editor.model == 2, "The outer handler can catch the error and finish")
        check(editor.history.undo(editor.model), "The outer event records one edit")
        check(editor.model == 0, "Undo restores the complete outer event")
        check(
            editor.history.redo(editor.model), "Redo replays the complete outer event"
        )
        check(editor.model == 2, "Redo restores all outer mutations")

    var editor = RawEditor()
    var rejected = False
    try:
        _ = dispatch_with_history[RawEditor, Int](
            editor, Event(ActionEvent(REENTER_UNCAUGHT)), RawEditor.on_event
        )
    except:
        rejected = True
    check(
        rejected and editor.model == 0, "Uncaught reentry rolls back the outer event"
    )
    check(not editor.history.is_editing(), "Unwind clears the outer edit")
    _ = dispatch_with_history[RawEditor, Int](
        editor, Event(ActionEvent(INCREMENT)), RawEditor.on_event
    )
    check(editor.model == 1, "Dispatch works after unwinding")

    _ = dispatch_with_history[RawEditor, Int](
        editor, Event(ActionEvent(COPY_DURING_DISPATCH)), RawEditor.on_event
    )
    check(editor.model == 2, "Changing a detached recorder did not edit its source")


struct CollectionModel(Equatable, ImplicitlyCopyable):
    var values: List[Int]

    def __init__(out self):
        self.values = List[Int]([7])

    def __init__(out self, *, copy: Self):
        self.values = copy.values.copy()


struct CollectionEditor:
    var recorder: AutomaticHistory[CollectionModel]
    var data: CollectionModel

    def __init__(out self) raises:
        self.recorder = AutomaticHistory[CollectionModel]()
        self.data = CollectionModel()

    def on_event(mut self, event: Event) -> Bool:
        if event.kind != DRAG_UPDATE_KIND:
            return False
        for value in range(1024):
            self.data.values.append(value)
        return True

    def dispatch(mut self, event: Event) raises -> Bool:
        return dispatch_with_history[Self, CollectionModel, "data", "recorder"](
            self, event, Self.on_event
        )


def check_raw_collection_gesture() raises:
    var editor = CollectionEditor()
    var capacity = editor.data.values.capacity()
    var point = Point(10, 10)
    for kind in [POINTER_DOWN_KIND, DRAG_UPDATE_KIND, POINTER_CANCEL_KIND]:
        _ = editor.dispatch(Event(PointerEvent(kind, point)))
    check(
        editor.data.values.capacity() > capacity, "Drag grows the model's backing list"
    )
    check(
        not editor.recorder.is_gesture_active(), "Cancel releases the pointer capture"
    )
    var undo = Event(ActionEvent(HISTORY_UNDO_ACTION))
    var redo = Event(ActionEvent(HISTORY_REDO_ACTION))
    check(
        editor.dispatch(undo),
        "Reallocated gesture can be undone after cancellation",
    )
    check(editor.data.values == List[Int]([7]), "Undo restores the pre-gesture list")
    check(
        editor.dispatch(redo),
        "Reallocated gesture can be redone",
    )
    check(
        len(editor.data.values) == 1025 and editor.data.values[1024] == 1023,
        "Redo restores the grown list",
    )


def main() raises:
    check_commands_and_branches()
    check_gestures_and_explicit_edits()
    check_interrupted_drag(Event(KeyEvent(KEY_Y)), False)
    check_interrupted_drag(Event(ScrollEvent(Point(0, 1))), False)
    check_interrupted_drag(Event(TextInputEvent("x")), True)
    check_no_op_preview()
    check_background_rebase()
    check_modes()
    check_raw_rollback()
    check_raw_collection_gesture()
    check_raw_reentry()
    print(
        "PASS automatic Mojo history, input routing, grouping, commands,"
        " branches and retention"
    )
