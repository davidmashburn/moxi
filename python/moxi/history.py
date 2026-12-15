"""In-memory undo and redo for a component's declared model fields."""

from collections.abc import Callable, Iterator
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass, field, fields, is_dataclass
from enum import Enum
from typing import Optional
from weakref import ref


class HistoryMode(Enum):
    SINGLE = "single"
    LINEAR = "linear"
    TREE = "tree"


_Snapshot = tuple[object, ...]
_MISSING = object()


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
        if not isinstance(schema, type) or not is_dataclass(schema):
            raise TypeError("History schema must be a dataclass type")
        if not isinstance(mode, HistoryMode):
            raise TypeError("mode must be a HistoryMode")
        if limit is not None and (
            mode is not HistoryMode.LINEAR or type(limit) is not int or limit < 1
        ):
            raise ValueError("limit must be a positive integer for linear history")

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
        self._edit = (label, before)

    def commit(self) -> None:
        """Record the completed edit if the model changed."""
        label, before = self._active_edit()
        after = self._read(self._component())
        if after != before:
            revision = _Revision(deepcopy(after), label, self._cursor)
            if not self._revisions:
                self._revisions[self._cursor] = _Revision(before)
            current = self._revisions[self._cursor]
            if self._mode is not HistoryMode.TREE:
                old = current
                while old.children:
                    old = self._revisions.pop(old.children[0])
                current.children.clear()

            child = next(reversed(self._revisions)) + 1
            self._revisions[child] = revision
            current.children.append(child)
            current.preferred_child = child
            self._cursor = child

            if self._limit is not None and len(self._revisions) > self._limit + 1:
                root = self._revisions.pop(next(iter(self._revisions)))
                new_root = self._revisions[root.children[0]]
                new_root.parent = None
                new_root.label = ""
        self._edit = None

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

    def undo(self) -> bool:
        current = self._revisions.get(self._cursor)
        if current is None or current.parent is None or not self._can_navigate(current):
            return False
        parent = self._revisions[current.parent]
        self._restore(parent.state)
        parent.preferred_child = self._cursor
        self._cursor = current.parent
        return True

    def redo(self, branch: Optional[int] = None) -> bool:
        """Visit the last-used child or a child by its zero-based index."""
        current = self._revisions.get(self._cursor)
        if (current is None or current.preferred_child is None
                or not self._can_navigate(current)):
            return False
        child = current.preferred_child
        if branch is not None:
            if not 0 <= branch < len(current.children):
                return False
            child = current.children[branch]
        self._restore(self._revisions[child].state)
        self._cursor = child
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
