from dataclasses import dataclass, field
from enum import Enum
from types import SimpleNamespace
from typing import ClassVar
from weakref import ref

import pytest
from moxi.history import History, HistoryMode
from moxi.session import SessionFile


@dataclass
class Counter:
    count: int = 0


def set_count(model, history, count, label):
    with history.edit(label):
        model.count = count


def test_first_edit_uses_restored_session_state(tmp_path):
    model = Counter()
    history = History(model, Counter)
    session = SessionFile(tmp_path / "counter.json", Counter)
    session.save(Counter(12))
    session.restore(model)

    assert not history.can_undo and not history.can_redo
    assert history.redo_branches == ()
    assert not history.undo() and not history.redo()
    set_count(model, history, 13, "Increment")
    assert history.undo() and model.count == 12
    assert not history.can_undo
    assert history.can_redo and history.redo_branches == ("Increment",)
    assert history.redo() and model.count == 13


def test_linear_no_op_preserves_redo_and_new_edit_replaces_it():
    model = Counter()
    history = History(model, Counter)
    set_count(model, history, 1, "First")
    set_count(model, history, 2, "Second")
    assert history.undo() and model.count == 1

    history.begin("No change")
    model.count = 3
    model.count = 1
    history.commit()
    assert history.redo_branches == ("Second",)

    set_count(model, history, 4, "Replacement")
    assert not history.redo()
    assert history.undo() and model.count == 1
    assert history.redo_branches == ("Replacement",)
    assert history.undo() and model.count == 0
    assert history.redo() and model.count == 1
    assert history.redo() and model.count == 4


@pytest.mark.parametrize("mode,limit,oldest", [
    (HistoryMode.SINGLE, None, 3),
    (HistoryMode.LINEAR, 2, 2),
    (HistoryMode.LINEAR, None, 0),
])
def test_retained_edit_count(mode, limit, oldest):
    model = Counter()
    history = History(model, Counter, mode=mode, limit=limit)
    for count in range(1, 5):
        set_count(model, history, count, str(count))

    for count in range(3, oldest - 1, -1):
        assert history.undo() and model.count == count
    assert not history.undo()
    for count in range(oldest + 1, 5):
        assert history.redo() and model.count == count
    assert not history.redo()


@pytest.mark.parametrize("mode,limit", [
    (HistoryMode.LINEAR, 0), (HistoryMode.LINEAR, -1),
    (HistoryMode.LINEAR, True), (HistoryMode.LINEAR, 1.5),
    (HistoryMode.SINGLE, 2), (HistoryMode.TREE, 2),
])
def test_limit_requires_a_positive_linear_edit_count(mode, limit):
    with pytest.raises(ValueError, match="positive integer"):
        History(Counter(), Counter, mode=mode, limit=limit)


def test_tree_redo_selects_an_immediate_child_and_remembers_recent_visits():
    model = Counter()
    history = History(model, Counter, mode=HistoryMode.TREE)
    set_count(model, history, 1, "First")
    set_count(model, history, 2, "Nested")
    assert history.undo() and history.undo() and model.count == 0
    set_count(model, history, 3, "Second")
    assert history.undo() and model.count == 0
    assert history.redo_branches == ("First", "Second")
    assert not history.redo(-1) and not history.redo(2)
    assert history.redo() and model.count == 3
    assert history.undo()
    assert history.redo(0) and model.count == 1
    assert history.redo_branches == ("Nested",)
    assert history.redo() and model.count == 2
    assert history.undo() and history.undo()
    assert history.redo() and model.count == 1


def test_tree_handles_deep_paths_with_local_snapshots():
    model = Counter()
    history = History(model, Counter, mode=HistoryMode.TREE)
    for count in range(1, 1501):
        set_count(model, history, count, str(count))
    for count in range(1499, -1, -1):
        assert history.undo() and model.count == count
    assert not history.can_undo
    assert history.redo() and model.count == 1


class Tag(Enum):
    ACTIVE = "active"


@dataclass
class Item:
    tags: set[Tag] = field(default_factory=set)


@dataclass
class Collection:
    controls: ClassVar[object]
    items: dict[str, list[Item]]
    selected: list[Item]


