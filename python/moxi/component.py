"""Python components hosted by Moxi's native App runtime."""

from dataclasses import dataclass, replace
from enum import IntEnum
from functools import wraps
from types import MethodType, SimpleNamespace
from typing import List, NamedTuple, Optional, Tuple
from ._native_graphics import PlotSnapshot
from .history import History, _AutomaticHistory, _Gesture, _automatic_history, _declares_undo


class Rect(NamedTuple):
    x: float
    y: float
    width: float
    height: float


class Point(NamedTuple):
    x: float
    y: float


class Size(NamedTuple):
    width: float
    height: float


class EventKind(IntEnum):
    NONE = 0
    POINTER_DOWN = 1
    KEY_DOWN = 2
    TEXT_INPUT = 3
    WINDOW_RESIZED = 4
    POINTER_UP = 5
    POINTER_MOVE = 6
    CLICK = 7
    COMPOSITION_UPDATE = 8
    COMPOSITION_END = 9
    FRAME_TICK = 10
    SCROLL = 11
    DRAG_BEGIN = 12
    DRAG_UPDATE = 13
    DROP = 14
    TASK_RESULT = 15
    TOUCH_BEGIN = 16
    TOUCH_UPDATE = 17
    TOUCH_END = 18
    POINTER_CANCEL = 19
    ACTION = 20
    FOCUS = 21


@dataclass(frozen=True)
class Event:
    kind: EventKind
    target: int
    action_id: int
    position: Point
    key: int
    modifiers: int
    key_repeat: bool
    text: str
    selection_start: int
    selection_end: int
    replacement_start: int
    replacement_end: int
    size: Size
    delta_seconds: float
    scroll_delta: Point
    task_id: int
    task_status: int
    request_key: int
    request_generation: int
    request_scope_id: int
    pointer_id: int
    buttons: int
    drag_delta: Point
    focused: bool
    is_activation: bool


class NodeKind(IntEnum):
    LABEL = 1
    BUTTON = 2
    COLUMN = 3
    ROW = 4
    TEXT_INPUT = 5
    CHECKBOX = 6
    SLIDER = 7
    PROGRESS = 8
    CANVAS = 9
    PLOT = 10


class _HistoryAction(IntEnum):
    UNDO = 1
    REDO = 2


@dataclass(frozen=True)
class Node:
    id: int
    kind: NodeKind
    text: str = ""
    height: float = 32
    parent: int = -1
    width: float = 0
    padding: float = 0
    spacing: float = 0
    value: float = 0
    accessibility_label: str = ""
    scene: object = None
    plot: object = None
    data: object = None
    enabled: bool = True
    _history_action: Optional[_HistoryAction] = None


def UndoButton(node_id: int, history: History, *, parent: int = -1,
               label: str = "Undo", height: float = 32, width: float = 0) -> Node:
    """Build a button wired to the component's automatic undo command."""
    return Node(node_id, NodeKind.BUTTON, label, height, parent=parent, width=width,
                enabled=history.can_undo, _history_action=_HistoryAction.UNDO)


def RedoButton(node_id: int, history: History, *, parent: int = -1,
               label: str = "Redo", height: float = 32, width: float = 0) -> Node:
    """Build a button wired to the component's automatic redo command."""
    return Node(node_id, NodeKind.BUTTON, label, height, parent=parent, width=width,
                enabled=history.can_redo, _history_action=_HistoryAction.REDO)


class ColumnView:
    """Declare nodes in parent-before-child order with stable, unique IDs."""

    def __init__(self, bounds: Rect, padding: float = 12, spacing: float = 8):
        self.bounds = bounds
        self.padding = padding
        self.spacing = spacing
        self._nodes: List[Node] = []
        self._kinds = {}

    @property
    def nodes(self) -> Tuple[Node, ...]:
        return tuple(self._nodes)

    def add(self, node: Node) -> int:
        if node.id < 0 or node.id in self._kinds:
            raise ValueError(f"Expected a unique nonnegative node id, got {node.id}")
        if node.parent != -1 and self._kinds.get(node.parent) not in (
            NodeKind.COLUMN, NodeKind.ROW
        ):
            raise ValueError(f"Unknown container {node.parent}")
        if not isinstance(node.kind, NodeKind):
            raise ValueError(f"Unknown node kind {node.kind!r}")
        if node.kind is NodeKind.CANVAS:
            from .drawing import Scene
            if not isinstance(node.scene, Scene):
                raise TypeError("canvas nodes require a moxi.drawing.Scene")
        if node.kind is NodeKind.PLOT:
            from .spec import PlotSpec
            if not isinstance(node.plot, (PlotSpec, PlotSnapshot)) or (
                not isinstance(node.plot, PlotSnapshot) and node.data is None
            ):
                raise TypeError("plot nodes require a PlotSpec and data")
        self._nodes.append(node)
        self._kinds[node.id] = node.kind
        return node.id

    def add_canvas(self, node_id: int, scene, height: float = 200, *,
                   parent: int = -1, width: float = 0, label: str = "Drawing") -> int:
        return self.add(Node(node_id, NodeKind.CANVAS, label, height,
                             parent=parent, width=width, scene=scene,
                             accessibility_label=label))

    def add_plot(self, node_id: int, spec, data=None, height: float = 240, *,
                 parent: int = -1, width: float = 0, label: str = "") -> int:
        return self.add(Node(node_id, NodeKind.PLOT, label or spec.title, height,
                             parent=parent, width=width, plot=spec, data=data,
                             accessibility_label=label or spec.title or "Plot"))


