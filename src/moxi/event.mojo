"""Backend-neutral pointer, keyboard, text, and resize events."""

from .accessibility import ACTION_PRESS
from .geometry import Point, Size


comptime NONE_KIND = 0
comptime POINTER_DOWN_KIND = 1
comptime KEY_DOWN_KIND = 2
comptime TEXT_INPUT_KIND = 3
comptime WINDOW_RESIZED_KIND = 4
comptime POINTER_UP_KIND = 5
comptime POINTER_MOVE_KIND = 6
comptime CLICK_KIND = 7
comptime COMPOSITION_UPDATE_KIND = 8
comptime COMPOSITION_END_KIND = 9
comptime FRAME_TICK_KIND = 10
comptime SCROLL_KIND = 11
comptime DRAG_BEGIN_KIND = 12
comptime DRAG_UPDATE_KIND = 13
comptime DROP_KIND = 14
comptime TASK_RESULT_KIND = 15
comptime TOUCH_BEGIN_KIND = 16
comptime TOUCH_UPDATE_KIND = 17
comptime TOUCH_END_KIND = 18
comptime POINTER_CANCEL_KIND = 19
comptime ACTION_KIND = 20
comptime FOCUS_KIND = 21
comptime NO_ACTION = -1

comptime MOD_SHIFT = 1
comptime MOD_COMMAND = 2
comptime MOD_CONTROL = 4
comptime MOD_OPTION = 8

comptime KEY_TAB = 9
comptime KEY_ENTER = 13
comptime KEY_ESCAPE = 27
comptime KEY_SPACE = 32
comptime KEY_BACKSPACE = 8
comptime KEY_DELETE = 127
comptime KEY_LEFT = 1000
comptime KEY_RIGHT = 1001
comptime KEY_UP = 1002
comptime KEY_DOWN = 1003
comptime KEY_HOME = 1004
comptime KEY_END = 1005
comptime KEY_F2 = 1006
comptime KEY_PAGE_UP = 1007
comptime KEY_PAGE_DOWN = 1008
comptime KEY_F6 = 1009
comptime KEY_A = 97
comptime KEY_C = 99
comptime KEY_V = 118
comptime KEY_X = 120
comptime KEY_Y = 121
comptime KEY_Z = 122


struct ClickEvent(ImplicitlyCopyable):
    """A primary-pointer click in window content coordinates."""

    var position: Point
    var modifiers: Int

    def __init__(out self, position: Point, modifiers: Int = 0):
        self.position = position
        self.modifiers = modifiers


struct PointerEvent(ImplicitlyCopyable):
    """A pointer lifecycle event in window content coordinates."""

    var kind: Int
    var position: Point
    var pointer_id: Int
    var buttons: Int
    var modifiers: Int

    def __init__(out self, kind: Int, position: Point):
        self.kind = kind
        self.position = position
        self.pointer_id = 0
        self.buttons = 0
        self.modifiers = 0

    def __init__(
        out self,
        kind: Int,
        position: Point,
        pointer_id: Int,
        buttons: Int,
    ):
        self.kind = kind
        self.position = position
        self.pointer_id = pointer_id
        self.buttons = buttons
        self.modifiers = 0

    def set_modifiers(mut self, modifiers: Int):
        self.modifiers = modifiers


struct TouchEvent(ImplicitlyCopyable):
    """A normalized touch lifecycle event for mobile and browser hosts."""

    var kind: Int
    var pointer_id: Int
    var position: Point

    def __init__(out self, kind: Int, pointer_id: Int, position: Point):
        self.kind = kind
        self.pointer_id = pointer_id
        self.position = position


struct KeyEvent(ImplicitlyCopyable):
    """A logical key press, independent of native key codes."""

    var key: Int
    var modifiers: Int
    var key_repeat: Bool

    def __init__(out self, key: Int, modifiers: Int = 0, key_repeat: Bool = False):
        self.key = key
        self.modifiers = modifiers
        self.key_repeat = key_repeat


struct TextInputEvent(ImplicitlyCopyable):
    """Committed text input plus an optional native replacement range."""

    var text: String
    var replacement_start: Int
    var replacement_end: Int

    def __init__(
        out self,
        text: String,
        replacement_start: Int = -1,
        replacement_end: Int = -1,
    ):
        self.text = text
        self.replacement_start = replacement_start
        self.replacement_end = replacement_end


