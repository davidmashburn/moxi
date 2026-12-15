from __future__ import annotations

import json
from dataclasses import dataclass, field
from enum import Enum, IntEnum
from pathlib import Path
from types import SimpleNamespace
from typing import ClassVar, List

import pytest

from moxi import session
from moxi.session import SessionFile


class Mode(Enum):
    ACTIVE = "active"


class Slot(IntEnum):
    FIRST = 1
    SECOND = 2


@dataclass(frozen=True)
class Point:
    x: float
    label: str = "origin"

    def __post_init__(self):
        if self.x < 0:
            raise ValueError("x must be nonnegative")


@dataclass
class State:
    kind: ClassVar[str] = "example"
    count: int
    active: bool
    mode: Mode
    points: List[Point]
    slots: set[Slot] = field(default_factory=lambda: {Slot.FIRST})
    note: str = "new field"
    empty: None = None

    def __post_init__(self):
        if self.count < len(self.points):
            raise ValueError("count must cover all points")
        self.note = self.note.strip()


def test_round_trip_uses_only_declared_attributes(tmp_path):
    path = tmp_path / "nested" / "state.json"
    file = SessionFile(str(path), State)
    original = SimpleNamespace(
        count=2, active=True, mode=Mode.ACTIVE, points=[Point(0.125)],
        slots={Slot.FIRST, Slot.SECOND}, note="saved", empty=None, kind="transient",
    )
    file.save(original)
    data = json.loads(path.read_text())
    assert set(data.pop("slots")) == {"FIRST", "SECOND"}
    assert data == {
        "count": 2, "active": True, "mode": "ACTIVE",
        "points": [{"x": 0.125, "label": "origin"}], "note": "saved", "empty": None,
    }

    target = SimpleNamespace(kind="fresh", transient=object())
    transient = target.transient
    file.restore(target)
    assert vars(target) == {**vars(original), "kind": "fresh", "transient": transient}
    assert target.mode is Mode.ACTIVE
    assert all(isinstance(slot, Slot) for slot in target.slots)
    assert target.points[0] is not original.points[0]

    original.count = 3
    file.save(original)
    file.restore(target)
    assert target.count == 3
    assert list(path.parent.iterdir()) == [path]


def test_restore_uses_defaults_and_ignores_retired_fields(tmp_path):
    path = tmp_path / "state.json"
    path.write_text(json.dumps({
        "count": 1, "active": False, "mode": "ACTIVE",
        "points": [{"x": 2, "retired": {"data": "old"}}], "retired": [1, 2],
    }))
    file = SessionFile(path, State)
    target = SimpleNamespace(slots={Slot.SECOND}, note="old", retired="runtime")
    file.restore(target)
    assert target.points == [Point(2.0)]
    assert type(target.points[0].x) is float
    assert target.slots == {Slot.FIRST}
    assert target.note == "new field"
    assert target.empty is None
    assert target.retired == "runtime"
    second = SimpleNamespace()
    file.restore(second)
    assert second.slots is not target.slots


def test_restore_applies_values_from_the_constructed_schema(tmp_path):
    path = tmp_path / "state.json"
    path.write_text('{"count": 0, "active": false, "mode": "ACTIVE", '
                    '"points": [], "note": "  trimmed  "}')
    target = SimpleNamespace()
    SessionFile(path, State).restore(target)
    assert target.note == "trimmed"


def test_missing_file_leaves_component_untouched(tmp_path):
    path = tmp_path / "missing" / "state.json"
    target = SimpleNamespace(count=4)
    SessionFile(path, State).restore(target)
    assert vars(target) == {"count": 4}
    assert not path.parent.exists()


def test_schema_must_be_a_dataclass_type(tmp_path):
    with pytest.raises(TypeError, match="dataclass type"):
        SessionFile(tmp_path / "state.json", State(0, False, Mode.ACTIVE, []))


@pytest.mark.parametrize(
    ("overrides", "message"),
    [
        ({"count": True}, r"State\.count"),
        ({"active": 1}, r"State\.active"),
        ({"mode": "active"}, r"State\.mode"),
        ({"slots": [1]}, r"State\.slots\[0\]"),
        ({"slots": ["FIRST", "FIRST"]}, "duplicate set members"),
        ({"points": {"x": 1}}, r"State\.points"),
        ({"points": [{}]}, r"State\.points\[0\]\.x"),
        ({"points": [{"x": True}]}, "finite number"),
        ({"points": [{"x": -1}]}, "x must be nonnegative"),
        ({"count": 0, "points": [{"x": 1}]}, "count must cover all points"),
        ({"points": [{"x": 10**400}]}, "finite number"),
        ({"note": 2}, r"State\.note"),
    ],
)
def test_invalid_snapshot_leaves_component_and_file_untouched(tmp_path, overrides, message):
    path = tmp_path / "state.json"
    data = {"count": 3, "active": True, "mode": "ACTIVE", "points": [], **overrides}
    saved = json.dumps(data)
    path.write_text(saved)
    target = SimpleNamespace(count=1, active=False)
    with pytest.raises(ValueError, match=message):
        SessionFile(path, State).restore(target)
    assert vars(target) == {"count": 1, "active": False}
    assert path.read_text() == saved


@pytest.mark.parametrize(
    "saved",
    [
        "{",
        "[]",
        "{}",
        '{"count": true, "count": 0, "active": false, "mode": "ACTIVE", "points": []}',
        '{"count": 1, "active": false, "mode": "ACTIVE", "points": [{"x": NaN}]}',
        '{"count": 1, "active": false, "mode": "ACTIVE", "points": [{"x": 1e400}]}',
    ],
)
def test_invalid_json_or_missing_required_field(tmp_path, saved):
    path = tmp_path / "state.json"
    path.write_text(saved)
    target = SimpleNamespace(count=8)
    with pytest.raises(ValueError):
        SessionFile(path, State).restore(target)
    assert vars(target) == {"count": 8}


def test_save_rejects_nonfinite_data_before_replacing_file(tmp_path):
    path = tmp_path / "state.json"
    path.write_text("previous session")
    with pytest.raises(ValueError, match="finite number"):
        SessionFile(path, State).save(State(1, True, Mode.ACTIVE, [Point(float("inf"))]))
    assert path.read_text() == "previous session"
    assert list(tmp_path.iterdir()) == [path]


def test_invalid_domain_state_preserves_previous_save(tmp_path):
    path = tmp_path / "state.json"
    session_file = SessionFile(path, State)
    state = State(1, True, Mode.ACTIVE, [Point(0.5)])
    session_file.save(state)
    previous = path.read_bytes()
    state.count = 0
    with pytest.raises(ValueError, match="count must cover all points"):
        session_file.save(state)
    assert path.read_bytes() == previous


def test_failed_atomic_replace_preserves_old_file_and_removes_tempfile(tmp_path, monkeypatch):
    path = tmp_path / "state.json"
    path.write_text("previous session")

    def fail_replace(source, destination):
        source = Path(source)
        assert destination == path
        assert source.parent == path.parent
        assert source != path
        assert json.loads(source.read_text())["mode"] == "ACTIVE"
        assert path.read_text() == "previous session"
        raise OSError("replace failed")

    monkeypatch.setattr(session.os, "replace", fail_replace)
    with pytest.raises(OSError, match="replace failed"):
        SessionFile(path, State).save(State(0, True, Mode.ACTIVE, []))
    assert path.read_text() == "previous session"
    assert list(tmp_path.iterdir()) == [path]
