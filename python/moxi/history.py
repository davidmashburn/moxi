"""In-memory undo and redo for a component's declared model fields."""

from collections.abc import Callable, Iterator
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass, field, fields, is_dataclass
from enum import Enum
from inspect import getattr_static
from typing import Optional
from weakref import ref


class HistoryMode(Enum):
    SINGLE = "single"
    LINEAR = "linear"
    TREE = "tree"


_Snapshot = tuple[object, ...]
_MISSING = object()


def _validate(schema, mode, limit):
    if not isinstance(schema, type) or not is_dataclass(schema):
        raise TypeError("History schema must be a dataclass type")
    if not isinstance(mode, HistoryMode):
        raise TypeError("mode must be a HistoryMode")
    if limit is not None and (
        mode is not HistoryMode.LINEAR or type(limit) is not int or limit < 1
    ):
        raise ValueError("limit must be a positive integer for linear history")


@dataclass
class _Revision:
    state: _Snapshot
    label: str = ""
    parent: Optional[int] = None
    children: list[int] = field(default_factory=list)
    preferred_child: Optional[int] = None


class History:
    """Record edits to the writable attributes named by a dataclass schema.

    Field values must support deepcopy and value equality. Keep the component
    alive while using its history. The first edit starts from the live state,
    so a session can restore the component after history is constructed.

    An out-of-band change disables navigation until the next edit starts a
    fresh history. A linear limit counts edits. Single mode keeps one edit,
    and tree mode keeps all branches.
    """

    def __init__(
        self, component, schema, *, mode: HistoryMode = HistoryMode.LINEAR,
        limit: Optional[int] = None,
    ) -> None:
        _validate(schema, mode, limit)

        self._component_ref: Callable[[], object]
        try:
            self._component_ref = ref(component)
        except TypeError:
            self._component_ref = lambda: component
        self._names = tuple(item.name for item in fields(schema))
        self._mode = mode
        self._limit = 1 if mode is HistoryMode.SINGLE else limit
        # Integer links keep the revision graph flat and free of reference cycles.
        self._revisions: dict[int, _Revision] = {}
        self._cursor = 0
        self._edit: Optional[tuple[str, _Snapshot]] = None
        self._redo_choice: Optional[int] = None

    def begin(self, label: str) -> None:
        """Capture the live state before starting an edit."""
        if self._edit is not None:
            raise RuntimeError("A history edit is already active")
        live = self._read(self._component())
        current = self._revisions.get(self._cursor)
        if current is not None and live == current.state:
            # The cursor already owns a detached snapshot of these values.
            before = current.state
        else:
            before = deepcopy(live)
            if current is not None:
                self._revisions.clear()
                self._cursor = 0
                self._redo_choice = None
        self._edit = (label, before)

    def commit(self) -> None:
        """Record the completed edit if the model changed."""
        label, before = self._active_edit()
        after = self._read(self._component())
        if after != before:
            self._record(label, before, deepcopy(after))
        self._edit = None

    def _record(self, label: str, before: _Snapshot, after: _Snapshot) -> None:
        current = self._revisions.get(self._cursor)
        if current is not None and before != current.state:
            self._revisions.clear()
            self._cursor = 0
            current = None
        if current is None:
            current = self._revisions[self._cursor] = _Revision(before)
        if self._mode is not HistoryMode.TREE:
            old = current
            while old.children:
                old = self._revisions.pop(old.children[0])
            current.children.clear()

        child = next(reversed(self._revisions)) + 1
        self._revisions[child] = _Revision(after, label, self._cursor)
        current.children.append(child)
        current.preferred_child = child
        self._cursor = child
        self._redo_choice = None

        if self._limit is not None and len(self._revisions) > self._limit + 1:
            root = self._revisions.pop(next(iter(self._revisions)))
            new_root = self._revisions[root.children[0]]
            new_root.parent = None
            new_root.label = ""

    def cancel(self) -> None:
        """Restore the state captured at begin and discard the edit."""
        _, before = self._active_edit()
        self._restore(before)
        self._edit = None

    @contextmanager
    def edit(self, label: str) -> Iterator[None]:
        """Commit on normal exit and roll back on an exception."""
        self.begin(label)
        try:
            yield
            self.commit()
        except BaseException:
            if self._edit is not None:
                self.cancel()
            raise

    @property
    def can_undo(self) -> bool:
        current = self._revisions.get(self._cursor)
        return (current is not None and current.parent is not None
                and self._can_navigate(current))

    @property
    def can_redo(self) -> bool:
        current = self._revisions.get(self._cursor)
        return (current is not None and current.preferred_child is not None
                and self._can_navigate(current))

    @property
    def redo_branches(self) -> tuple[str, ...]:
        """Labels of available immediate children in creation order."""
        if not self.can_redo:
            return ()
        return tuple(self._revisions[child].label
                     for child in self._revisions[self._cursor].children)

    @property
    def selected_redo_branch(self) -> Optional[int]:
        """The branch explicitly selected for the next redo, if any."""
        return self._redo_choice if self.can_redo else None

    def select_redo_branch(self, branch: int) -> bool:
        """Choose a child for the next redo without changing the model."""
        if not isinstance(branch, int) or not self.can_redo:
            return False
        if not 0 <= branch < len(self._revisions[self._cursor].children):
            return False
        self._redo_choice = branch
        return True

    def undo(self) -> bool:
        current = self._revisions.get(self._cursor)
        if current is None or current.parent is None or not self._can_navigate(current):
            return False
        parent = self._revisions[current.parent]
        self._restore(parent.state)
        parent.preferred_child = self._cursor
        self._cursor = current.parent
        self._redo_choice = None
        return True

    def redo(self, branch: Optional[int] = None) -> bool:
        """Visit a child by index, selection, or most recent use."""
        current = self._revisions.get(self._cursor)
        if (current is None or current.preferred_child is None
                or not self._can_navigate(current)):
            return False
        child = current.preferred_child
        if branch is None:
            branch = self._redo_choice
        if branch is not None:
            if not 0 <= branch < len(current.children):
                return False
            child = current.children[branch]
        self._restore(self._revisions[child].state)
        self._cursor = child
        self._redo_choice = None
        return True

    def _can_navigate(self, current: _Revision) -> bool:
        if self._edit is not None:
            return False
        try:
            values = self._read(self._component())
        except AttributeError:
            return False
        return values == current.state

    def _active_edit(self) -> tuple[str, _Snapshot]:
        if self._edit is None:
            raise RuntimeError("No history edit is active")
        return self._edit

    def _component(self):
        component = self._component_ref()
        if component is None:
            raise ReferenceError("The history component has been released")
        return component

    def _read(self, component) -> _Snapshot:
        return tuple(getattr(component, name) for name in self._names)

    def _restore(self, state: _Snapshot) -> None:
        component = self._component()
        previous = tuple(getattr(component, name, _MISSING) for name in self._names)
        values = deepcopy(state)
        applied = 0
        try:
            for name, value in zip(self._names, values):
                setattr(component, name, value)
                applied += 1
        except BaseException:
            for index in range(applied - 1, -1, -1):
                name = self._names[index]
                if previous[index] is _MISSING:
                    delattr(component, name)
                else:
                    setattr(component, name, previous[index])
            raise