struct CompositionEvent(ImplicitlyCopyable):
    """Transient marked text from an input method, or an end marker."""

    var text: String
    var selection_start: Int
    var selection_end: Int
    var ended: Bool

    def __init__(out self):
        self.text = ""
        self.selection_start = 0
        self.selection_end = 0
        self.ended = True

    def __init__(
        out self,
        text: String,
        selection_start: Int = 0,
        selection_end: Int = 0,
    ):
        self.text = text
        self.selection_start = selection_start
        self.selection_end = selection_end
        self.ended = False


struct ResizeEvent(ImplicitlyCopyable):
    """A window content-size change."""

    var size: Size

    def __init__(out self, size: Size):
        self.size = size


struct FrameEvent(ImplicitlyCopyable):
    """A deterministic application frame tick in seconds."""

    var delta_seconds: Float32

    def __init__(out self, delta_seconds: Float32):
        self.delta_seconds = delta_seconds if delta_seconds > 0.0 else 0.0


struct ScrollEvent(ImplicitlyCopyable):
    """A pointer-wheel or trackpad scroll delta in content coordinates."""

    var position: Point
    var delta: Point

    def __init__(out self, delta: Point):
        self.position = Point(0.0, 0.0)
        self.delta = delta

    def __init__(out self, position: Point, delta: Point):
        self.position = position
        self.delta = delta


struct TaskEvent(ImplicitlyCopyable):
    """A task result delivered to a component by the app scheduler."""

    var task_id: Int
    var status: Int
    var payload: String
    var request_key: Int
    var request_generation: Int
    var request_scope_id: Int

    def __init__(
        out self,
        task_id: Int,
        status: Int,
        payload: String = "",
        request_key: Int = -1,
        request_generation: Int = -1,
        request_scope_id: Int = -1,
    ):
        self.task_id = task_id
        self.status = status
        self.payload = payload
        self.request_key = request_key
        self.request_generation = request_generation
        self.request_scope_id = request_scope_id


struct DragEvent(ImplicitlyCopyable):
    """A capture-aware drag or drop payload in content coordinates."""

    var kind: Int
    var position: Point
    var delta: Point
    var payload: String

    def __init__(
        out self,
        kind: Int,
        position: Point,
        delta: Point = Point(0.0, 0.0),
        payload: String = "",
    ):
        self.kind = kind
        self.position = position
        self.delta = delta
        self.payload = payload


struct FocusEvent(ImplicitlyCopyable):
    """Request keyboard focus (or blur) for a concrete, still-live view."""

    var target: Int
    var focused: Bool

    def __init__(out self, target: Int, focused: Bool = True):
        self.target = target
        self.focused = focused


struct ActionEvent(ImplicitlyCopyable):
    """An explicit application action with a stable id and payload."""

    var id: Int
    var payload: String

    def __init__(out self, id: Int, payload: String = ""):
        self.id = id
        self.payload = payload


struct SemanticActionEvent(ImplicitlyCopyable):
    """An accessibility action addressed to a concrete view id."""

    var target: Int
    var action: Int
    var payload: String

    def __init__(
        out self,
        target: Int,
        action: Int,
        payload: String = "",
    ):
        self.target = target
        self.action = action
        self.payload = payload


