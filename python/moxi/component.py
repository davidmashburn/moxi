"""Python components hosted by Moxi's native App runtime."""

from dataclasses import dataclass
from enum import IntEnum
from typing import List, NamedTuple, Tuple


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
        self._nodes.append(node)
        self._kinds[node.id] = node.kind
        return node.id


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