class Undo:
    """Opt a Component into automatic history with ``history = Undo(Model)``."""

    def __init__(self, schema, *, mode: HistoryMode = HistoryMode.LINEAR,
                 limit: Optional[int] = None):
        _validate(schema, mode, limit)
        self._schema = schema
        self._mode = mode
        self._limit = limit

    def __set_name__(self, owner, name):
        self._name = name

    def __get__(self, component, owner=None):
        if component is None:
            return self
        history = _AutomaticHistory(component, self._schema, mode=self._mode, limit=self._limit)
        # The declaration is a non-data descriptor, so future reads use the instance value.
        component.__dict__[self._name] = history
        return history


@dataclass
class _Gesture:
    pointer: int
    target: int
    hook: str
    label: str
    before: _Snapshot
    after: _Snapshot
    changed: bool = False


class _AutomaticHistory(History):
    def __init__(self, component, schema, *, mode, limit):
        super().__init__(component, schema, mode=mode, limit=limit)
        self._gesture: Optional[_Gesture] = None
        self._manual_revision = 0
        self._dispatching = False
        self._nodes = {}

    def begin(self, label: str) -> None:
        self._finish_gesture()
        super().begin(label)
        self._manual_revision += 1

    def undo(self) -> bool:
        changed = super().undo()
        if changed:
            self._gesture = None
            self._manual_revision += 1
        return changed

    def redo(self, branch: Optional[int] = None) -> bool:
        changed = super().redo(branch)
        if changed:
            self._gesture = None
            self._manual_revision += 1
        return changed

    def _can_navigate(self, current: _Revision) -> bool:
        return (self._gesture is None or not self._gesture.changed) and super()._can_navigate(current)

    def _snapshot(self) -> _Snapshot:
        values = self._read(self._component())
        if self._gesture is not None and values == self._gesture.after:
            return self._gesture.after
        current = self._revisions.get(self._cursor)
        if current is not None and values == current.state:
            return current.state
        return deepcopy(values)

    def _finish_gesture(self) -> bool:
        gesture = self._gesture
        if gesture is None:
            return False
        if gesture.before != gesture.after:
            self._record(gesture.label, gesture.before, gesture.after)
        self._gesture = None
        return gesture.changed

    def _call(self, callback, before):
        """Return the handler result and after-state, or None after an explicit edit."""
        revision = self._manual_revision
        try:
            result = callback()
            if self._manual_revision != revision:
                return result, None
            live = self._read(self._component())
            if live != before:
                return result, deepcopy(live)
        except BaseException:
            if self._manual_revision == revision:
                gesture = self._gesture
                self._restore(gesture.before if gesture is not None else before)
                self._gesture = None
            raise
        return result, before


def _declares_undo(component_type) -> bool:
    return isinstance(getattr_static(component_type, "history", None), Undo)


def _automatic_history(component) -> Optional[_AutomaticHistory]:
    if _declares_undo(type(component)):
        history = component.history
        if isinstance(history, _AutomaticHistory):
            return history
    return None


def _history_state(component) -> int:
    history = _automatic_history(component)
    if history is None:
        return -1
    return history.can_undo | (history.can_redo << 1)


def _finish_history(component) -> bool:
    history = _automatic_history(component)
    return history is not None and history._finish_gesture()


def _history_pointer(component) -> int:
    history = _automatic_history(component)
    if history is None or history._gesture is None:
        return -1
    return history._gesture.pointer
