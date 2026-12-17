from dataclasses import dataclass, field
from enum import IntEnum, auto
from types import SimpleNamespace

import pytest

import moxi
from moxi.component import ColumnView, Component, EventKind, Layout, LocalDispatch, Node, NodeKind, Rect
from moxi.history import _finish_history, _history_pointer, _history_state


class Control(IntEnum):
    ADD = auto()
    EXPLICIT = auto()
    ERROR = auto()
    UNDO = auto()
    REDO = auto()


@dataclass
class Model:
    values: list[int] = field(default_factory=list)


class Editor(Model, Component):
    history = moxi.Undo(Model, mode=moxi.HistoryMode.TREE)

    def build(self, bounds):
        view = ColumnView(bounds)
        view.add(Node(Control.ADD, NodeKind.BUTTON, "Add value"))
        view.add(moxi.UndoButton(Control.UNDO, self.history))
        view.add(moxi.RedoButton(Control.REDO, self.history))
        return view

    def update(self, event, view):
        if event.kind == EventKind.FRAME_TICK:
            self.values.append(99)
        if event.kind in (EventKind.POINTER_DOWN, EventKind.DRAG_UPDATE, EventKind.DROP):
            self.values.append(event.target)
        if event.is_activation:
            if event.target == Control.ADD:
                self.values.append(1)
            if event.target == Control.EXPLICIT:
                with self.history.edit("Explicit edit"):
                    self.values.append(2)
            if event.target == Control.ERROR:
                self.values.append(3)
                raise RuntimeError("handler failed")
        return False


class LocalEditor(Editor):
    def localized_dispatch(self, event, view):
        if event.kind == EventKind.TEXT_INPUT:
            self.values.append(4)
            return LocalDispatch.HANDLED
        return LocalDispatch.UNHANDLED

    def update_retained(self, event, view):
        if event.kind == EventKind.SCROLL:
            self.values.append(5)
            return True
        return False

    def clipboard_cut(self, target, view):
        return str(self.values.pop())

    def clipboard_paste(self, target, text, view):
        self.values.append(int(text))
        return True


class FailingDrag(Editor):
    def update(self, event, view):
        result = super().update(event, view)
        if event.kind == EventKind.DRAG_UPDATE:
            raise RuntimeError("drag failed")
        return result


BOUNDS = Rect(0, 0, 300, 200)
LAYOUT = Layout({})


def event(kind, target=0, *, key="", modifiers=0):
    return SimpleNamespace(kind=kind, target=target,
                           is_activation=kind == EventKind.ACTION,
                           key=ord(key) if key else 0, modifiers=modifiers)


def activate(editor, target):
    return editor.update(event(EventKind.ACTION, target), LAYOUT)


def test_declaration_creates_per_instance_history_and_uses_button_labels():
    first, second = Editor(), Editor()
    first.values.append(0)  # Setup and session restoration precede the first edit.
    nodes = first.build(BOUNDS).nodes
    assert not nodes[1].enabled and not nodes[2].enabled
    assert _history_state(Component()) == -1
    assert first.history is not second.history
    assert _history_state(first) == 0

    assert activate(first, Control.ADD)
    assert first.values == [0, 1] and second.values == []
    assert _history_state(first) == 1 and _history_state(second) == 0
    assert first.build(BOUNDS).nodes[1].enabled
    assert activate(first, Control.UNDO)
    assert first.values == [0]
    assert first.history.redo_branches == ("Add value",)
    assert first.build(BOUNDS).nodes[2].enabled
    assert activate(first, Control.REDO)
    assert first.values == [0, 1]


@pytest.mark.parametrize(("undo_modifiers", "key", "redo_modifiers"), [
    (2, "z", 3), (4, "z", 5), (4, "y", 4),
])
def test_shortcuts_use_plain_command_or_control_modifiers(undo_modifiers, key, redo_modifiers):
    editor = Editor()
    assert activate(editor, Control.ADD)
    assert not editor.update(event(EventKind.KEY_DOWN, key="z", modifiers=10), LAYOUT)
    assert not editor.update(event(EventKind.KEY_DOWN, key="y", modifiers=2), LAYOUT)
    assert editor.values == [1]
    assert editor.update(event(EventKind.KEY_DOWN, key="z", modifiers=undo_modifiers), LAYOUT)
    assert editor.values == []
    assert editor.update(event(EventKind.KEY_DOWN, key=key, modifiers=redo_modifiers), LAYOUT)
    assert editor.values == [1]