def test_nested_values_keep_their_types_and_are_detached_from_history():
    items = [Item()]
    controls = object()
    model = SimpleNamespace(items={"group": items}, selected=items, controls=controls)
    history = History(model, Collection)
    with history.edit("Tag item"):
        model.selected[0].tags.add(Tag.ACTIVE)

    assert history.undo()
    assert model.items == {"group": [Item()]}
    assert model.items["group"] is model.selected
    assert model.selected is not items
    items.clear()
    assert history.redo()
    assert model.selected == [Item({Tag.ACTIVE})]
    assert isinstance(model.selected[0], Item)
    assert model.items["group"] is model.selected
    assert model.controls is controls


def test_cancel_and_exception_roll_back_without_losing_redo():
    model = Counter()
    history = History(model, Counter)
    set_count(model, history, 1, "Increment")
    assert history.undo()
    history.begin("Cancel")
    model.count = 2
    assert not history.can_redo and not history.redo()
    history.cancel()
    assert model.count == 0

    with pytest.raises(ValueError, match="abort"), history.edit("Abort"):
        model.count = 3
        raise ValueError("abort")
    assert model.count == 0
    assert history.redo_branches == ("Increment",)
    assert history.redo() and model.count == 1


@pytest.mark.parametrize("mode", list(HistoryMode))
def test_external_mutation_disables_stale_navigation_and_rebases_next_edit(mode):
    model = Counter()
    history = History(model, Counter, mode=mode)
    set_count(model, history, 1, "First")
    assert history.undo()
    model.count = 9
    assert history.redo_branches == ()
    assert not history.redo() and model.count == 9
    set_count(model, history, 10, "After external change")
    model.count = 11
    assert not history.undo() and model.count == 11

    set_count(model, history, 12, "After another external change")
    assert history.undo() and model.count == 11
    assert not history.undo()
    assert history.redo_branches == ("After another external change",)


def test_failed_commit_in_context_restores_model_and_preserves_redo():
    class Uncopyable:
        def __deepcopy__(self, memo):
            raise TypeError("cannot copy")

    model = Counter()
    history = History(model, Counter)
    set_count(model, history, 1, "Increment")
    assert history.undo()
    with pytest.raises(TypeError, match="cannot copy"), history.edit("Invalid payload"):
        model.count = Uncopyable()
    assert model.count == 0
    assert history.redo() and model.count == 1


def test_failed_commit_restores_a_deleted_attribute():
    model = SimpleNamespace(count=5)
    history = History(model, Counter)
    with pytest.raises(AttributeError, match="count"), history.edit("Delete count"):
        del model.count
    assert model.count == 5
    assert not history.can_undo


def test_failed_assignment_rolls_back_partial_undo():
    @dataclass
    class Model:
        first: int = 0
        second: int = 0
        locked: ClassVar[bool] = False

        def __setattr__(self, name, value):
            if name == "second" and self.locked:
                raise ValueError("second is locked")
            super().__setattr__(name, value)

    model = Model()
    history = History(model, Model)
    with history.edit("Update"):
        model.first = model.second = 1
    model.locked = True
    with pytest.raises(ValueError, match="second is locked"):
        history.undo()
    assert (model.first, model.second) == (1, 1)
    assert history.can_undo and not history.can_redo


def test_pruning_releases_snapshots_and_history_does_not_own_component():
    snapshots = []

    @dataclass
    class Payload:
        value: int

        def __deepcopy__(self, memo):
            duplicate = Payload(self.value)
            snapshots.append(ref(duplicate))
            return duplicate

    @dataclass
    class Model:
        payload: Payload

    model = Model(Payload(0))
    history = History(model, Model, limit=2)
    model.history = history
    for value in range(1, 4):
        with history.edit(str(value)):
            model.payload = Payload(value)

    assert [snapshot().value for snapshot in snapshots if snapshot() is not None] == [1, 2, 3]
    assert history.undo()
    with history.edit("Replace"):
        model.payload = Payload(4)
    assert [snapshot().value for snapshot in snapshots if snapshot() is not None] == [1, 2, 4]
    component = ref(model)
    del model
    assert component() is None