class Layout:
    """Snapshot of native node bounds at dispatch time."""

    def __init__(self, bounds):
        self._bounds = dict(bounds)

    def bounds_for(self, node_id: int) -> Rect:
        return self._bounds.get(node_id, Rect(0, 0, 0, 0))


class LocalDispatch(IntEnum):
    UNHANDLED = 0
    HANDLED = 1
    RECOMPOSE = 2


class Requests:
    """Request changes to apply after this reconciliation callback succeeds."""

    def __init__(self):
        self._changes = []

    def request(self, key: int, label: str, delay_seconds: float, payload: str = ""):
        self._changes.append((True, key, label, delay_seconds, payload))

    def cancel(self, key: int):
        self._changes.append((False, key, "", 0.0, ""))


class Component:
    """Override build and whichever lifecycle hooks the component uses."""

    def __init_subclass__(cls, **kwargs):
        super().__init_subclass__(**kwargs)
        if not _declares_undo(cls):
            return
        for name in ("build", "localized_view"):
            _wrap_history_hook(cls, name, _history_view)
        for name in ("update", "update_retained", "localized_dispatch"):
            if name == "update" or getattr(cls, name) is not getattr(Component, name):
                _wrap_history_hook(cls, name, _history_event)
        for name, label in (("clipboard_cut", "Cut"), ("clipboard_paste", "Paste")):
            if getattr(cls, name) is not getattr(Component, name):
                _wrap_history_hook(cls, name, _history_clipboard, label)

    def build(self, bounds: Rect) -> ColumnView:
        raise NotImplementedError

    def update(self, event: Event, view: Layout) -> bool:
        return False

    def update_retained(self, event: Event, view: Layout) -> bool:
        return False

    def supports_localized_execution(self) -> bool:
        return False

    def localized_view(self, bounds: Rect) -> ColumnView:
        return self.build(bounds)

    def localized_dispatch(self, event: Event, view: Layout) -> LocalDispatch:
        return LocalDispatch.UNHANDLED

    def localized_last_child_nodes(self) -> int:
        return 0

    def localized_last_child_commands(self) -> int:
        return 0

    def reconcile_requests(self, requests: Requests):
        pass

    def scroll_reset_target(self, event: Event) -> int:
        return -1

    def intercepts_pointer(self, event: Event) -> bool:
        return False

    def clipboard_copy(self, target: int, view: Layout) -> str:
        return ""

    def clipboard_cut(self, target: int, view: Layout) -> str:
        return ""

    def clipboard_paste(self, target: int, text: str, view: Layout) -> bool:
        return False

# Capture the original functions so overriding a hook on an instance or class
# remains observable even after a native window opens.
_DEFAULT_EVENT_HOOKS = {
    hook.__name__: hook
    for hook in (Component.update, Component.update_retained,
                 Component.intercepts_pointer, Component.scroll_reset_target)
}
_HISTORY_LABEL_KINDS = (NodeKind.BUTTON, NodeKind.CHECKBOX, NodeKind.SLIDER)


def _is_default_event_hook(method, name):
    return type(method) is MethodType and method.__func__ is _DEFAULT_EVENT_HOOKS[name]


def _wrap_history_hook(cls, name, track, *options):
    hook = getattr(cls, name)
    if getattr(hook, "_tracks_history", False):
        return

    @wraps(hook)
    def tracked(component, *args, **kwargs):
        history = _automatic_history(component)
        if history is None or history._dispatching:
            return hook(component, *args, **kwargs)
        history._dispatching = True
        try:
            return track(history, name, lambda: hook(component, *args, **kwargs),
                         *options, *args, **kwargs)
        finally:
            history._dispatching = False

    tracked._tracks_history = True
    setattr(cls, name, tracked)


def _history_view(history, name, build, *args, **kwargs):
    view = build()
    history._nodes = {node.id: node for node in view.nodes if node.kind in _HISTORY_LABEL_KINDS}
    return view


_MOD_SHIFT, _MOD_COMMAND, _MOD_CONTROL = 1, 2, 4
_KEY_Z, _KEY_Y = ord("z"), ord("y")
_START_GESTURE = (EventKind.POINTER_DOWN, EventKind.TOUCH_BEGIN)
_CONTINUE_GESTURE = (EventKind.POINTER_MOVE, EventKind.DRAG_BEGIN, EventKind.DRAG_UPDATE,
                     EventKind.TOUCH_UPDATE)