def test_shortcut_finishes_and_undoes_one_pointer_edit():
    editor = Editor()
    assert activate(editor, Control.ADD)
    for kind, target in ((EventKind.POINTER_DOWN, 5), (EventKind.DRAG_UPDATE, 6)):
        assert editor.update(event(kind, target), LAYOUT)
    assert _history_state(editor) == 0
    assert _history_pointer(editor) == 0
    assert editor.values == [1, 5, 6]
    assert editor.update(event(EventKind.KEY_DOWN, key="z", modifiers=2), LAYOUT)
    assert _history_pointer(editor) == -1
    assert editor.values == [1]
    assert editor.history.redo_branches == ("Drag",)
    assert editor.history.undo() and editor.values == []


def test_explicit_edits_and_handler_failures_do_not_add_duplicate_entries():
    editor = Editor()
    editor.build(BOUNDS)
    activate(editor, Control.EXPLICIT)
    assert editor.history.undo() and editor.values == []
    with pytest.raises(RuntimeError, match="handler failed"):
        activate(editor, Control.ERROR)
    assert editor.values == []
    assert editor.history.redo_branches == ("Explicit edit",)
    assert editor.history.redo() and editor.values == [2]
    assert not editor.history.can_redo


def test_non_user_mutation_stays_out_of_history_and_closing_finishes_drag():
    editor = Editor()
    editor.update(event(EventKind.FRAME_TICK), LAYOUT)
    assert not editor.history.can_undo
    editor.update(event(EventKind.POINTER_DOWN, 5), LAYOUT)
    editor.update(event(EventKind.DRAG_UPDATE, 6), LAYOUT)
    assert not editor.history.can_undo
    assert _finish_history(editor)
    assert not _finish_history(editor)
    assert editor.history.undo() and editor.values == [99]


def test_untracked_mutation_during_a_gesture_is_part_of_the_next_baseline():
    editor = Editor()
    editor.update(event(EventKind.POINTER_DOWN, 5), LAYOUT)
    editor.update(event(EventKind.FRAME_TICK), LAYOUT)
    assert not editor.history.can_undo
    assert activate(editor, Control.ADD)
    assert editor.history.undo() and editor.values == [5, 99]
    assert not editor.history.can_undo


def test_failing_drag_restores_its_start_state_and_preserves_redo():
    editor = FailingDrag()
    assert activate(editor, Control.ADD)
    assert editor.history.undo()
    assert editor.update(event(EventKind.POINTER_DOWN, 5), LAYOUT)

    with pytest.raises(RuntimeError, match="drag failed"):
        editor.update(event(EventKind.DRAG_UPDATE, 6), LAYOUT)
    assert _history_pointer(editor) == -1
    assert editor.values == []
    assert editor.history.redo() and editor.values == [1]


def test_localized_retained_and_clipboard_hooks_record_automatic_edits():
    editor = LocalEditor()
    editor.localized_view(BOUNDS)
    assert editor.localized_dispatch(event(EventKind.TEXT_INPUT), LAYOUT) == LocalDispatch.RECOMPOSE
    assert editor.update_retained(event(EventKind.SCROLL), LAYOUT)
    assert editor.clipboard_cut(0, LAYOUT) == "5"
    assert editor.clipboard_paste(0, "6", LAYOUT)
    assert editor.values == [4, 6]

    for before in ([4], [4, 5], [4], []):
        assert editor.history.undo()
        assert editor.values == before
    assert not editor.history.can_undo


def test_localized_fallback_retains_pointers_until_primary_release():
    editor = LocalEditor()
    editor.update(event(EventKind.POINTER_DOWN, 5), LAYOUT)
    drop = event(EventKind.DROP, 6)
    assert editor.localized_dispatch(drop, LAYOUT) == LocalDispatch.UNHANDLED
    assert not editor.update_retained(drop, LAYOUT)
    assert editor.update(drop, LAYOUT)
    assert editor.values == [5, 6]
    assert editor.history.undo() and editor.values == []
    assert not editor.history.can_undo