struct Event(ImplicitlyCopyable):
    """A routed event delivered to a component by `App`."""

    var kind: Int
    var target: Int
    var action_id: Int
    var position: Point
    var key: Int
    var modifiers: Int
    var key_repeat: Bool
    var click_count: Int
    var text: String
    var selection_start: Int
    var selection_end: Int
    var replacement_start: Int
    var replacement_end: Int
    var size: Size
    var delta_seconds: Float32
    var scroll_delta: Point
    var task_id: Int
    var task_status: Int
    var request_key: Int
    var request_generation: Int
    var request_scope_id: Int
    var pointer_id: Int
    var buttons: Int
    var drag_delta: Point
    var focused: Bool

    def __init__(out self):
        self.focused = False
        self.kind = NONE_KIND
        self.target = -1
        self.action_id = NO_ACTION
        self.position = Point(0.0, 0.0)
        self.key = 0
        self.modifiers = 0
        self.key_repeat = False
        self.click_count = 1
        self.text = ""
        self.selection_start = 0
        self.selection_end = 0
        self.replacement_start = -1
        self.replacement_end = -1
        self.size = Size(0.0, 0.0)
        self.delta_seconds = 0.0
        self.scroll_delta = Point(0.0, 0.0)
        self.task_id = -1
        self.task_status = -1
        self.request_key = -1
        self.request_generation = -1
        self.request_scope_id = -1
        self.pointer_id = 0
        self.buttons = 0
        self.drag_delta = Point(0.0, 0.0)

    def __init__(out self, event: ClickEvent):
        self = Event()
        self.kind = CLICK_KIND
        self.position = event.position
        self.modifiers = event.modifiers

    def __init__(out self, event: PointerEvent):
        self = Event()
        self.kind = event.kind
        self.position = event.position
        self.pointer_id = event.pointer_id
        self.buttons = event.buttons
        self.modifiers = event.modifiers

    def __init__(out self, event: TouchEvent):
        self = Event()
        self.kind = event.kind
        self.position = event.position
        self.pointer_id = event.pointer_id

    def __init__(out self, event: KeyEvent):
        self = Event()
        self.kind = KEY_DOWN_KIND
        self.key = event.key
        self.modifiers = event.modifiers
        self.key_repeat = event.key_repeat

    def __init__(out self, event: TextInputEvent):
        self = Event()
        self.kind = TEXT_INPUT_KIND
        self.text = event.text
        self.replacement_start = event.replacement_start
        self.replacement_end = event.replacement_end

    def __init__(out self, event: CompositionEvent):
        self = Event()
        if event.ended:
            self.kind = COMPOSITION_END_KIND
        else:
            self.kind = COMPOSITION_UPDATE_KIND
        self.text = event.text
        self.selection_start = event.selection_start
        self.selection_end = event.selection_end

    def __init__(out self, event: ResizeEvent):
        self = Event()
        self.kind = WINDOW_RESIZED_KIND
        self.size = event.size

    def __init__(out self, event: FrameEvent):
        self = Event()
        self.kind = FRAME_TICK_KIND
        self.delta_seconds = event.delta_seconds

    def __init__(out self, event: ScrollEvent):
        self = Event()
        self.kind = SCROLL_KIND
        self.position = event.position
        self.scroll_delta = event.delta

    def __init__(out self, event: TaskEvent):
        self = Event()
        self.kind = TASK_RESULT_KIND
        self.task_id = event.task_id
        self.task_status = event.status
        self.text = event.payload
        self.request_key = event.request_key
        self.request_generation = event.request_generation
        self.request_scope_id = event.request_scope_id

    def __init__(out self, event: DragEvent):
        self = Event()
        self.kind = event.kind
        self.position = event.position
        self.drag_delta = event.delta
        self.text = event.payload

    def __init__(out self, event: FocusEvent):
        self = Event()
        self.kind = FOCUS_KIND
        self.target = event.target
        self.focused = event.focused

    def __init__(out self, event: ActionEvent):
        self = Event()
        self.kind = ACTION_KIND
        self.action_id = event.id
        self.text = event.payload

    def __init__(out self, event: SemanticActionEvent):
        self = Event()
        self.kind = ACTION_KIND
        self.target = event.target
        self.action_id = event.action
        self.text = event.payload

    def set_target(mut self, target: Int):
        self.target = target

    def is_activation(self) -> Bool:
        """Recognize a click, Enter/Space key press, or accessibility press.

        Targets and modifiers do not affect this classification; components
        still choose which routed controls may handle an activation.
        """
        return (
            self.kind == CLICK_KIND
            or (
                self.kind == KEY_DOWN_KIND
                and (self.key == KEY_ENTER or self.key == KEY_SPACE)
            )
            or (self.kind == ACTION_KIND and self.action_id == ACTION_PRESS)
        )

    def set_action(mut self, action_id: Int):
        """Attach a stable semantic action to a routed target."""
        self.action_id = action_id