_END_GESTURE = (EventKind.POINTER_UP, EventKind.CLICK, EventKind.DROP, EventKind.TOUCH_END)
_CANCEL_GESTURE = (EventKind.POINTER_CANCEL, EventKind.WINDOW_RESIZED)
_DISCRETE_EDITS = {
    EventKind.ACTION: "Action",
    EventKind.KEY_DOWN: "Key input",
    EventKind.SCROLL: "Scroll",
    EventKind.TEXT_INPUT: "Text input",
}


def _history_shortcut(event):
    if event.kind != EventKind.KEY_DOWN:
        return None
    key = event.key
    modifiers = event.modifiers
    if key == _KEY_Z:
        if modifiers in (_MOD_COMMAND, _MOD_CONTROL):
            return _HistoryAction.UNDO
        if modifiers in (_MOD_COMMAND | _MOD_SHIFT, _MOD_CONTROL | _MOD_SHIFT):
            return _HistoryAction.REDO
    if key == _KEY_Y and modifiers == _MOD_CONTROL:
        return _HistoryAction.REDO
    return None


def _history_event(history: _AutomaticHistory, name, update, event, view):
    if name != "localized_dispatch":
        return _dispatch_history_event(history, name, update, event, view)
    before = (history.can_undo, history.can_redo)
    result = _dispatch_history_event(history, name, update, event, view)
    if result == LocalDispatch.HANDLED and before != (history.can_undo, history.can_redo):
        return LocalDispatch.RECOMPOSE
    return result


def _dispatch_history_event(history, name, update, event, view):
    kind = event.kind
    node = history._nodes.get(event.target)
    action = _history_shortcut(event)
    if action is None and node is not None and event.is_activation:
        action = node._history_action
    if action is not None:
        if name == "update_retained":
            return False  # Let the full update lane rebuild after navigation.
        finished = _cancel_history_capture(history, event, view)
        changed = history.undo() if action is _HistoryAction.UNDO else history.redo()
        result = LocalDispatch.UNHANDLED if name == "localized_dispatch" else False
        return _history_result(name, result, changed or finished)

    if history._edit is not None:
        return update()

    if kind in _CANCEL_GESTURE:
        finished = history._finish_gesture()
        result = update()
        # The primary hook still owns cancellation if a fallback lane declines it.
        return _history_result(name, result, finished and (result or name == "update"))

    gesture = history._gesture
    pointer = getattr(event, "pointer_id", 0)
    starts = kind in _START_GESTURE
    continues = kind in _CONTINUE_GESTURE
    ends = kind in _END_GESTURE
    if kind not in _DISCRETE_EDITS and not (starts or ends or continues):
        result = update()
        if gesture is not None and history._read(history._component()) != gesture.after:
            history._finish_gesture()
        return result
    if kind == EventKind.POINTER_MOVE and gesture is None:
        return update()

    before = history._snapshot()
    finished = False
    if gesture is not None and (
        starts or kind in _DISCRETE_EDITS or before != gesture.after
        or (kind != EventKind.CLICK and gesture.pointer != pointer)
    ):
        finished = history._finish_gesture()
        gesture = None

    result, after = history._call(update, before)
    if after is None:
        return _history_result(name, result, finished and (result or name == "update"))
    changed = after is not before
    if not changed and not result and name != "update":
        return result

    if starts or continues:
        if gesture is None and (starts or changed):
            label = "Drag" if continues else "Pointer edit"
            history._gesture = _Gesture(pointer, event.target, name, label, before, after, changed)
        elif gesture is not None and changed:
            gesture.label = "Drag"
            gesture.after = after
            gesture.changed = True
    elif gesture is not None and ends:
        if changed:
            if not gesture.changed:
                gesture.label = _history_label(node, kind)
            gesture.after = after
            gesture.changed = True
        finished = history._finish_gesture() or finished
    elif changed:
        history._record(_history_label(node, kind), before, after)

    return _history_result(name, result, changed or finished)


def _cancel_history_capture(history, event, view):
    gesture = history._gesture
    if gesture is None:
        return False
    # The native host can cancel its own pointer capture before requesting
    # history navigation. Direct invocations still need to notify the handler.
    changes = dict(kind=EventKind.POINTER_CANCEL, target=gesture.target,
                   pointer_id=gesture.pointer, buttons=0, is_activation=False)
    if isinstance(event, Event):
        cancel = replace(event, **changes)
    else:
        cancel = SimpleNamespace(**(vars(event) | changes))
    component = history._component()
    handled = getattr(component, gesture.hook)(cancel, view)
    if not handled and gesture.hook != "update":
        handled = component.update(cancel, view)
    return history._finish_gesture() or bool(handled)


def _history_label(node, kind):
    if node is not None and node.text:
        return node.text
    return _DISCRETE_EDITS.get(kind, "Click" if kind == EventKind.CLICK else "Pointer edit")


def _history_result(name, result, changed):
    if not changed:
        return result
    if name == "localized_dispatch":
        return result or LocalDispatch.RECOMPOSE
    return True


def _history_clipboard(history, name, update, label, *args, **kwargs):
    if history._edit is not None:
        return update()
    history._finish_gesture()
    before = history._snapshot()
    result, after = history._call(update, before)
    if after is not None and after is not before:
        history._record(label, before, after)
    return result
